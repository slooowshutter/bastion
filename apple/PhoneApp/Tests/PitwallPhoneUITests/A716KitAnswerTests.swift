import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Card A716: an answer of an approval goes out through PitwallKit's
// `Connection.answerApproval`, with its choice. An error of the host ends
// it as failed, for the card of the chat on screen and for the button of a
// notification.

/// The `answer_approval` commands that the phone sent; the host answers
/// each with an error.
private actor A716Refusals {
    private var commandIDs: Set<String> = []
    private(set) var sent: [PWAnswerApproval] = []

    func sending(_ frame: Data) {
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame), case .command(let command)? = message.body,
            case .answerApproval(let answer)? = command.body
        else { return }
        commandIDs.insert(command.commandID)
        sent.append(answer)
    }

    /// `frame`, with the result of an answer turned into an error.
    func received(_ frame: Data) throws -> Data {
        guard case .message(var message)? = try? FrameCodec.decodeFromHost(frame), case .commandResult(let result)? = message.body,
            commandIDs.contains(result.commandID)
        else { return frame }
        message.commandResult.error.code = .failedPrecondition
        message.commandResult.error.message = "This request does not wait any more."
        return try FrameCodec.encode(message)
    }
}

private struct A716RefusingTransport: Transport {
    let inner: PhoneTestTransport
    let refusals: A716Refusals

    func send(_ frame: Data) async throws {
        // Before the send: the test host pushes its answer during it.
        await refusals.sending(frame)
        try await inner.send(frame)
    }

    func receive() async throws -> Data? {
        guard let frame = try await inner.receive() else { return nil }
        return try await refusals.received(frame)
    }

    func close() async { await inner.close() }
}

private struct A716RefusingDialer: TransportDialer {
    let host: PhoneTestHost
    let refusals: A716Refusals
    let url: URL
    var endpoint: URL? { url }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return A716RefusingTransport(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), refusals: refusals)
    }
}

/// A ready model on a host whose `chat-1` waits on `req-1`, and which
/// answers every `answer_approval` with an error.
@MainActor
private func a716_refusingModel() async throws -> (PhoneModel, HostRecord, PhoneTempFolder, A716Refusals) {
    let folder = try PhoneTempFolder().make()
    let host = PhoneTestHost()
    let refusals = A716Refusals()
    await host.set(snapshot: phoneSnapshot())
    var session = phoneSession(seq: 1)
    session.pendingApprovals = [phoneApproval("req-1", tool: "Bash", seq: 1)]
    await host.set(session: session, for: "chat-1")
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { A716RefusingDialer(host: host, refusals: refusals, url: $0) }, hasTailnet: { true },
        timing: phoneTestTiming)
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    return (model, record, folder, refusals)
}

@MainActor @Test func a716_aHostErrorFailsTheAnswerOfTheCardAndTheChoiceWent() async throws {
    let (model, record, folder, refusals) = try await a716_refusingModel()
    defer { folder.remove() }
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("current, req-1 waits") { model.chatCatchingUp == false && model.chat?.state.approvals.count == 1 }
    let key = PhoneApprovalKey(chatID: "chat-1", requestID: "req-1")
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .allowOnce, choiceID: "always")
    #expect(model.answersOnTheirWay[key] == PhoneApprovalAnswer(decision: .allowOnce, choiceID: "always"))
    await phoneEventually("failed") { model.answersOnTheirWay[key] == nil && model.failedAnswers.contains(key) }
    let sent = await refusals.sent
    #expect(sent.count == 1)
    #expect(sent.first?.chatID == "chat-1" && sent.first?.requestID == "req-1")
    #expect(sent.first?.decision == .allowOnce && sent.first?.choiceID == "always")
    await model.stop()
}

@MainActor @Test func a716_aHostErrorFailsTheAnswerOfANotification() async throws {
    let (model, record, folder, refusals) = try await a716_refusingModel()
    defer { folder.remove() }
    let key = PhoneApprovalKey(chatID: "chat-1", requestID: "req-1")
    let end = await model.answer(PhoneApprovalAnswer(decision: .deny, choiceID: "no"), chatID: "chat-1", requestID: "req-1", onRecord: record.id)
    #expect(end == .failed)
    #expect(model.answersOnTheirWay[key] == nil && !model.failedAnswers.contains(key), "no card of a chat off screen keeps it")
    let sent = await refusals.sent
    #expect(sent.map(\.decision) == [.deny] && sent.first?.choiceID == "no")
    await model.stop()
}

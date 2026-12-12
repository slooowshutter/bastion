import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

/// Holds the answer of a test item on its way to the Mac until the test lets it go.
private actor BugAnswerGate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var open = false
    func wait() async {
        if open { return }
        await withCheckedContinuation { waiting.append($0) }
    }
    func release() {
        open = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

/// `PhoneTestTransport` that holds `answer_test_item` until the gate opens.
private struct BugAnswerTransport: Transport {
    let inner: PhoneTestTransport
    let gate: BugAnswerGate

    func send(_ frame: Data) async throws {
        if case .message(let message) = try FrameCodec.decodeFromClient(frame), case .command(let command)? = message.body,
            case .answerTestItem? = command.body
        {
            await gate.wait()
        }
        try await inner.send(frame)
    }
    func receive() async throws -> Data? { try await inner.receive() }
    func close() async { await inner.close() }
}

private struct BugAnswerDialer: TransportDialer {
    let host: PhoneTestHost
    let gate: BugAnswerGate
    var endpoint: URL? { phoneTestURL }
    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return BugAnswerTransport(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), gate: gate)
    }
}

private func bugAnswerProgress(_ updatedMs: UInt64) -> BNWorkspaceProgress {
    var item = BNTestItem()
    item.id = "item-1"
    item.title = "Open the page"
    item.answer = .open
    var progress = BNWorkspaceProgress()
    progress.workspaceID = "ws"
    progress.tests = [item]
    progress.updatedMs = updatedMs
    return progress
}

// swift-PhoneApp-08-B1: a newer progress that came while the answer was on its way, and does not hold it yet.
@MainActor
@Test func bug_testItemComesBackWhenANewerProgressCameDuringTheAnswer() async throws {
    let host = PhoneTestHost()
    let gate = BugAnswerGate()
    let keys = MemoryDeviceKeys()
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    var snapshot = BNHostSnapshot()
    var space = BNWorkspace()
    space.workspaceID = "ws"
    space.name = "Name"
    space.state = .ready
    snapshot.workspaces = [space]
    snapshot.workspaceProgress = [bugAnswerProgress(100)]
    await host.set(snapshot: snapshot)
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { _ in BugAnswerDialer(host: host, gate: gate) }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("the item is open") { model.hosts.first?.work.progress["ws"]?.updatedMs == 100 }
    let answers = NeedsYouAnswers()
    func tests() -> [NeedsYouTest] {
        NeedsYouValues.of(hosts: model.hosts, facts: model.chatFacts, answers: answers.state, now: Date()).tests
    }
    let test = try #require(tests().first)
    answers.send(.works, note: "", for: test, model: model)
    // The progress of a git change, newer, that does not hold the answer yet.
    var event = BNHostEvent()
    event.workspaceProgressUpserted = bugAnswerProgress(200)
    try await host.pushHostEvent(event)
    await phoneEventually("the newer progress is here") { model.hosts.first?.work.progress["ws"]?.updatedMs == 200 }
    await gate.release()
    await phoneEventually("the Mac took the answer") { answers.state.sending.isEmpty }
    #expect(answers.state.failed.isEmpty)
    #expect(tests().isEmpty)
    await model.stop()
}

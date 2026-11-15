import Foundation
import Testing
import os

@testable import PitwallKit
@testable import PitwallPhoneUI

// Acceptance tests of card A707: `PhoneModel` and `ConnectionQueue`
// (CONTRACTS-7.md 9.3, 4.6, 4.7 step 4, section 10), on the scripted host of
// `PhoneTestHost.swift`, with `MemoryDeviceKeys` and a temp folder. They run
// no body of another phone card. Each test starts with a call of A707, so
// before the card it stops at `notBuilt("A707")`.

/// A model with one record of `host`, saved in its folder.
@MainActor
private func modelWithOneRecord(_ host: PhoneTestHost = PhoneTestHost()) async throws -> (PhoneModel, PhoneTestHost, HostRecord, PhoneTempFolder) {
    let folder = try PhoneTempFolder().make()
    await host.set(snapshot: phoneSnapshot())
    await host.set(session: phoneSession(), for: "chat-1")
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    return (phoneModel(folder, host: host, keys: keys), host, record, folder)
}

@MainActor @Test func a707_foldsWorkspaces() async throws {
    let host = PhoneTestHost()
    await host.hold("host")
    let (model, _, record, folder) = try await modelWithOneRecord(host)
    defer { folder.remove() }
    model.start()
    await phoneEventually("ready, the host stream behind") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == true }
    try await host.release("host")
    await phoneEventually("the reset applied") { model.hosts.first?.work.workspaces.map(\.name) == ["Standings tie-break"] }
    await phoneEventually("current") { model.hosts.first?.catchingUp == false }
    #expect(model.hosts.map(\.record) == [record])
    #expect(model.hosts.first?.row == nil)

    // Events after the reset are folded too.
    var space = PWWorkspace()
    space.workspaceID = "ws-2"
    space.projectID = "proj-1"
    space.name = "Admin charts"
    space.state = .ready
    var event = PWHostEvent()
    event.workspaceUpserted = space
    try await host.pushHostEvent(event)
    await phoneEventually("the upserted workspace") { model.hosts.first?.work.workspaces.count == 2 }
    var info = PWTerminalInfo()
    info.terminalID = "term-1"
    info.workspaceID = "ws-1"
    info.state = .running
    info.cols = 100
    info.rows = 30
    var upserted = PWHostEvent()
    upserted.terminalUpserted = info
    try await host.pushHostEvent(upserted)
    await phoneEventually("the terminal and its size") { model.hosts.first?.host.terminals.first?.cols == 100 }
    await model.stop()
}

@MainActor @Test func a707_watchChatSubscribes() async throws {
    let (model, host, record, folder) = try await modelWithOneRecord()
    defer { folder.remove() }
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    model.watchChat("chat-1", on: record.id)
    #expect(model.chat?.chatID == "chat-1")
    #expect(model.chatRecordID == record.id)
    await phoneEventually("session:chat-1 subscribed") { await host.activeStreams().contains("session:chat-1") }
    await phoneEventually("the reset reached the chat") { model.chat?.state.chat.chatID == "chat-1" }
    await model.stop()
}

@MainActor @Test func a707_unwatchUnsubscribes() async throws {
    let (model, host, record, folder) = try await modelWithOneRecord()
    defer { folder.remove() }
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("session:chat-1 subscribed") { await host.activeStreams().contains("session:chat-1") }
    model.unwatchChat()
    #expect(model.chat == nil)
    #expect(model.chatRecordID == nil)
    await phoneEventually("unsubscribed") { await !host.activeStreams().contains("session:chat-1") }
    await model.stop()
}

@MainActor @Test func a707_watchThenUnwatchLeavesNoSubscription() async throws {
    let (model, host, record, folder) = try await modelWithOneRecord()
    defer { folder.remove() }
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    model.watchChat("chat-1", on: record.id)
    model.unwatchChat()
    await phoneEventually("subscribed, then unsubscribed, in that order") {
        let subscribed = await host.subscribes.contains("session:chat-1")
        let active = await host.activeStreams()
        return subscribed && active.contains("host") && !active.contains("session:chat-1")
    }
    await model.stop()
}

/// Whether a terminal stream is current, told by the events of a connection.
@MainActor
final class A707Current {
    private(set) var current = false
    func set(_ value: Bool) { current = value }
}

@MainActor @Test func a707_inputsReachTheHostInOrder() async throws {
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    let credentials = KeyedCredentials(
        deviceID: record.deviceID, build: "test", hostRecordID: record.id, account: record.id, hostID: phoneTestHostID,
        hostKey: await host.publicKey, keys: keys, hasTailnet: { true })
    let connection = Connection(dialer: PhoneTestDialer(host: host), keyed: credentials, timing: phoneTestTiming)
    let queue = ConnectionQueue(connection: connection)
    let current = A707Current()
    let drain = Task { @MainActor in
        for await event in connection.events {
            if case .terminalCatchingUp("term-1", let behind) = event { current.set(!behind) }
        }
    }
    await connection.start()
    queue.send(.watchTerminal("term-1"))
    // The keys go once the stream is current: no key waits in the input queue.
    await phoneEventually("the terminal stream is current") { current.current }
    var expected = Data()
    for index in 0..<1000 {
        let bytes = Data("\(index),".utf8)
        expected += bytes
        queue.send(.input(bytes, terminalID: "term-1"))
    }
    await phoneEventually("every key, in order") { await host.inputs.reduce(Data(), +) == expected }
    queue.finish()
    await connection.stop()
    drain.cancel()
}

/// The calls that a queue made, with a first call that waits on purpose.
actor A707Made {
    private(set) var calls: [ConnectionCall] = []
    private var gate: CheckedContinuation<Void, Never>?
    private var open = false
    func add(_ call: ConnectionCall) { calls.append(call) }
    func waitForGate() async {
        if open { return }
        await withCheckedContinuation { gate = $0 }
    }
    func openGate() {
        open = true
        gate?.resume()
        gate = nil
    }
}

@MainActor @Test func a707_queueKeepsOrder() async throws {
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    let credentials = KeyedCredentials(
        deviceID: record.deviceID, build: "test", hostRecordID: record.id, account: record.id, hostID: phoneTestHostID,
        hostKey: await host.publicKey, keys: keys, hasTailnet: { true })
    let made = A707Made()
    let queue = ConnectionQueue(connection: Connection(dialer: PhoneTestDialer(host: host), keyed: credentials)) { call in
        // The first call waits until the test opens the gate; the second does not.
        if case .watchChat = call { await made.waitForGate() }
        await made.add(call)
    }
    queue.send(.watchChat("chat-1"))
    queue.send(.unwatchChat("chat-1"))
    try await Task.sleep(for: .milliseconds(100))
    #expect(await made.calls.isEmpty, "the second call does not pass the first, which waits")
    await made.openGate()
    await phoneEventually("both, in order") { await made.calls == [.watchChat("chat-1"), .unwatchChat("chat-1")] }
    queue.finish()
    #expect(queue.isFinished)
}

@MainActor @Test func a707_commandDoesNotHoldTheQueue() async throws {
    let host = PhoneTestHost()
    await host.set(silentResize: true)
    let (model, _, record, folder) = try await modelWithOneRecord(host)
    defer { folder.remove() }
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    let queue = try #require(model.queue(ofRecord: record.id))
    queue.send(.watchTerminal("term-1"))
    queue.send(.resize(terminalID: "term-1", cols: 40, rows: 20))
    queue.send(.input(Data("x".utf8), terminalID: "term-1"))
    queue.send(.watchChat("chat-1"))
    await phoneEventually("the resize reached the host, unanswered") { await host.resizes.count == 1 }
    await phoneEventually("the calls after it went on") {
        let input = await host.inputs.reduce(Data(), +) == Data("x".utf8)
        let chat = await host.subscribes.contains("session:chat-1")
        return input && chat
    }
    await model.stop()
}

@MainActor @Test func a707_addFinishesTheOldQueue() async throws {
    let (model, host, record, folder) = try await modelWithOneRecord()
    defer { folder.remove() }
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    let old = try #require(model.queue(ofRecord: record.id))
    model.add(record)
    #expect(old.isFinished, "the queue of the replaced connection has ended")
    await phoneEventually("a new connection") { await host.dials == 2 && model.hosts.first?.state == .ready }
    #expect(model.queue(ofRecord: record.id) !== old)
    await model.stop()
}

@MainActor @Test func a707_oneConnectionPerRecord() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let (first, second) = (PhoneTestHost(), PhoneTestHost())
    let keys = MemoryDeviceKeys()
    let one = try await pairedRecord(name: "Home Mac", host: first, keys: keys)
    let two = try await pairedRecord(name: "Work Mac", url: URL(string: "ws://127.0.0.1:7434/v1/socket"), host: second, keys: keys)
    try folder.records.save([one, two])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { url in PhoneTestDialer(host: url.port == 7434 ? second : first, url: url) }, hasTailnet: { true },
        timing: phoneTestTiming)
    model.start()
    await phoneEventually("both ready") { model.hosts.count == 2 && model.hosts.allSatisfy { $0.state == .ready } }
    #expect(model.hosts.map(\.record.id) == [one.id, two.id], "in the order of the file")
    #expect(await first.dials == 1)
    #expect(await second.dials == 1)
    await model.stop()
}

@MainActor @Test func a707_addStartsConnection() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    await host.set(snapshot: phoneSnapshot())
    let keys = MemoryDeviceKeys()
    let model = phoneModel(folder, host: host, keys: keys)
    model.start()
    var record = try await pairedRecord(host: host, keys: keys)
    model.add(record)
    await phoneEventually("the added record is ready") { model.hosts.first?.state == .ready }
    #expect(model.hosts.map(\.record.id) == [record.id])
    record.name = "Home Mac mini"
    model.add(record)
    await phoneEventually("the record is replaced") { model.hosts.first?.record.name == "Home Mac mini" }
    await phoneEventually("a new connection, dialed and ready") { await host.dials == 2 && model.hosts.first?.state == .ready }
    #expect(model.hosts.count == 1)
    await model.stop()
}

/// For each dial of a record: whether the model had taken up the request then.
@MainActor
final class A707TakenUp {
    weak var model: PhoneModel?
    private(set) var atRecordDials: [Bool] = []
    func recordDialed() { atRecordDials.append(model?.pairingRequest != nil) }
}

private struct A707RecordDialer: TransportDialer {
    let url: URL
    let host: PhoneTestHost
    let seen: A707TakenUp
    var endpoint: URL? { url }

    func dial() async throws -> any Transport {
        await seen.recordDialed()
        return try await PhoneTestDialer(host: host, url: url).dial()
    }
}

@MainActor @Test func a707_pairingTakenUpFirst() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let (pairingHost, recordHost) = (PhoneTestHost(), PhoneTestHost())
    await pairingHost.openOffer(code: "K7QDM2XR9FTP")
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: recordHost, keys: keys)
    try folder.records.save([record])
    _ = try PairingSession.makeRequest(
        code: "K7QDM2XR9FTP", phoneName: "Marc's iPhone", shownName: "home-mac", host: "127.0.0.1", port: 7435, pairAgainRecordID: nil,
        keys: keys, file: folder.pairing, now: Date())
    let seen = A707TakenUp()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test",
        makeDialer: { url -> any TransportDialer in
            url.port == 7435 ? PhoneTestDialer(host: pairingHost, url: url) : A707RecordDialer(url: url, host: recordHost, seen: seen)
        },
        hasTailnet: { true }, timing: phoneTestTiming)
    seen.model = model
    model.start()
    await phoneEventually("the record dialed and the pairing waits") { !seen.atRecordDials.isEmpty && model.pairingState == PairingState.waiting }
    #expect(seen.atRecordDials == [true], "pairing.json was given to its session before any record connected")
    #expect(model.pairingName == "home-mac")
    #expect(model.pairingRequest?.port == 7435)
    await model.stop()
}

@MainActor @Test func a707_pairAgainRecordWaits() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let (pairingHost, held, other) = (PhoneTestHost(), PhoneTestHost(), PhoneTestHost())
    await pairingHost.openOffer(code: "K7QDM2XR9FTP")
    let keys = MemoryDeviceKeys()
    let again = try await pairedRecord(name: "Home Mac", host: held, keys: keys)
    let normal = try await pairedRecord(name: "Work Mac", url: URL(string: "ws://127.0.0.1:7434/v1/socket"), host: other, keys: keys)
    try folder.records.save([again, normal])
    _ = try PairingSession.makeRequest(
        code: "K7QDM2XR9FTP", phoneName: "Marc's iPhone", shownName: "home-mac", host: "127.0.0.1", port: 7435,
        pairAgainRecordID: again.id, keys: keys, file: folder.pairing, now: Date())
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test",
        makeDialer: { url in PhoneTestDialer(host: url.port == 7435 ? pairingHost : url.port == 7434 ? other : held, url: url) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("the other record is ready and the request waits") {
        model.hosts.last?.state == .ready && model.pairingState == PairingState.waiting
    }
    #expect(await held.dials == 0, "the record of a Pair again is not connected while its pairing.json waits")
    #expect(model.hosts.map(\.record.id) == [again.id, normal.id], "it is listed")
    await model.stop()
}

@MainActor @Test func a707_colorForReachesPairing() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    await host.openOffer(code: "K7QDM2XR9FTP")
    let keys = MemoryDeviceKeys()
    let model = phoneModel(folder, host: host, keys: keys, colorFor: { records in records.isEmpty ? "#123456" : "#654321" })
    model.start()
    try model.pair(
        code: "K7QDM2XR9FTP", phoneName: "Marc's iPhone", shownName: "home-mac", host: "127.0.0.1", port: 7433, pairAgainRecordID: nil)
    #expect(model.pairingRequest != nil, "set at once")
    await phoneEventually("the request waits for the owner") { model.pairingState == PairingState.waiting }
    try await host.answerPair(.allowed)
    await phoneEventually("paired") { if case .paired = model.pairingState { true } else { false } }
    guard case .paired(let record) = model.pairingState else { return }
    #expect(record.colorHex == "#123456", "the color of the closure given to PhoneModel")
    #expect(try folder.records.load().map(\.colorHex) == ["#123456"])
    await model.stop()
}

@MainActor @Test func a707_chatCatchingUpUntilCurrent() async throws {
    let (model, host, record, folder) = try await modelWithOneRecord()
    defer { folder.remove() }
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    await host.hold("session:chat-1")
    model.watchChat("chat-1", on: record.id)
    #expect(model.chatCatchingUp, "behind from watchChat (A724)")
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.chatCatchingUp, "still behind while no answer came")
    try await host.release("session:chat-1")
    await phoneEventually("current after the reset") { model.chatCatchingUp == false }

    // A lost connection: behind again until resume_current.
    await host.set(sessionResume: .current)
    await host.hold("session:chat-1")
    await host.dropAll()
    await phoneEventually("behind after the loss") { model.chatCatchingUp }
    await phoneEventually("resubscribed") { await host.subscribes.filter { $0 == "session:chat-1" }.count == 2 }
    #expect(model.chatCatchingUp, "the answer is held")
    try await host.release("session:chat-1")
    await phoneEventually("current after resume_current") { model.chatCatchingUp == false }
    await model.stop()
}

@MainActor @Test func a707_chatCatchingUpUntilDelta() async throws {
    let (model, host, record, folder) = try await modelWithOneRecord()
    defer { folder.remove() }
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("current after the reset") { model.chatCatchingUp == false && model.chat?.state.chat.chatID == "chat-1" }
    await host.set(sessionResume: .delta([phoneApproval("req-1", tool: "Bash", seq: 1)]))
    await host.hold("session:chat-1")
    await host.dropAll()
    await phoneEventually("behind after the loss") { model.chatCatchingUp }
    await phoneEventually("resubscribed") { await host.subscribes.filter { $0 == "session:chat-1" }.count == 2 }
    try await host.release("session:chat-1")
    await phoneEventually("current after the events of the delta") { model.chatCatchingUp == false && model.chat?.state.approvals.count == 1 }
    await model.stop()
}

@MainActor @Test func a707_chatFactsFromTheStream() async throws {
    let (model, host, record, folder) = try await modelWithOneRecord()
    defer { folder.remove() }
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("current") { model.chatCatchingUp == false && model.chat?.state.chat.chatID == "chat-1" }
    for event in phoneTurn("turn-1", from: 1, status: .failed) { try await host.pushSessionEvent(event, chat: "chat-1") }
    await phoneEventually("the last turn failed") { model.chatFacts["chat-1"]?.lastTurnFailed == true }
    try await host.pushSessionEvent(phoneApproval("req-1", tool: "Bash", seq: 3), chat: "chat-1")
    await phoneEventually("the tool of the approval") { model.chatFacts["chat-1"]?.approvalTool == "Bash" }
    await phoneEventually("seen while on screen") { model.chatFacts["chat-1"]?.seenSeq == 3 }
    for event in phoneTurn("turn-2", from: 4, status: .completed) { try await host.pushSessionEvent(event, chat: "chat-1") }
    await phoneEventually("a turn that ends well") { model.chatFacts["chat-1"]?.lastTurnFailed == false }
    model.unwatchChat()
    #expect(model.chatFacts["chat-1"]?.seenSeq == 5, "kept for the run")
    await model.stop()
}

@MainActor @Test func a707_commandsReachTheHost() async throws {
    let (model, host, record, folder) = try await modelWithOneRecord()
    defer { folder.remove() }
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("current") { model.chatCatchingUp == false && model.chat?.state.chat.chatID == "chat-1" }
    try await model.send("hello")
    model.interruptChat()
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .allowOnce, choiceID: "c-1")
    model.answer(chatID: "chat-1", requestID: "req-2", decision: .deny, choiceID: "")
    await phoneEventually("four commands") { await host.commands.count >= 4 }
    let commands = await host.commands
    guard case .sendPrompt(let prompt) = commands.first(where: { if case .sendPrompt = $0 { true } else { false } }) else {
        Issue.record("no send_prompt")
        return
    }
    #expect(prompt.chatID == "chat-1")
    #expect(prompt.blocks.map(\.text) == ["hello"], "one text block")
    #expect(commands.contains { if case .interruptChat(let i) = $0 { i.chatID == "chat-1" } else { false } })
    let answers = commands.compactMap { if case .answerApproval(let a) = $0 { a } else { nil } }
    #expect(answers.map(\.requestID).sorted() == ["req-1", "req-2"])
    let first = answers.first { $0.requestID == "req-1" }
    #expect(first?.decision == .allowOnce)
    #expect(first?.choiceID == "c-1")
    #expect(first?.chatID == "chat-1")
    #expect(answers.first { $0.requestID == "req-2" }?.choiceID == "")
    await model.stop()
}

@MainActor @Test func a707_stopKeepsRejectedAndKeyMissing() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let (refusing, fine) = (PhoneTestHost(), PhoneTestHost())
    await refusing.set(rejectCode: .revoked)
    let keys = MemoryDeviceKeys()
    let revoked = try await pairedRecord(name: "Home Mac", host: refusing, keys: keys)
    var noKey = try await pairedRecord(name: "Studio", url: URL(string: "ws://127.0.0.1:7436/v1/socket"), host: fine, keys: keys)
    noKey.hostKey = nil
    let working = try await pairedRecord(name: "Work Mac", url: URL(string: "ws://127.0.0.1:7434/v1/socket"), host: fine, keys: keys)
    try folder.records.save([revoked, noKey, working])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { url in PhoneTestDialer(host: url.port == 7433 ? refusing : fine, url: url) }, hasTailnet: { true },
        timing: phoneTestTiming)
    model.start()
    await phoneEventually("rejected, keyMissing and ready") {
        model.hosts.map(\.state) == [.rejected(.revoked), .keyMissing, .ready]
    }
    #expect(model.hosts.map(\.row) == [.revoked, .keyMissing, nil], "a record with no host key shows row 23")
    await model.stop()
    await phoneEventually("the working host stopped") { model.hosts.last?.state == .disconnected }
    #expect(model.hosts.map(\.state) == [.rejected(.revoked), .keyMissing, .disconnected], "rejected and keyMissing are kept")
    #expect(model.hosts.map(\.row) == [.revoked, .keyMissing, nil])
}

@MainActor @Test func a707_presenceWhenReady() async throws {
    let (model, host, _, folder) = try await modelWithOneRecord()
    defer { folder.remove() }
    model.presence = PhonePresence(active: true, chatID: nil)
    model.start()
    await phoneEventually("set_presence when the connection is ready") { await host.presences.contains { $0.active && $0.chatID.isEmpty } }
    let first = await host.presences.count
    await host.dropAll()
    await phoneEventually("again on the new socket") {
        let sent = await host.presences.count
        let dials = await host.dials
        return sent > first && dials == 2
    }
    await model.stop()
}

@MainActor @Test func a707_tryAgainDialsAtOnce() async throws {
    let (model, host, record, folder) = try await modelWithOneRecord()
    defer { folder.remove() }
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    model.start(recordID: record.id)
    await phoneEventually("a new dial at once, and ready again") { await host.dials == 2 && model.hosts.first?.state == .ready }
    await model.stop()
}

// MARK: The answer of an approval on its way (card A716, round 2)

/// `approval_resolved` of `requestID`, at `seq`.
private func a707_resolved(_ requestID: String, seq: UInt64) -> PWAgentEvent {
    var event = PWAgentEvent()
    event.seq = seq
    event.itemID = "item-\(requestID)"
    event.approvalResolved.requestID = requestID
    event.approvalResolved.outcome = .allowOnce
    event.approvalResolved.by = .user
    return event
}

/// A model whose chat `chat-1` is current, with `req-1` waiting in its reset
/// when `pending`.
@MainActor
private func a707_modelWithApproval(pending: Bool) async throws -> (PhoneModel, PhoneTestHost, HostRecord, PhoneTempFolder) {
    let host = PhoneTestHost()
    let (model, _, record, folder) = try await modelWithOneRecord(host)
    var session = phoneSession(seq: pending ? 1 : 0)
    if pending { session.pendingApprovals = [phoneApproval("req-1", tool: "Bash", seq: 1)] }
    await host.set(session: session, for: "chat-1")
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("current") { model.chatCatchingUp == false && model.chat?.state.chat.chatID == "chat-1" }
    return (model, host, record, folder)
}

private let a707_key = PhoneApprovalKey(chatID: "chat-1", requestID: "req-1")

private func a707_answers(_ host: PhoneTestHost, _ requestID: String) async -> [PWAnswerApproval] {
    await host.commands.compactMap { if case .answerApproval(let a) = $0, a.requestID == requestID { a } else { nil } }
}

@MainActor @Test func a707_answerOnItsWayUntilResolved() async throws {
    let (model, host, _, folder) = try await a707_modelWithApproval(pending: false)
    defer { folder.remove() }
    try await host.pushSessionEvent(phoneApproval("req-1", tool: "Bash", seq: 1), chat: "chat-1")
    await phoneEventually("the approval waits") { model.chat?.state.approvals.count == 1 }
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .allowOnce, choiceID: "")
    #expect(model.answersOnTheirWay[a707_key] == PhoneApprovalAnswer(decision: .allowOnce, choiceID: ""), "set before answer returns")
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .deny, choiceID: "")
    #expect(model.answersOnTheirWay[a707_key]?.decision == .allowOnce, "a second tap does nothing")
    #expect(model.failedAnswers.isEmpty)
    await phoneEventually("the host got the answer") { await a707_answers(host, "req-1").count == 1 }
    #expect(model.answersOnTheirWay[a707_key] != nil, "done alone does not end it: the request still waits")
    try await host.pushSessionEvent(a707_resolved("req-1", seq: 2), chat: "chat-1")
    await phoneEventually("resolved ends it") { model.answersOnTheirWay[a707_key] == nil }
    #expect(model.failedAnswers.isEmpty)
    #expect(await a707_answers(host, "req-1").map(\.decision) == [.allowOnce], "one answer, the first tap")
    await model.stop()
}

@MainActor @Test func a707_answerKeptOverADrop() async throws {
    let (model, host, _, folder) = try await a707_modelWithApproval(pending: true)
    defer { folder.remove() }
    #expect(model.chat?.state.approvals.count == 1)
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .deny, choiceID: "")
    await phoneEventually("the host got the answer") { await a707_answers(host, "req-1").isEmpty == false }
    await host.set(sessionResume: .current)
    await host.dropAll()
    await phoneEventually("behind after the loss") { model.chatCatchingUp }
    await phoneEventually("current again") { model.chatCatchingUp == false }
    #expect(model.answersOnTheirWay[a707_key]?.decision == .deny, "a drop does not end the answer")
    await model.stop()
}

@MainActor @Test func a707_resetThatStillHoldsTheRequestAfterDoneEndsIt() async throws {
    let (model, host, record, folder) = try await a707_modelWithApproval(pending: true)
    defer { folder.remove() }
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .allowOnce, choiceID: "")
    await phoneEventually("the host got the answer") { await a707_answers(host, "req-1").isEmpty == false }
    // Each watch gives a reset that still holds req-1; one of them comes
    // after the model got `done`, and that one ends the answer.
    await phoneEventually("a reset after done ends it") {
        if model.answersOnTheirWay[a707_key] == nil { return true }
        model.unwatchChat()
        model.watchChat("chat-1", on: record.id)
        await phoneEventually("current") { model.chatCatchingUp == false && model.chat?.state.approvals.count == 1 }
        return model.answersOnTheirWay[a707_key] == nil
    }
    #expect(model.failedAnswers.isEmpty)
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .deny, choiceID: "")
    #expect(model.answersOnTheirWay[a707_key]?.decision == .deny, "the owner may answer again")
    await model.stop()
}

@MainActor @Test func a707_resetWithoutTheRequestEndsIt() async throws {
    let (model, host, record, folder) = try await a707_modelWithApproval(pending: false)
    defer { folder.remove() }
    try await host.pushSessionEvent(phoneApproval("req-1", tool: "Bash", seq: 1), chat: "chat-1")
    await phoneEventually("the approval waits") { model.chat?.state.approvals.count == 1 }
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .allowOnce, choiceID: "")
    model.unwatchChat()
    #expect(model.answersOnTheirWay[a707_key] != nil, "kept while the chat is not watched")
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("the reset holds no approval") { model.chatCatchingUp == false && model.answersOnTheirWay[a707_key] == nil }
    #expect(model.failedAnswers.isEmpty)
    await model.stop()
}

@MainActor @Test func a707_failedAnswerTurnsTheButtonsOn() async throws {
    let (model, _, _, folder) = try await a707_modelWithApproval(pending: true)
    defer { folder.remove() }
    // A choice ID that makes the frame larger than a message may be:
    // `Connection.run` throws at once.
    let tooLarge = String(repeating: "x", count: Limits.maxMessageFrame + 1)
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .allowOnce, choiceID: tooLarge)
    #expect(model.answersOnTheirWay[a707_key] != nil)
    await phoneEventually("failed") { model.answersOnTheirWay[a707_key] == nil && model.failedAnswers.contains(a707_key) }
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .deny, choiceID: "")
    #expect(model.failedAnswers.contains(a707_key) == false, "a new answer clears the failure")
    #expect(model.answersOnTheirWay[a707_key]?.decision == .deny)
    await model.stop()
}

@MainActor @Test func a707_answersAreKeptByChat() async throws {
    let (model, _, _, folder) = try await a707_modelWithApproval(pending: true)
    defer { folder.remove() }
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .allowOnce, choiceID: "")
    #expect(model.answersOnTheirWay[PhoneApprovalKey(chatID: "chat-2", requestID: "req-1")] == nil, "the same request ID in another chat")
    await model.stop()
}

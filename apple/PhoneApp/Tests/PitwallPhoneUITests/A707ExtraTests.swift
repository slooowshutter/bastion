import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Tests of card A707 that the acceptance tests do not reach: the reasons for
// a chat to be behind, the new watch after a failed stream, the record of a
// "Pair again", two requests, the answers, the lanes of the resizes, and
// each branch that refuses. No test waits a fixed time: a check that
// something did not happen waits for a later sign that the model went past
// the point where it would have happened.

/// A model with one record of `host`, saved in its folder.
@MainActor
private func extraModel(
    _ host: PhoneTestHost = PhoneTestHost(), snapshot: PWHostSnapshot = phoneSnapshot(), session: PWSessionReset = phoneSession(),
    timing: ConnectionTiming = phoneTestTiming
) async throws -> (PhoneModel, PhoneTestHost, HostRecord, PhoneTempFolder) {
    let folder = try PhoneTempFolder().make()
    await host.set(snapshot: snapshot)
    await host.set(session: session, for: "chat-1")
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { PhoneTestDialer(host: host, url: $0) }, hasTailnet: { true }, timing: timing,
        makeTerminalSurface: { PhoneRecordingSurface() })
    return (model, host, record, folder)
}

/// A model whose `host` stream is current and whose chat `chat-1` is watched.
@MainActor
private func extraWatching(
    _ host: PhoneTestHost = PhoneTestHost(), snapshot: PWHostSnapshot = phoneSnapshot(), session: PWSessionReset = phoneSession(),
    timing: ConnectionTiming = phoneTestTiming
) async throws -> (PhoneModel, PhoneTestHost, HostRecord, PhoneTempFolder) {
    let (model, host, record, folder) = try await extraModel(host, snapshot: snapshot, session: session, timing: timing)
    model.start()
    await phoneEventually("ready and current") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    model.watchChat("chat-1", on: record.id)
    return (model, host, record, folder)
}

/// An event that is stored at `seq` and changes nothing that a test reads.
private func extraEvent(_ seq: UInt64) -> PWAgentEvent {
    var event = PWAgentEvent()
    event.seq = seq
    event.turnID = "turn-\(seq)"
    event.turnStarted = PWTurnStarted()
    return event
}

/// `approval_resolved` of `requestID`, at `seq`.
private func extraResolved(_ requestID: String, seq: UInt64) -> PWAgentEvent {
    var event = PWAgentEvent()
    event.seq = seq
    event.itemID = "item-\(requestID)"
    event.approvalResolved.requestID = requestID
    event.approvalResolved.outcome = .allowOnce
    event.approvalResolved.by = .user
    return event
}

/// `chat_upserted` of the record of `chat` at `lastSeq`.
private func extraUpserted(_ chat: String = "chat-1", lastSeq: UInt64) -> PWHostEvent {
    var event = PWHostEvent()
    event.chatUpserted = phoneSnapshot(chat: chat, lastSeq: lastSeq).chats[0]
    return event
}

private func extraRemoved(_ chat: String) -> PWHostEvent {
    var event = PWHostEvent()
    event.chatRemoved.id = chat
    return event
}

/// The reset of `chat-1` at `seq`, with `title`, and `pending` approvals.
private func extraSession(seq: UInt64 = 0, title: String, pending: [PWAgentEvent] = []) -> PWSessionReset {
    var session = phoneSession(seq: seq)
    session.chat.title = title
    session.pendingApprovals = pending
    return session
}

/// `stream_error` with `ended` and `code` for the newest stream of `chat-1`.
private func extraStreamError(_ host: PhoneTestHost, _ code: PWErrorCode) async throws {
    let handle = try #require(await host.subscriber(of: "session:chat-1")?.handle)
    var message = PWHostMessage()
    message.streamError.handle = handle
    message.streamError.error.code = code
    message.streamError.error.message = "a fault of the host"
    message.streamError.ended = true
    try await host.push(message)
}

private func extraSessionSubscribes(_ host: PhoneTestHost) async -> Int {
    await host.subscribes.filter { $0 == "session:chat-1" }.count
}

/// Every call that the queue of `recordID` was given before this one was
/// made: a held terminal stream is subscribed after them, in the order of
/// the queue.
@MainActor
private func extraQueueDrained(_ model: PhoneModel, _ host: PhoneTestHost, _ recordID: String, marker: String) async throws {
    await host.hold("term:\(marker)")
    let queue = try #require(model.queue(ofRecord: recordID))
    queue.send(.watchTerminal(marker))
    await phoneEventually("the calls before the marker were made") { await host.subscribes.contains("term:\(marker)") }
}

// MARK: Catching up (point 1)

@MainActor @Test func a707_extraBehindUntilTheLastSeqOfTheHostStream() async throws {
    // The host stream says the chat is at 2; its stream answers with a reset
    // at 0 that says nothing more, so the connection says current at once.
    let (model, host, _, folder) = try await extraWatching(snapshot: phoneSnapshot(lastSeq: 2))
    defer { folder.remove() }
    await phoneEventually("the reset applied") { model.chat?.state.chat.chatID == "chat-1" }
    #expect(model.chatCatchingUp, "behind: the events up to 2 may still follow")
    try await host.pushSessionEvent(extraEvent(1), chat: "chat-1")
    await phoneEventually("event 1 applied") { model.chat?.state.lastSeq == 1 }
    #expect(model.chatCatchingUp, "still below 2")
    try await host.pushSessionEvent(extraEvent(2), chat: "chat-1")
    await phoneEventually("current at 2") { model.chatCatchingUp == false }
    await model.stop()
}

@MainActor @Test func a707_extraBehindFromTheConnection() async throws {
    let host = PhoneTestHost()
    await host.hold("session:chat-1")
    let (model, _, _, folder) = try await extraWatching(host)
    defer { folder.remove() }
    #expect(model.chatCatchingUp)
    await phoneEventually("subscribed") { await host.subscribes.contains("session:chat-1") }
    #expect(model.chatCatchingUp, "no answer yet")
    try await host.release("session:chat-1")
    await phoneEventually("current after the reset") { model.chatCatchingUp == false }
    model.unwatchChat()
    #expect(model.chatCatchingUp == false, "no chat, nothing behind")
    await model.stop()
}

@MainActor @Test func a707_extraBehindUntilTheHostStreamOfThisConnection() async throws {
    // The chat watched first waits for the reset of the `host` stream too.
    let host = PhoneTestHost()
    await host.hold("host")
    let (model, _, record, folder) = try await extraModel(host, snapshot: phoneSnapshot(lastSeq: 1))
    defer { folder.remove() }
    model.start()
    await phoneEventually("ready, the host stream held") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == true }
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("the chat stream answered") { model.chat?.state.chat.chatID == "chat-1" }
    #expect(model.chatCatchingUp, "the host stream has not answered")
    try await host.release("host")
    await phoneEventually("the host reset folded") { model.hosts.first?.catchingUp == false }
    #expect(model.chatCatchingUp, "behind until 1")
    try await host.pushSessionEvent(extraEvent(1), chat: "chat-1")
    await phoneEventually("current at 1") { model.chatCatchingUp == false }
    await model.stop()
}

@MainActor @Test func a707_extraHostResetAfterTheChatWithAHigherLastSeq() async throws {
    let (model, host, _, folder) = try await extraWatching()
    defer { folder.remove() }
    await phoneEventually("current") { model.chatCatchingUp == false && model.chat?.state.chat.chatID == "chat-1" }
    // While the phone was away the chat went on to 2. After the loss the chat
    // stream answers at once with a reset at 0; the host stream is held.
    await host.set(snapshot: phoneSnapshot(lastSeq: 2))
    await host.set(session: extraSession(title: "After the loss"), for: "chat-1")
    await host.hold("host")
    await host.dropAll()
    await phoneEventually("the chat answered on the new connection, the host stream did not") {
        model.chat?.state.chat.title == "After the loss" && model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == true
    }
    #expect(model.chatCatchingUp, "the host stream of this connection has not answered")
    try await host.release("host")
    await phoneEventually("the host reset folded") { model.hosts.first?.catchingUp == false }
    #expect(model.chatCatchingUp, "behind: the events up to 2 are still to come")
    try await host.pushSessionEvent(extraEvent(1), chat: "chat-1")
    try await host.pushSessionEvent(extraEvent(2), chat: "chat-1")
    await phoneEventually("current at 2") { model.chatCatchingUp == false && model.chat?.state.lastSeq == 2 }
    await model.stop()
}

@MainActor @Test func a707_extraHostResetAfterTheChatWithALowerLastSeq() async throws {
    let (model, host, _, folder) = try await extraWatching(snapshot: phoneSnapshot(lastSeq: 5), session: phoneSession(seq: 5))
    defer { folder.remove() }
    await phoneEventually("current at 5") { model.chatCatchingUp == false && model.chat?.state.lastSeq == 5 }
    // The engine starts again with a journal that lost its end: the chat is
    // at 3 now (CONTRACTS-3.md 6.5).
    await host.set(snapshot: phoneSnapshot(lastSeq: 3))
    await host.set(session: extraSession(seq: 3, title: "Restarted"), for: "chat-1")
    await host.hold("host")
    await host.dropAll()
    await phoneEventually("the chat answered at 3, the host stream did not") {
        model.chat?.state.chat.title == "Restarted" && model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == true
    }
    #expect(model.chat?.state.lastSeq == 3)
    #expect(model.chatCatchingUp)
    try await host.release("host")
    await phoneEventually("current at 3, with no more event") { model.hosts.first?.catchingUp == false && model.chatCatchingUp == false }
    await model.stop()
}

@MainActor @Test func a707_extraChatThatStreamsStaysCurrent() async throws {
    let (model, host, record, folder) = try await extraWatching()
    defer { folder.remove() }
    await phoneEventually("current") { model.chatCatchingUp == false && model.chat?.state.chat.chatID == "chat-1" }
    for seq in UInt64(1)...3 {
        // The host stream tells the new number before the chat stream gives the event.
        try await host.pushHostEvent(extraUpserted(lastSeq: seq))
        await phoneEventually("the host stream at \(seq)") {
            model.hosts.first?.work.chats.first?.lastSeq == seq && model.chat?.state.chat.lastSeq == seq
        }
        #expect(model.chatCatchingUp == false, "current while it streams")
        try await host.pushSessionEvent(extraEvent(seq), chat: "chat-1")
        await phoneEventually("event \(seq)") { model.chat?.state.lastSeq == seq }
        #expect(model.chatCatchingUp == false)
    }
    #expect(model.chatRecordID == record.id)
    await model.stop()
}

// MARK: A stream that fails (point 2)

@MainActor @Test func a707_extraStreamThatFailsEverySubscribeIsWatchedAgainOnce() async throws {
    let host = PhoneTestHost()
    await host.hold("session:chat-1")
    let (model, _, record, folder) = try await extraWatching(host)
    defer { folder.remove() }
    await phoneEventually("subscribed") { await extraSessionSubscribes(host) == 1 }
    try await extraStreamError(host, .internal)
    await phoneEventually("watched again") { await extraSessionSubscribes(host) == 2 }
    try await extraStreamError(host, .internal)
    #expect(model.chatCatchingUp)
    // The sign: the next connection subscribes the chat again (PitwallKit),
    // and its answer comes after the second failure on the chat stream.
    await host.dropAll()
    try await host.release("session:chat-1")
    await phoneEventually("current on the next connection") { model.chatCatchingUp == false && model.chat?.state.chat.chatID == "chat-1" }
    try await extraQueueDrained(model, host, record.id, marker: "sign")
    #expect(await extraSessionSubscribes(host) == 3, "one new watch for the watch, then only the one of the next connection")
    await model.stop()
}

@MainActor @Test func a707_extraFailedStreamIsWatchedAgainAfterTheFirstWait() async throws {
    // A first wait above 0: the new watch goes after it.
    let timing = ConnectionTiming(pingInterval: 30, handshakeTimeout: 2, probeTimeout: 0.2, reconnectDelays: [0.05, 0.05])
    let (model, host, _, folder) = try await extraWatching(timing: timing)
    defer { folder.remove() }
    await phoneEventually("current") { model.chatCatchingUp == false && model.chat?.state.chat.chatID == "chat-1" }
    try await extraStreamError(host, .internal)
    await phoneEventually("behind") { model.chatCatchingUp }
    await phoneEventually("watched again") { await extraSessionSubscribes(host) == 2 }
    await phoneEventually("current again") { model.chatCatchingUp == false }
    // The screen opens the chat again: a new watch may be watched again once more.
    model.watchChat("chat-1", on: try #require(model.chatRecordID))
    await phoneEventually("watched by the screen") { await extraSessionSubscribes(host) == 3 }
    await phoneEventually("current") { model.chatCatchingUp == false }
    try await extraStreamError(host, .internal)
    await phoneEventually("watched again for the new watch") { await extraSessionSubscribes(host) == 4 }
    await phoneEventually("current again") { model.chatCatchingUp == false }
    await model.stop()
}

@MainActor @Test func a707_extraNotFoundIsNotWatchedAgain() async throws {
    let (model, host, record, folder) = try await extraWatching()
    defer { folder.remove() }
    await phoneEventually("current") { model.chatCatchingUp == false && model.chat?.state.chat.chatID == "chat-1" }
    try await extraStreamError(host, .notFound)
    // An event of the host stream after it: the connection read the error.
    try await host.pushHostEvent(extraUpserted("chat-9", lastSeq: 0))
    await phoneEventually("the error was read") { model.hosts.first?.work.chats.contains { $0.chatID == "chat-9" } == true }
    // A watch made by the test, not by the model: its reset comes after the
    // error on the chat stream.
    await host.set(session: extraSession(title: "Watched by the test"), for: "chat-1")
    try #require(model.queue(ofRecord: record.id)).send(.watchChat("chat-1"))
    await phoneEventually("the reset of that watch") { model.chat?.state.chat.title == "Watched by the test" }
    try await extraQueueDrained(model, host, record.id, marker: "sign")
    #expect(await extraSessionSubscribes(host) == 2, "a chat that is gone is not asked again by the model")
    await model.stop()
}

// MARK: Facts and what is forgotten (points 6 and 8)

@MainActor @Test func a707_extraFactsForgottenWhenTheChatIsGone() async throws {
    let (model, host, _, folder) = try await extraWatching()
    defer { folder.remove() }
    await phoneEventually("current") { model.chatCatchingUp == false && model.chat?.state.chat.chatID == "chat-1" }
    try await host.pushSessionEvent(phoneApproval("req-1", tool: "Bash", seq: 1), chat: "chat-1")
    await phoneEventually("facts") { model.chatFacts["chat-1"]?.approvalTool == "Bash" }
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .allowOnce, choiceID: "")
    try await host.pushHostEvent(extraRemoved("chat-1"))
    await phoneEventually("forgotten") { model.chatFacts["chat-1"] == nil && model.answersOnTheirWay.isEmpty }
    await model.stop()
}

@MainActor @Test func a707_extraFactsFollowOnlyTheEventsThatChangeThem() async throws {
    let (model, host, _, folder) = try await extraWatching()
    defer { folder.remove() }
    await phoneEventually("current") { model.chatCatchingUp == false && model.chat?.state.chat.chatID == "chat-1" }
    for event in phoneTurn("turn-1", from: 1, status: .failed) { try await host.pushSessionEvent(event, chat: "chat-1") }
    await phoneEventually("the turn failed") { model.chatFacts["chat-1"] == PhoneChatFacts(seenSeq: 2, lastTurnFailed: true, approvalTool: "") }
    // A text delta (transient) changes no fact.
    var started = PWAgentEvent()
    started.seq = 3
    started.itemID = "item-1"
    started.itemStarted.item.itemID = "item-1"
    try await host.pushSessionEvent(started, chat: "chat-1")
    var delta = PWAgentEvent()
    delta.itemID = "item-1"
    delta.itemDelta.text = "hello"
    try await host.pushSessionEvent(delta, chat: "chat-1")
    try await host.pushSessionEvent(phoneApproval("req-1", tool: "Edit", seq: 4), chat: "chat-1")
    await phoneEventually("the approval") { model.chatFacts["chat-1"]?.approvalTool == "Edit" }
    #expect(model.chatFacts["chat-1"] == PhoneChatFacts(seenSeq: 4, lastTurnFailed: true, approvalTool: "Edit"))
    try await host.pushSessionEvent(extraResolved("req-1", seq: 5), chat: "chat-1")
    await phoneEventually("resolved") { model.chatFacts["chat-1"] == PhoneChatFacts(seenSeq: 5, lastTurnFailed: true, approvalTool: "") }
    await model.stop()
}

@MainActor @Test func a707_extraAddForgetsNothingUntilItsHostStreamIsCurrent() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let (first, second) = (PhoneTestHost(), PhoneTestHost())
    await first.set(snapshot: phoneSnapshot())
    await first.set(session: phoneSession(), for: "chat-1")
    await second.set(snapshot: phoneSnapshot(workspace: "ws-2", name: "Admin charts", chat: "chat-2"))
    let keys = MemoryDeviceKeys()
    let one = try await pairedRecord(name: "Home Mac", host: first, keys: keys)
    let two = try await pairedRecord(name: "Work Mac", url: URL(string: "ws://127.0.0.1:7434/v1/socket"), host: second, keys: keys)
    try folder.records.save([one, two])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { url in PhoneTestDialer(host: url.port == 7434 ? second : first, url: url) }, hasTailnet: { true },
        timing: phoneTestTiming)
    model.start()
    await phoneEventually("both current") { model.hosts.count == 2 && model.hosts.allSatisfy { $0.state == .ready && !$0.catchingUp } }
    model.watchChat("chat-1", on: one.id)
    await phoneEventually("current") { model.chatCatchingUp == false && model.chat?.state.chat.chatID == "chat-1" }
    try await first.pushSessionEvent(phoneApproval("req-1", tool: "Bash", seq: 1), chat: "chat-1")
    await phoneEventually("facts") { model.chatFacts["chat-1"]?.approvalTool == "Bash" }
    let key = PhoneApprovalKey(chatID: "chat-1", requestID: "req-1")
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .allowOnce, choiceID: String(repeating: "x", count: Limits.maxMessageFrame + 1))
    await phoneEventually("a failed answer") { model.failedAnswers.contains(key) }
    model.unwatchChat()

    // The record of the first host is replaced; its new host stream is held.
    await first.hold("host")
    model.add(one)
    #expect(model.hosts.first?.work.chats.isEmpty == true)
    // The other host's stream lists chats and removes one: its word is only about its own chats.
    try await second.pushHostEvent(extraUpserted("chat-3", lastSeq: 0))
    try await second.pushHostEvent(extraRemoved("chat-3"))
    await phoneEventually("the other host folded its events") {
        model.hosts.last?.work.chats.map(\.chatID) == ["chat-2"] && model.hosts.first?.state == .ready
    }
    #expect(model.chatFacts["chat-1"] != nil, "the facts of the replaced host stay")
    #expect(model.failedAnswers.contains(key), "and its failed answers")

    try await first.release("host")
    await phoneEventually("the new host stream is current") { model.hosts.first?.catchingUp == false }
    #expect(model.chatFacts["chat-1"] != nil, "it still lists chat-1")
    try await first.pushHostEvent(extraRemoved("chat-1"))
    await phoneEventually("gone on the word of its own host") { model.chatFacts["chat-1"] == nil && !model.failedAnswers.contains(key) }
    await model.stop()
}

// MARK: Answers (points 5 and 10)

private func extraAnswers(_ host: PhoneTestHost, _ requestID: String) async -> [PWAnswerApproval] {
    await host.commands.compactMap { if case .answerApproval(let a) = $0, a.requestID == requestID { a } else { nil } }
}

@MainActor @Test func a707_extraAnswerOnlyForTheChatOnScreen() async throws {
    let session = extraSession(seq: 1, title: "Tie-break rule", pending: [phoneApproval("req-1", tool: "Bash", seq: 1)])
    let (model, host, record, folder) = try await extraWatching(session: session)
    defer { folder.remove() }
    await phoneEventually("current") { model.chatCatchingUp == false && model.chat?.state.approvals.count == 1 }
    // A view of another chat that is gone taps a button.
    model.answer(chatID: "chat-2", requestID: "req-1", decision: .allowOnce, choiceID: "")
    #expect(model.answersOnTheirWay.isEmpty, "nothing for a chat that is not on screen")
    #expect(model.failedAnswers.isEmpty)
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .deny, choiceID: "")
    await phoneEventually("the answer of the chat on screen reached the host") { await extraAnswers(host, "req-1").count == 1 }
    #expect(await extraAnswers(host, "req-1").map(\.chatID) == ["chat-1"], "the answer for chat-2 was never sent")
    model.unwatchChat()
    model.answer(chatID: "chat-1", requestID: "req-2", decision: .deny, choiceID: "")
    #expect(model.answersOnTheirWay[PhoneApprovalKey(chatID: "chat-1", requestID: "req-2")] == nil, "no chat on screen: nothing")
    #expect(model.failedAnswers.isEmpty)
    // Back on screen, the chat sends again.
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("current") { model.chatCatchingUp == false && model.chat?.state.approvals.count == 1 }
    model.answer(chatID: "chat-1", requestID: "req-2", decision: .deny, choiceID: "")
    await phoneEventually("sent") { await extraAnswers(host, "req-2").count == 1 }
    await model.stop()
}

@MainActor @Test func a707_extraAnswersAreKeptByChat() async throws {
    let host = PhoneTestHost()
    let pending = [phoneApproval("req-1", tool: "Bash", seq: 1)]
    await host.set(session: extraSession(seq: 1, title: "Second", pending: pending), for: "chat-2")
    var snapshot = phoneSnapshot()
    snapshot.chats.append(phoneSnapshot(chat: "chat-2").chats[0])
    let (model, _, record, folder) = try await extraWatching(
        host, snapshot: snapshot, session: extraSession(seq: 1, title: "First", pending: pending))
    defer { folder.remove() }
    let (one, two) = (PhoneApprovalKey(chatID: "chat-1", requestID: "req-1"), PhoneApprovalKey(chatID: "chat-2", requestID: "req-1"))
    await phoneEventually("chat-1 current") { model.chatCatchingUp == false && model.chat?.state.approvals.count == 1 }
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .allowOnce, choiceID: "")
    model.watchChat("chat-2", on: record.id)
    await phoneEventually("chat-2 current") { model.chatCatchingUp == false && model.chat?.state.chat.title == "Second" }
    #expect(model.answersOnTheirWay[one]?.decision == .allowOnce, "kept for chat-1")
    #expect(model.answersOnTheirWay[two] == nil, "the same request ID in chat-2 is another approval")
    model.answer(chatID: "chat-2", requestID: "req-1", decision: .deny, choiceID: "")
    #expect(model.answersOnTheirWay[two]?.decision == .deny, "not blocked by the answer of chat-1")
    try await host.pushSessionEvent(extraResolved("req-1", seq: 2), chat: "chat-2")
    await phoneEventually("resolved in chat-2") { model.answersOnTheirWay[two] == nil }
    #expect(model.answersOnTheirWay[one]?.decision == .allowOnce, "the answer of chat-1 stays")
    await model.stop()
}

/// The results of `answer_approval` that a test holds back, and lets go one
/// at a time, in order.
actor A707HeldResults {
    private var held: Set<String> = []
    private var stash: [(id: String, wire: PhoneTestWire, frame: Data)] = []

    var count: Int { stash.count }

    func watch(_ commandID: String) { held.insert(commandID) }

    /// True when `frame` is a result to hold: it is kept.
    func keep(_ frame: Data, from wire: PhoneTestWire) -> Bool {
        guard case .message(let message)? = try? FrameCodec.decodeFromHost(frame), case .commandResult(let result)? = message.body,
            held.contains(result.commandID)
        else { return false }
        stash.append((result.commandID, wire, frame))
        return true
    }

    /// Lets the oldest result go, as it is or turned into an `INTERNAL` error.
    func releaseFirst(asError: Bool = false) async throws {
        guard !stash.isEmpty else { throw PhoneTestFailure("no result held") }
        let (id, wire, frame) = stash.removeFirst()
        held.remove(id)
        var out = frame
        if asError, case .message(var message) = try FrameCodec.decodeFromHost(frame) {
            message.commandResult.error.code = .internal
            message.commandResult.error.message = "a late fault"
            out = try FrameCodec.encode(message)
        }
        await wire.push(out)
    }
}

/// `PhoneTestTransport` that holds back the results of `answer_approval`.
private struct A707HeldTransport: Transport {
    let inner: PhoneTestTransport
    let held: A707HeldResults

    func send(_ frame: Data) async throws {
        if case .message(let message)? = try? FrameCodec.decodeFromClient(frame), case .command(let command)? = message.body,
            case .answerApproval? = command.body
        {
            await held.watch(command.commandID)
        }
        try await inner.send(frame)
    }

    func receive() async throws -> Data? {
        while true {
            guard let frame = try await inner.receive() else { return nil }
            if await held.keep(frame, from: inner.wire) { continue }
            return frame
        }
    }

    func close() async { await inner.close() }
}

private struct A707HeldDialer: TransportDialer {
    let host: PhoneTestHost
    let held: A707HeldResults
    let url: URL
    var endpoint: URL? { url }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return A707HeldTransport(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), held: held)
    }
}

/// A model whose chat `chat-1` is current with `req-1` waiting, on a host
/// whose results of `answer_approval` are held back.
@MainActor
private func extraHeldModel() async throws -> (PhoneModel, PhoneTestHost, HostRecord, PhoneTempFolder, A707HeldResults) {
    let folder = try PhoneTempFolder().make()
    let host = PhoneTestHost()
    let held = A707HeldResults()
    await host.set(snapshot: phoneSnapshot())
    await host.set(session: extraSession(seq: 1, title: "Start", pending: [phoneApproval("req-1", tool: "Bash", seq: 1)]), for: "chat-1")
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { A707HeldDialer(host: host, held: held, url: $0) }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("current, req-1 waits") { model.chatCatchingUp == false && model.chat?.state.approvals.count == 1 }
    return (model, host, record, folder, held)
}

/// Opens the chat again; its reset has `title` and still holds `req-1`.
@MainActor
private func extraReopen(_ model: PhoneModel, _ host: PhoneTestHost, _ record: HostRecord, title: String, seq: UInt64 = 1) async {
    await host.set(session: extraSession(seq: seq, title: title, pending: [phoneApproval("req-1", tool: "Bash", seq: seq)]), for: "chat-1")
    model.unwatchChat()
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("the reset \(title)") { model.chatCatchingUp == false && model.chat?.state.chat.title == title }
}

@MainActor @Test func a707_extraResetBeforeDoneKeepsTheAnswer() async throws {
    let (model, host, record, folder, held) = try await extraHeldModel()
    defer { folder.remove() }
    let key = PhoneApprovalKey(chatID: "chat-1", requestID: "req-1")
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .allowOnce, choiceID: "")
    await phoneEventually("the host answered, the result is held") { await held.count == 1 }
    await extraReopen(model, host, record, title: "Before done")
    #expect(model.answersOnTheirWay[key]?.decision == .allowOnce, "a reset before done keeps the answer: the host may not have it yet")
    try await held.releaseFirst()
    // Done alone does not end it; the next reset that still holds it does.
    await extraReopen(model, host, record, title: "After done")
    #expect(model.answersOnTheirWay[key] == nil, "a reset after done ends it")
    #expect(model.failedAnswers.isEmpty)
    await model.stop()
}

@MainActor @Test func a707_extraLateResultOfAnOlderAnswer() async throws {
    let (model, host, record, folder, held) = try await extraHeldModel()
    defer { folder.remove() }
    let key = PhoneApprovalKey(chatID: "chat-1", requestID: "req-1")
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .allowOnce, choiceID: "")
    await phoneEventually("the first result is held") { await held.count == 1 }
    // The request is resolved (from the Mac), then asked again with the same ID.
    try await host.pushSessionEvent(extraResolved("req-1", seq: 2), chat: "chat-1")
    await phoneEventually("the first answer ended") { model.answersOnTheirWay[key] == nil }
    try await host.pushSessionEvent(phoneApproval("req-1", tool: "Bash", seq: 3), chat: "chat-1")
    await phoneEventually("asked again") { model.chat?.state.approvals.count == 1 }
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .deny, choiceID: "")
    await phoneEventually("the second result is held") { await held.count == 2 }
    // The result of the first answer comes late, as a failure.
    try await held.releaseFirst(asError: true)
    // The sign: a command sent after it on the same connection came back.
    let connection = try #require(model.connection(ofRecord: record.id))
    var interrupt = PWInterruptChat()
    interrupt.chatID = "chat-1"
    _ = try await connection.run(.interruptChat(interrupt))
    #expect(model.answersOnTheirWay[key]?.decision == .deny, "the late result is not the one of the answer on its way")
    #expect(model.failedAnswers.contains(key) == false)
    await model.stop()
}

// MARK: The record of a "Pair again" (point 3)

@MainActor @Test func a707_extraPairAgainStopsTheRecordUntilTheRequestEnds() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let (recordHost, pairingHost) = (PhoneTestHost(), PhoneTestHost())
    await pairingHost.openOffer(code: "K7QDM2XR9FTP")
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: recordHost, keys: keys)
    try folder.records.save([record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { url in PhoneTestDialer(host: url.port == 7435 ? pairingHost : recordHost, url: url) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    try model.pair(
        code: "K7QDM2XR9FTP", phoneName: "Marc's iPhone", shownName: "home-mac", host: "127.0.0.1", port: 7435, pairAgainRecordID: record.id)
    await phoneEventually("the record stopped while its request waits") {
        model.hosts.first?.state == .disconnected && model.hosts.first?.catchingUp == false && model.pairingState == PairingState.waiting
    }
    #expect(await recordHost.openConnections() == 0)
    // "Try again" and a probe do nothing while the request lives.
    model.start(recordID: record.id)
    model.probe(recordID: record.id)
    try await pairingHost.answerPair(.denied)
    await phoneEventually("row 8") { model.pairingState == PairingState.row(.denied) }
    await phoneEventually("dialed again once the request is forgotten") {
        model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false
    }
    #expect(await recordHost.dials == 2, "the first connect, and the one after the request: none while it lived")
    model.endPairing()
    #expect(model.pairingState == nil)
    await model.stop()
}

@MainActor @Test func a707_extraHeldRecordStartsWhenItsRequestEnds() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let (recordHost, pairingHost) = (PhoneTestHost(), PhoneTestHost())
    await pairingHost.openOffer(code: "K7QDM2XR9FTP")
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: recordHost, keys: keys)
    try folder.records.save([record])
    _ = try PairingSession.makeRequest(
        code: "K7QDM2XR9FTP", phoneName: "Marc's iPhone", shownName: "home-mac", host: "127.0.0.1", port: 7435, pairAgainRecordID: record.id,
        keys: keys, file: folder.pairing, now: Date())
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { url in PhoneTestDialer(host: url.port == 7435 ? pairingHost : recordHost, url: url) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("the request waits") { model.pairingState == PairingState.waiting }
    #expect(await recordHost.dials == 0)
    #expect(model.hosts.first?.catchingUp == false, "a held record does not catch up")
    try await pairingHost.answerPair(.denied)
    await phoneEventually("the held record connects once the request is forgotten") {
        model.pairingState == PairingState.row(.denied) && model.hosts.first?.state == .ready
    }
    #expect(try folder.pairing.load() == nil)
    #expect(await recordHost.dials == 1)
    await model.stop()
}

// MARK: Two requests (point 4)

/// The states of a session that the model does not own.
@MainActor
private final class A707States {
    private(set) var seen: [PairingState] = []
    func add(_ state: PairingState) { seen.append(state) }
}

@MainActor @Test func a707_extraDeniedOldRequestLeavesTheNewOne() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let (recordHost, oldHost, newHost) = (PhoneTestHost(), PhoneTestHost(), PhoneTestHost())
    await oldHost.openOffer(code: "K7QDM2XR9FTP")
    await newHost.openOffer(code: "K7QDM2XR9FTP")
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: recordHost, keys: keys)
    try folder.records.save([record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test",
        makeDialer: { url in PhoneTestDialer(host: url.port == 7435 ? oldHost : url.port == 7436 ? newHost : recordHost, url: url) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }

    // The session of the old request runs on, as one whose stop came too
    // late: its "Pair again" of the same record uses the same account.
    let old = try PairingSession.makeRequest(
        code: "K7QDM2XR9FTP", phoneName: "Marc's iPhone", shownName: "home-mac", host: "127.0.0.1", port: 7435, pairAgainRecordID: record.id,
        keys: keys, file: folder.pairing, now: Date())
    let session = PairingSession(
        request: old, makeDialer: { PhoneTestDialer(host: oldHost, url: $0) }, file: folder.pairing, records: folder.records, keys: keys,
        build: "test", colorFor: { _ in "#4ade80" }, timing: .standard, hasTailnet: { true })
    let states = A707States()
    let reader = Task { @MainActor in
        for await state in session.states { states.add(state) }
    }
    await session.start()
    await phoneEventually("the old request waits") { states.seen.last == .waiting }

    // The owner starts a new pairing, and then DENIED reaches the old
    // session: it forgets its request after the new one was written.
    try model.pair(
        code: "K7QDM2XR9FTP", phoneName: "Marc's iPhone", shownName: "home-mac", host: "127.0.0.1", port: 7436, pairAgainRecordID: record.id)
    let new = try #require(model.pairingRequest)
    #expect(new.account == old.account)
    try await oldHost.answerPair(.denied)
    await phoneEventually("the old session forgot its request, the new one waits") {
        states.seen.last == .row(.denied) && model.pairingState == PairingState.waiting
    }
    let stored = try folder.pairing.load()
    #expect(stored?.deviceID == new.deviceID && stored?.clientNonce == new.clientNonce, "the new pairing.json stays")
    #expect(try keys.publicKey(account: new.account) == new.publicKey, "and its key")
    try await newHost.answerPair(.allowed)
    await phoneEventually("the new request pairs with its key") { if case .paired = model.pairingState { true } else { false } }
    await session.stop()
    reader.cancel()
    await model.stop()
}

// MARK: Resizes (point 9)

/// The resizes that a lane sent, with a first one that waits on purpose.
actor A707Resizes {
    private(set) var sent: [PWResizeTerminal] = []
    private var gate: CheckedContinuation<Void, Never>?
    private var open = false

    func send(_ resize: PWResizeTerminal) async {
        sent.append(resize)
        if resize.terminalID == "term-1", !open { await withCheckedContinuation { gate = $0 } }
    }

    func openGate() {
        open = true
        gate?.resume()
        gate = nil
    }

    func sizes(of terminalID: String) -> [String] {
        sent.filter { $0.terminalID == terminalID }.map { "\($0.cols)x\($0.rows)" }
    }
}

private func extraResize(_ terminalID: String, _ cols: UInt32, _ rows: UInt32) -> PWResizeTerminal {
    var resize = PWResizeTerminal()
    resize.terminalID = terminalID
    resize.cols = cols
    resize.rows = rows
    return resize
}

@MainActor @Test func a707_extraNewerSizeReplacesOneThatWaits() async throws {
    let made = A707Resizes()
    let lanes = ResizeLanes { await made.send($0) }
    await lanes.submit(extraResize("term-1", 40, 20))
    await phoneEventually("the first size left") { await made.sizes(of: "term-1") == ["40x20"] }
    await lanes.submit(extraResize("term-1", 50, 25))
    await lanes.submit(extraResize("term-1", 60, 30))
    // Another terminal has its own lane: it does not wait.
    await lanes.submit(extraResize("term-2", 80, 24))
    await phoneEventually("the other lane sent") { await made.sizes(of: "term-2") == ["80x24"] }
    #expect(await made.sizes(of: "term-1") == ["40x20"], "one at a time in a lane")
    await made.openGate()
    await phoneEventually("the newest size after the first") { await made.sizes(of: "term-1").count == 2 }
    #expect(await made.sizes(of: "term-1") == ["40x20", "60x30"], "the size that waited was replaced")
    // The lane is free again: a new size goes at once.
    await lanes.submit(extraResize("term-1", 70, 35))
    await phoneEventually("a new size") { await made.sizes(of: "term-1") == ["40x20", "60x30", "70x35"] }
}

@MainActor @Test func a707_extraTwoFitsEndAtTheSecondSize() async throws {
    let (model, host, record, folder) = try await extraModel()
    defer { folder.remove() }
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    let queue = try #require(model.queue(ofRecord: record.id))
    queue.send(.resize(terminalID: "term-1", cols: 40, rows: 20))
    queue.send(.resize(terminalID: "term-1", cols: 50, rows: 25))
    queue.send(.input(Data("x".utf8), terminalID: "term-1"))
    await phoneEventually("the second size reached the host") { await host.resizes.last.map { ($0.cols, $0.rows) == (50, 25) } == true }
    #expect(await host.resizes.map { "\($0.cols)x\($0.rows)" } == ["40x20", "50x25"], "in the order of the taps")
    await model.stop()
}

// MARK: The chat and the terminal on screen (point 10)

@MainActor @Test func a707_extraAddMovesTheChatOnScreen() async throws {
    let (model, host, record, folder) = try await extraWatching()
    defer { folder.remove() }
    await phoneEventually("current") { model.chatCatchingUp == false && model.chat?.state.chat.chatID == "chat-1" }
    let old = try #require(model.queue(ofRecord: record.id))
    model.add(record)
    #expect(old.isFinished)
    #expect(model.chat?.chatID == "chat-1")
    #expect(model.chatRecordID == record.id)
    #expect(model.chatCatchingUp, "behind on the new connection")
    await phoneEventually("watched on the new connection, current") {
        let dials = await host.dials
        let streams = await host.activeStreams()
        return dials == 2 && streams.contains("session:chat-1") && model.chatCatchingUp == false
    }
    #expect(await extraSessionSubscribes(host) == 2)
    await model.stop()
}

@MainActor @Test func a707_extraWatchAndUnwatchTerminal() async throws {
    // The terminal streams are held: no terminal event reaches the terminal
    // model (whose bodies are card A717's). Its events are A717's tests.
    let (model, host, record, folder) = try await extraModel()
    defer { folder.remove() }
    await host.hold("term:term-1")
    await host.hold("term:term-2")
    model.start()
    await phoneEventually("ready and current") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    model.watchTerminal("term-1", on: record.id)
    #expect(model.terminal?.terminalID == "term-1")
    await phoneEventually("term-1 subscribed") { await host.activeStreams().contains("term:term-1") }
    let surface = model.terminal?.surface
    model.watchTerminal("term-2", on: record.id)
    #expect(model.terminal?.terminalID == "term-2")
    #expect(model.terminal?.surface !== surface, "a new terminal has its own surface")
    await phoneEventually("term-1 unwatched, term-2 watched") {
        let streams = await host.activeStreams()
        return streams.contains("term:term-2") && !streams.contains("term:term-1")
    }
    model.unwatchTerminal()
    #expect(model.terminal == nil)
    await phoneEventually("term-2 unwatched") { await !host.activeStreams().contains("term:term-2") }
    model.watchTerminal("term-1", on: "no-such-record")
    #expect(model.terminal == nil, "no connection, no terminal")
    await model.stop()
}

@MainActor @Test func a707_extraStopWhileAStartRuns() async throws {
    let (model, host, record, folder) = try await extraModel()
    defer { folder.remove() }
    model.start()
    await model.stop()
    await phoneEventually("stopped") { model.hosts.first?.state == .disconnected }
    // A dial that was on its way when the stop came may still reach the
    // host; the connection closes it. Nothing of that start stays open.
    await phoneEventually("nothing open") { await host.openConnections() == 0 }
    model.start(recordID: record.id)
    await phoneEventually("one new connection") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let dials = await host.dials
    // The sign: "Try again" dials once more; a loop of the first start would show as one more connection.
    model.start(recordID: record.id)
    await phoneEventually("dialed again, ready") {
        let now = await host.dials
        return now == dials + 1 && model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false
    }
    #expect(await host.openConnections() == 1, "the start before the stop left nothing running")
    await model.stop()
}

// MARK: Branches that refuse

@MainActor @Test func a707_extraRecordWithNoFirstHostHasNoConnection() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    var record = try await pairedRecord(host: host, keys: keys)
    record.firstHostID = nil
    try folder.records.save([record])
    let model = phoneModel(folder, host: host, keys: keys)
    model.start()
    #expect(model.hosts.map(\.state) == [.keyMissing])
    #expect(model.hosts.map(\.row) == [.keyMissing])
    model.start(recordID: record.id)
    model.probe(recordID: record.id)
    model.watchChat("chat-1", on: record.id)
    #expect(model.chat == nil, "no connection, no chat")
    // No connection object exists to dial, after each of these calls.
    #expect(model.connection(ofRecord: record.id) == nil)
    #expect(model.queue(ofRecord: record.id) == nil)
    #expect(await host.dials == 0)
    #expect(model.hosts.map(\.state) == [.keyMissing], "it stays as it is")
    await model.stop()
    #expect(model.hosts.map(\.state) == [.keyMissing])
}

@MainActor @Test func a707_extraSecondStartDoesNothing() async throws {
    let (model, host, _, folder) = try await extraModel()
    defer { folder.remove() }
    model.start()
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    #expect(model.hosts.count == 1)
    #expect(await host.dials == 1)
    model.start(recordID: "no-such-record")
    model.probe(recordID: "no-such-record")
    #expect(model.connection(ofRecord: "no-such-record") == nil)
    await model.stop()
}

@MainActor @Test func a707_extraRecordsThatCannotBeReadCountAsNone() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    try Data("not json".utf8).write(to: folder.url.appendingPathComponent("hosts.json"))
    let model = phoneModel(folder, host: PhoneTestHost(), keys: MemoryDeviceKeys())
    model.start()
    #expect(model.hosts.isEmpty)
    await model.stop()
}

/// Something that only the `perform` of a queue holds.
private final class A707Held: Sendable {}

/// A box that does not keep what it points at.
@MainActor
private final class A707Weak {
    weak var value: A707Held?
}

/// A queue whose `perform` alone holds an object, so that the end of its
/// task shows.
@MainActor
private func extraQueue(_ made: A707Made, weak: A707Weak, connection: Connection) -> ConnectionQueue {
    let held = A707Held()
    weak.value = held
    return ConnectionQueue(connection: connection) { [held] call in
        _ = held
        await made.add(call)
    }
}

@MainActor @Test func a707_extraQueueTakesNothingAfterFinish() async throws {
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    let credentials = KeyedCredentials(
        deviceID: record.deviceID, build: "test", hostRecordID: record.id, account: record.id, hostID: phoneTestHostID,
        hostKey: await host.publicKey, keys: keys, hasTailnet: { true })
    let made = A707Made()
    await made.openGate()
    let weak = A707Weak()
    var queue: ConnectionQueue? = extraQueue(made, weak: weak, connection: Connection(dialer: PhoneTestDialer(host: host), keyed: credentials))
    queue?.send(.watchChat("chat-1"))
    queue?.finish()
    queue?.send(.unwatchChat("chat-1"))
    #expect(queue?.isFinished == true)
    queue = nil
    // The task of the queue ended: every call that it took was made.
    await phoneEventually("the task of the queue ended") { weak.value == nil }
    #expect(await made.calls == [.watchChat("chat-1")], "nothing after finish")
}

@MainActor @Test func a707_extraNoPresenceWhileInactive() async throws {
    let (model, host, _, folder) = try await extraModel()
    defer { folder.remove() }
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    model.presence = PhonePresence(active: true, chatID: "chat-1")
    // The sign: this presence is sent on the same connection after any that
    // the connect could have sent.
    await model.sendPresence(on: try #require(model.connection(ofRecord: model.hosts[0].id)))
    #expect(await host.presences.map(\.chatID) == ["chat-1"], "none while the app was not active")
    await model.stop()
}

@MainActor @Test func a707_extraNoChatOnScreen() async throws {
    let (model, host, _, folder) = try await extraModel()
    defer { folder.remove() }
    model.start()
    await #expect(throws: (any Error).self) { try await model.send("hello") }
    model.loadOlder()
    model.interruptChat()
    model.unwatchChat()
    // An answer with no chat on screen is not sent, and turns nothing on.
    model.answer(chatID: "chat-1", requestID: "req-1", decision: .deny, choiceID: "")
    #expect(model.answersOnTheirWay.isEmpty)
    #expect(model.failedAnswers.isEmpty)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    #expect(await host.commands.isEmpty)
    await model.stop()
}

@MainActor @Test func a707_extraEndPairingLeavesARunningSession() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    await host.openOffer(code: "K7QDM2XR9FTP")
    let keys = MemoryDeviceKeys()
    let model = phoneModel(folder, host: host, keys: keys)
    model.start()
    model.endPairing()
    #expect(model.pairingState == nil, "nothing to end")
    try model.pair(
        code: "K7QDM2XR9FTP", phoneName: "Marc's iPhone", shownName: "home-mac", host: "127.0.0.1", port: 7433, pairAgainRecordID: nil)
    await phoneEventually("waiting") { model.pairingState == PairingState.waiting }
    model.endPairing()
    #expect(model.pairingState == PairingState.waiting, "a session that runs is left alone")
    #expect(model.pairingRequest != nil)
    model.takeUpPairing()
    try await host.answerPair(.denied)
    await phoneEventually("row 8") { model.pairingState == PairingState.row(.denied) }
    // A second session would have had to dial to show any state: the row
    // came from the first one alone.
    #expect(await host.dials == 1, "a session runs already: nothing is taken up")
    model.endPairing()
    #expect(model.pairingState == nil)
    #expect(model.pairingRequest == nil)
    #expect(model.pairingName == "")
    await model.stop()
}

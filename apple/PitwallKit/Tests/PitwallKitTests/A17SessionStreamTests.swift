import Foundation
import Testing

@testable import PitwallKit

// Tests of card A17: the `session:` stream and the commands of a chat in
// the connection, against a scripted host. CONTRACTS-3.md section 11.

private let chatID = "5b1c8d2e-7f3a-4c4d-9e5f-0a1b2c3d4e5f"
private let fast = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])

/// A host in memory. It answers the handshake, the pings and the `host`
/// stream. The test reads what the client sent, and sends what it wants.
private actor ScriptedHost {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    /// The subscribes of `session:` streams, of all connections.
    private(set) var subscribes: [PWSubscribe] = []
    private(set) var unsubscribes: [UInt32] = []
    private(set) var commands: [PWCommand] = []
    /// What the host answers to the next commands. `nil`: `done`.
    private var answer: PWCommandResult.OneOf_Result?

    func set(answer: PWCommandResult.OneOf_Result?) { self.answer = answer }

    func accept() -> Int {
        newest += 1
        links[newest] = Link()
        return newest
    }

    func next(_ link: Int) async -> Data? {
        if links[link]?.queue.isEmpty == false { return links[link]?.queue.removeFirst() ?? nil }
        guard links[link]?.open == true else { return nil }
        return await withCheckedContinuation { links[link]?.waiter = $0 }
    }

    private func push(_ link: Int, _ frame: Data?) {
        if let waiter = links[link]?.waiter {
            links[link]?.waiter = nil
            waiter.resume(returning: frame)
        } else {
            links[link]?.queue.append(frame)
        }
    }

    func cut(_ link: Int) {
        guard links[link]?.open == true else { return }
        links[link]?.open = false
        push(link, nil)
    }

    /// Cuts the newest connection.
    func cut() { cut(newest) }

    /// Sends a message on the newest connection.
    func send(_ message: PWHostMessage) {
        guard links[newest]?.open == true, let frame = try? FrameCodec.encode(message) else { return }
        push(newest, frame)
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = PWHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 1
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else {
                subscribes.append(subscribe)
                return
            }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
        case .unsubscribe(let unsubscribe):
            unsubscribes.append(unsubscribe.handle)
            return
        case .command(let command):
            commands.append(command)
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = answer ?? .done(PWDone())
        case .pairRequest, .keyProof, .pairCancel, .talkAudio, .speedEcho, nil:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct ScriptedDialer: TransportDialer {
    let host: ScriptedHost

    func dial() async throws -> any Transport {
        ScriptedTransport(host: host, link: await host.accept())
    }
}

private struct ScriptedTransport: Transport {
    let host: ScriptedHost
    let link: Int

    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

/// What a connection told about its chats, as short words in order.
@MainActor
private final class Told {
    var words: [String] = []
    private var reader: Task<Void, Never>?

    init(_ connection: Connection) {
        reader = Task { [weak self] in
            for await event in connection.chatEvents {
                switch event {
                case .reset(let id, let reset): self?.words.append("\(id == chatID ? "" : "other ")reset \(reset.seq)")
                case .event(_, let event): self?.words.append(event.seq == 0 ? "transient \(event.itemID)" : "event \(event.seq)")
                case .streamFailed(_, let code, _): self?.words.append("failed \(code)")
                case .catchingUp: break
                }
            }
        }
    }

    func stop() { reader?.cancel() }
}

private func until(_ what: String, _ done: @MainActor () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while !(await done()) {
        guard ContinuousClock.now < deadline else {
            Issue.record("not in 10 seconds: \(what)")
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

private func reset(_ handle: UInt32, epoch: UInt32, seq: UInt64, reason: PWResetReason = .first) -> PWHostMessage {
    var message = PWHostMessage()
    message.resumeReset.handle = handle
    message.resumeReset.epoch = epoch
    message.resumeReset.reason = reason
    message.resumeReset.session.seq = seq
    message.resumeReset.session.chat.chatID = chatID
    return message
}

private func current(_ handle: UInt32) -> PWHostMessage {
    var message = PWHostMessage()
    message.resumeCurrent.handle = handle
    return message
}

/// A stored event with this number, or a transient one for `seq` 0.
private func event(_ handle: UInt32, _ seq: UInt64, item: String = "") -> PWHostMessage {
    var message = PWHostMessage()
    message.sessionEvent.handle = handle
    message.sessionEvent.event.seq = seq
    message.sessionEvent.event.itemID = item
    message.sessionEvent.event.raw.nativeType = "test"
    return message
}

private func streamEnd(_ handle: UInt32, _ code: PWErrorCode) -> PWHostMessage {
    var message = PWHostMessage()
    message.streamError.handle = handle
    message.streamError.error.code = code
    message.streamError.error.message = "the stream ended"
    message.streamError.ended = true
    return message
}

@MainActor
private func connected() async -> (ScriptedHost, Connection, Told) {
    let host = ScriptedHost()
    let connection = Connection(dialer: ScriptedDialer(host: host), credentials: Credentials(deviceID: "d", token: "t", build: "b"), timing: fast)
    let told = Told(connection)
    await connection.start()
    return (host, connection, told)
}

// MARK: - The stream

@Test @MainActor func a17_theStreamOfAChatResumesFromTheLastEventAfterAReconnect() async throws {
    let (host, connection, told) = await connected()
    await connection.watchChat(chatID)
    // A second watch of the same chat is the same watch.
    await connection.watchChat(chatID)
    try await until("the first subscribe") { await host.subscribes.count == 1 }
    let first = await host.subscribes[0]
    #expect(first.stream == "session:\(chatID)")
    #expect(!first.hasPosition, "the client holds nothing yet")

    let epoch: UInt32 = 3 * 65_536 + 1
    // An event before the reset has nothing to change.
    await host.send(event(first.handle, 0, item: "early"))
    await host.send(reset(first.handle, epoch: epoch, seq: 10))
    for message in [event(first.handle, 11), event(first.handle, 12), event(first.handle, 0, item: "a"), event(first.handle, 13)] {
        await host.send(message)
    }
    // An event for a handle that the client does not hold is dropped.
    await host.send(event(first.handle + 7, 14))
    try await until("the events arrive") { told.words.count == 5 }
    #expect(told.words == ["reset 10", "event 11", "event 12", "transient a", "event 13"])

    // The connection breaks. The new subscribe holds the position (rule 1).
    await host.cut()
    try await until("the second subscribe") { await host.subscribes.count == 2 }
    let second = await host.subscribes[1]
    #expect(second.hasPosition)
    #expect((second.position.epoch, second.position.at) == (epoch, 13))
    // `resume_current`, then what is new. An event that the client holds is not passed twice.
    for message in [current(second.handle), event(second.handle, 13), event(second.handle, 14), event(second.handle, 0, item: "b")] {
        await host.send(message)
    }
    try await until("the events after the reconnect") { told.words.count == 7 }
    #expect(told.words.suffix(2) == ["event 14", "transient b"])

    // The host starts the stream again by itself (rule 6): the position follows.
    await host.send(reset(second.handle, epoch: epoch + 1, seq: 40, reason: .tooFarBehind))
    await host.send(event(second.handle, 41))
    try await until("the reset with no subscribe before") { told.words.count == 9 }
    #expect(told.words.suffix(2) == ["reset 40", "event 41"])
    await host.cut()
    try await until("the third subscribe") { await host.subscribes.count == 3 }
    let third = await host.subscribes[2]
    #expect((third.position.epoch, third.position.at) == (epoch + 1, 41))

    // The app stops watching: one unsubscribe, and no subscribe at the next connection.
    await connection.unwatchChat(chatID)
    try await until("the unsubscribe") { await host.unsubscribes == [third.handle] }
    await host.cut()
    // A command waits for the next connection, and leaves after its subscribes.
    try await connection.retryChat(chatID)
    #expect(await host.subscribes.count == 3)
    await connection.stop()
    told.stop()
}

@Test @MainActor func a17_aMissingEventSubscribesAgainFromThePosition() async throws {
    let (host, connection, told) = await connected()
    await connection.watchChat(chatID)
    try await until("the first subscribe") { await host.subscribes.count == 1 }
    let first = await host.subscribes[0]
    await host.send(reset(first.handle, epoch: 65_536, seq: 0))
    // 3 is missing.
    for seq: UInt64 in [1, 2, 4] { await host.send(event(first.handle, seq)) }
    try await until("the second subscribe") { await host.subscribes.count == 2 }
    let second = await host.subscribes[1]
    #expect(second.handle != first.handle, "a handle is used one time")
    #expect((second.position.epoch, second.position.at) == (65_536, 2))
    #expect(await host.unsubscribes == [first.handle])

    // What is still on its way on the old handle is dropped: nothing is
    // applied out of order, and nothing twice.
    for message in [event(first.handle, 5), event(first.handle, 0, item: "old"), event(first.handle, 3)] { await host.send(message) }
    for message in [current(second.handle), event(second.handle, 3), event(second.handle, 4), event(second.handle, 0, item: "new"), event(second.handle, 5)] {
        await host.send(message)
    }
    try await until("all events") { told.words.last == "event 5" }
    #expect(told.words == ["reset 0", "event 1", "event 2", "event 3", "event 4", "transient new", "event 5"])
    await connection.stop()
    told.stop()
}

@Test @MainActor func a17_aChatThatIsGoneIsNotWatchedAnyMore() async throws {
    let other = "6c2d9e3f-8a4b-4d5e-8f60-1b2c3d4e5f60"
    let (host, connection, told) = await connected()
    await connection.watchChat(chatID)
    await connection.watchChat(other)
    try await until("both subscribes") { await host.subscribes.count == 2 }
    let handles = await Dictionary(uniqueKeysWithValues: host.subscribes.map { ($0.stream, $0.handle) })
    let (gone, kept) = (try #require(handles["session:\(chatID)"]), try #require(handles["session:\(other)"]))
    await host.send(reset(kept, epoch: 65_536, seq: 7))
    // The chat does not exist. The other stream failed inside the host.
    await host.send(streamEnd(gone, .notFound))
    await host.send(streamEnd(kept, .internal))
    try await until("both errors") { told.words.count == 3 }
    #expect(told.words == ["other reset 7", "failed notFound", "failed internal"])
    // An event on a stream that ended is dropped.
    await host.send(event(kept, 8))

    // The next connection subscribes only the chat that still exists, from its position.
    await host.cut()
    try await until("the subscribe of the next connection") { await host.subscribes.count == 3 }
    let again = await host.subscribes[2]
    #expect(again.stream == "session:\(other)")
    #expect((again.position.epoch, again.position.at) == (65_536, 7))
    #expect(told.words.count == 3)
    await connection.stop()
    told.stop()
}

// MARK: - The commands

@Test @MainActor func a17_eachCommandOfAChatCarriesItsFields() async throws {
    let (host, connection, told) = await connected()
    var text = PWPromptBlock()
    text.text = "Say ready"

    var chat = PWChat()
    chat.chatID = chatID
    chat.title = "A title"
    await host.set(answer: .chat(chat))
    #expect(try await connection.createChat(workspaceID: "w1", account: "b", model: "opus", effort: "high") == chat)
    #expect(try await connection.updateChat(chatID, title: "A title") == chat)
    #expect(try await connection.updateChat(chatID, model: "", effort: "low") == chat)

    var status = PWPromptStatus()
    status.state = .accepted
    await host.set(answer: .prompt(status))
    #expect(try await connection.sendPrompt([text], to: chatID) == status)
    #expect(try await connection.sendPrompt([text], to: chatID, promptID: "mine") == status)

    await host.set(answer: nil)
    try await connection.cancelPrompt("p1", in: chatID)
    try await connection.interruptChat(chatID)
    try await connection.interruptChat(chatID, cancelQueued: true)
    try await connection.answerApproval("r1", in: chatID, decision: .allowOnce)
    try await connection.answerApproval("r2", in: chatID, decision: .deny, message: "not this file")
    try await connection.stopChat(chatID)
    try await connection.retryChat(chatID)

    var events = PWEventList()
    events.firstSeq = 4
    events.events = [event(0, 4).sessionEvent.event, event(0, 5).sessionEvent.event]
    await host.set(answer: .events(events))
    #expect(try await connection.readEvents(chatID, beforeSeq: 6) == events)

    var checkpoint = PWCheckpoint()
    checkpoint.workspaceID = "w1"
    checkpoint.n = 3
    var list = PWCheckpointList()
    list.checkpoints = [checkpoint]
    await host.set(answer: .checkpoints(list))
    #expect(try await connection.listCheckpoints(workspaceID: "w1") == [checkpoint])
    await host.set(answer: .checkpoint(checkpoint))
    #expect(try await connection.restoreCheckpoint(workspaceID: "w1", n: 2, chatID: chatID) == checkpoint)

    let sent = await host.commands
    try #require(sent.count == 15)
    #expect(sent[0].createChat == { var c = PWCreateChat(); c.workspaceID = "w1"; c.account = "b"; c.model = "opus"; c.effort = "high"; return c }())
    // Only a field that is set is on the wire: an empty model is a value.
    let (title, model) = (sent[1].updateChat, sent[2].updateChat)
    #expect((title.chatID, title.title, title.hasTitle, title.hasModel, title.hasEffort) == (chatID, "A title", true, false, false))
    #expect((model.hasTitle, model.hasModel, model.model, model.effort) == (false, true, "", "low"))
    let (made, given) = (sent[3].sendPrompt, sent[4].sendPrompt)
    #expect(PitwallID.isValid(made.promptID), "a UUID v4 in lower case, made by the client")
    #expect((made.chatID, made.blocks) == (chatID, [text]))
    #expect(given.promptID == "mine")
    #expect(sent[5].cancelPrompt == { var c = PWCancelPrompt(); c.chatID = chatID; c.promptID = "p1"; return c }())
    #expect(sent[6].interruptChat.cancelQueued == false)
    #expect(sent[7].interruptChat == { var c = PWInterruptChat(); c.chatID = chatID; c.cancelQueued = true; return c }())
    #expect(sent[8].answerApproval == { var c = PWAnswerApproval(); c.chatID = chatID; c.requestID = "r1"; c.decision = .allowOnce; return c }())
    #expect(sent[9].answerApproval == { var c = PWAnswerApproval(); c.chatID = chatID; c.requestID = "r2"; c.decision = .deny; c.message = "not this file"; return c }())
    #expect(sent[10].stopChat.chatID == chatID)
    #expect(sent[11].retryChat.chatID == chatID)
    #expect(sent[12].readEvents == { var c = PWReadEvents(); c.chatID = chatID; c.beforeSeq = 6; return c }())
    #expect(sent[13].listCheckpoints.workspaceID == "w1")
    #expect(sent[14].restoreCheckpoint == { var c = PWRestoreCheckpoint(); c.workspaceID = "w1"; c.n = 2; c.chatID = chatID; return c }())
    await connection.stop()
    told.stop()
}

@Test @MainActor func a17_anErrorOfTheHostIsThrownWithItsCode() async throws {
    let (host, connection, told) = await connected()
    var refused = PWError()
    refused.code = .failedPrecondition
    refused.message = "the prompt was delivered"
    await host.set(answer: .error(refused))
    await #expect(throws: CommandError(code: .failedPrecondition, message: "the prompt was delivered")) {
        try await connection.cancelPrompt("p1", in: chatID)
    }
    await #expect(throws: CommandError(code: .failedPrecondition, message: "the prompt was delivered")) {
        _ = try await connection.readEvents(chatID, beforeSeq: 2)
    }
    // An answer of another kind than the command has is an error too, not a wrong value.
    await host.set(answer: .done(PWDone()))
    await #expect(throws: CommandError.self) { _ = try await connection.createChat(workspaceID: "w1") }
    await host.set(answer: .chat(PWChat()))
    await #expect(throws: CommandError.self) { try await connection.stopChat(chatID) }
    await connection.stop()
    told.stop()
}

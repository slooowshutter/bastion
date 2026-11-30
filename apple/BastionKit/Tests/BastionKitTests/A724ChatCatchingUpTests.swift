import Foundation
import Testing

@testable import BastionKit

// Tests of card A724: `ChatEvent.catchingUp`, the "catching up" mark of the
// stream of a chat (CONTRACTS.md 4.4, CONTRACTS-3.md 11.2, CONTRACTS-7.md
// section 10), against a scripted host as the tests of A17.

private let chatID = "5b1c8d2e-7f3a-4c4d-9e5f-0a1b2c3d4e5f"
private let otherID = "6c2d9e3f-8a4b-4d5e-8f60-1b2c3d4e5f60"
private let epoch: UInt32 = 65_536
private let fast = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])

/// A host in memory. It answers the handshake, the pings and the `host`
/// stream. The test reads the subscribes of chats, and sends what it wants.
private actor ScriptedHost {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    /// The subscribes of `session:` streams, of all connections.
    private(set) var subscribes: [BNSubscribe] = []
    private(set) var unsubscribes: [UInt32] = []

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

    /// Sends messages on the newest connection, in order.
    func send(_ messages: BNHostMessage...) {
        for message in messages {
            guard links[newest]?.open == true, let frame = try? FrameCodec.encode(message) else { return }
            push(newest, frame)
        }
    }

    /// The handle of the newest subscribe of a chat.
    func handle(of chat: String) -> UInt32? {
        subscribes.last { $0.stream == "session:\(chat)" }?.handle
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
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
        case .command, .pairRequest, .keyProof, .pairCancel, .talkAudio, .speedEcho, nil:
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

/// Every chat event of a connection, as short words in order. A word of
/// the other chat starts with "other ".
@MainActor
private final class Told {
    var words: [String] = []
    private var reader: Task<Void, Never>?

    init(_ connection: Connection) {
        reader = Task { [weak self] in
            for await event in connection.chatEvents { self?.took(event) }
        }
    }

    private func took(_ event: ChatEvent) {
        let (id, word): (String, String)
        switch event {
        case .reset(let chat, let reset): (id, word) = (chat, "reset \(reset.seq)")
        case .event(let chat, let event): (id, word) = (chat, event.seq == 0 ? "transient \(event.itemID)" : "event \(event.seq)")
        case .streamFailed(let chat, let code, _): (id, word) = (chat, "failed \(code)")
        case .catchingUp(let chat, let behind): (id, word) = (chat, behind ? "behind" : "current")
        }
        words.append(id == chatID ? word : "other \(word)")
    }

    /// The words of one chat, without the prefix.
    func of(_ chat: String) -> [String] {
        chat == chatID ? words.filter { !$0.hasPrefix("other ") } : words.filter { $0.hasPrefix("other ") }.map { String($0.dropFirst(6)) }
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

/// A reset whose replay ends at `last` (`Chat.last_seq`). With no `last`,
/// no replay follows: `last_seq` is `seq`.
private func reset(
    _ handle: UInt32, epoch: UInt32 = epoch, seq: UInt64, last: UInt64? = nil, chat: String = chatID, reason: BNResetReason = .first
) -> BNHostMessage {
    var message = BNHostMessage()
    message.resumeReset.handle = handle
    message.resumeReset.epoch = epoch
    message.resumeReset.reason = reason
    message.resumeReset.session.seq = seq
    message.resumeReset.session.chat.chatID = chat
    message.resumeReset.session.chat.lastSeq = last ?? seq
    return message
}

private func current(_ handle: UInt32) -> BNHostMessage {
    var message = BNHostMessage()
    message.resumeCurrent.handle = handle
    return message
}

private func delta(_ handle: UInt32, from: UInt64, to: UInt64) -> BNHostMessage {
    var message = BNHostMessage()
    message.resumeDelta.handle = handle
    message.resumeDelta.epoch = epoch
    message.resumeDelta.from = from
    message.resumeDelta.to = to
    return message
}

/// A stored event with this number, or a transient one for `seq` 0.
private func event(_ handle: UInt32, _ seq: UInt64, item: String = "") -> BNHostMessage {
    var message = BNHostMessage()
    message.sessionEvent.handle = handle
    message.sessionEvent.event.seq = seq
    message.sessionEvent.event.itemID = item
    message.sessionEvent.event.raw.nativeType = "test"
    return message
}

private func streamEnd(_ handle: UInt32, _ code: BNErrorCode) -> BNHostMessage {
    var message = BNHostMessage()
    message.streamError.handle = handle
    message.streamError.error.code = code
    message.streamError.error.message = "the stream ended"
    message.streamError.ended = true
    return message
}

@MainActor
private func connection(started: Bool = true) async -> (ScriptedHost, Connection, Told) {
    let host = ScriptedHost()
    let connection = Connection(dialer: ScriptedDialer(host: host), credentials: Credentials(deviceID: "d", token: "t", build: "b"), timing: fast)
    let told = Told(connection)
    if started { await connection.start() }
    return (host, connection, told)
}

/// Waits for the subscribe number `count` of all connections, and gives its handle.
@MainActor
private func subscribe(_ count: Int, on host: ScriptedHost) async throws -> UInt32 {
    try await until("subscribe \(count)") { await host.subscribes.count >= count }
    let all = await host.subscribes
    #expect(all.count == count, "no subscribe more than asked")
    return all[count - 1].handle
}

/// A watched chat whose stream is current: its reset with `seq` 5 and no
/// replay, and event 6.
@MainActor
private func currentChat(_ host: ScriptedHost, _ connection: Connection, _ told: Told) async throws -> UInt32 {
    await connection.watchChat(chatID)
    let handle = try await subscribe(1, on: host)
    await host.send(reset(handle, seq: 5), event(handle, 6))
    try await until("the reset and event 6") { told.words.count == 4 }
    #expect(told.words == ["behind", "reset 5", "current", "event 6"])
    return handle
}


@Test @MainActor func a724_aFirstWatchIsBehindThenTheResetThenCurrent() async throws {
    let (host, connection, told) = await connection()
    _ = try await currentChat(host, connection, told)
    // A second watch of the same chat tells nothing.
    await connection.watchChat(chatID)
    await connection.stop()
    try await until("the end of the connection") { told.words.count == 5 }
    #expect(told.words.last == "behind")
    told.stop()
}

@Test @MainActor func a724_aWatchBeforeTheConnectionIsBehindAtOnceAndOneTimeOnly() async throws {
    let (host, connection, told) = await connection(started: false)
    await connection.watchChat(chatID)
    try await until("behind at once") { told.words == ["behind"] }
    await connection.start()
    let handle = try await subscribe(1, on: host)
    await host.send(reset(handle, seq: 0), event(handle, 1))
    try await until("the reset") { told.words.count == 4 }
    #expect(told.words == ["behind", "reset 0", "current", "event 1"])
    await connection.stop()
    told.stop()
}

@Test @MainActor func a724_aResetIsBehindUntilTheEndOfItsReplay() async throws {
    let (host, connection, told) = await connection()
    await connection.watchChat(chatID)
    let handle = try await subscribe(1, on: host)
    // The replay ends at 6. A `resume_delta` for a chat is ignored: no host sends one.
    await host.send(
        reset(handle, seq: 2, last: 6), event(handle, 3), event(handle, 4), event(handle, 0, item: "a"), delta(handle, from: 2, to: 4),
        event(handle, 5), event(handle, 6), event(handle, 0, item: "b"), event(handle, 7))
    try await until("event 7") { told.words.last == "event 7" }
    #expect(
        told.words == [
            "behind", "reset 2", "event 3", "event 4", "transient a", "event 5", "event 6", "current", "transient b", "event 7",
        ])
    await connection.stop()
    told.stop()
}

@Test @MainActor func a724_aResetWithNoReplayIsCurrentAtOnce() async throws {
    let (host, connection, told) = await connection()
    await connection.watchChat(chatID)
    let handle = try await subscribe(1, on: host)
    // `seq` past `last_seq`: nothing is replayed.
    await host.send(reset(handle, seq: 5, last: 3), event(handle, 6))
    try await until("event 6") { told.words.last == "event 6" }
    #expect(told.words == ["behind", "reset 5", "current", "event 6"])
    await connection.stop()
    told.stop()
}

@Test @MainActor func a724_aNewConnectionAnsweredWithCurrentIsBehindThenCurrentWithNoReset() async throws {
    let (host, connection, told) = await connection()
    _ = try await currentChat(host, connection, told)
    await host.cut()
    let second = try await subscribe(2, on: host)
    try await until("behind at the end of the connection") { told.words.count == 5 }
    #expect(told.words.last == "behind")
    await host.send(current(second), event(second, 7))
    try await until("event 7") { told.words.last == "event 7" }
    #expect(told.words == ["behind", "reset 5", "current", "event 6", "behind", "current", "event 7"])
    await connection.stop()
    told.stop()
}

@Test @MainActor func a724_aNewSubscribeInAReplayDropsTheEndOfThatReplay() async throws {
    let (host, connection, told) = await connection()
    await connection.watchChat(chatID)
    let first = try await subscribe(1, on: host)
    // The replay ends at 10; 3 is missing, so the stream is subscribed again.
    await host.send(reset(first, seq: 0, last: 10), event(first, 1), event(first, 2), event(first, 4))
    let second = try await subscribe(2, on: host)
    // Events that come on the new handle before its answer pass the end of
    // the old replay: only the answer of the new subscribe makes it current.
    await host.send(event(second, 3))
    for seq: UInt64 in 4...10 { await host.send(event(second, seq)) }
    await host.send(event(second, 0, item: "x"), current(second), event(second, 11))
    try await until("event 11") { told.words.last == "event 11" }
    #expect(told.words.prefix(4) == ["behind", "reset 0", "event 1", "event 2"])
    #expect(told.words.suffix(4) == ["event 10", "transient x", "current", "event 11"])
    #expect(told.words.filter { $0 == "behind" }.count == 1)
    await connection.stop()
    told.stop()
}

@Test @MainActor func a724_aGapIsBehindUntilTheNewAnswer() async throws {
    let (host, connection, told) = await connection()
    let first = try await currentChat(host, connection, told)
    // 7 is missing.
    await host.send(event(first, 8))
    let second = try await subscribe(2, on: host)
    try await until("behind after the gap") { told.words.count == 5 }
    #expect(told.words.last == "behind")
    // A late answer for the old subscribe changes nothing: event 7 comes
    // before the answer of the new one.
    await host.send(current(first), reset(first, seq: 6), event(second, 7), current(second), event(second, 8))
    try await until("event 8") { told.words.last == "event 8" }
    #expect(told.words.suffix(4) == ["behind", "event 7", "current", "event 8"])
    await connection.stop()
    told.stop()
}

@Test @MainActor func a724_aFailedStreamIsBehindAndNotFoundEndsTheChat() async throws {
    let (host, connection, told) = await connection()
    await connection.watchChat(chatID)
    await connection.watchChat(otherID)
    _ = try await subscribe(2, on: host)
    let (mine, other) = (try #require(await host.handle(of: chatID)), try #require(await host.handle(of: otherID)))
    await host.send(reset(mine, seq: 5), reset(other, seq: 3, chat: otherID))
    try await until("both current") { told.of(chatID).last == "current" && told.of(otherID).last == "current" }

    await host.send(streamEnd(mine, .internal), streamEnd(other, .notFound))
    try await until("both failures") { told.of(otherID).last == "failed notFound" }
    #expect(told.of(chatID) == ["behind", "reset 5", "current", "behind", "failed internal"])
    #expect(told.of(otherID) == ["behind", "reset 3", "current", "failed notFound"])

    // Late frames of the chat that is gone give nothing, nor does the end of the connection.
    await host.send(event(other, 4), current(other), reset(other, seq: 9, chat: otherID))
    await host.cut()
    let again = try await subscribe(3, on: host)
    #expect(await host.subscribes[2].stream == "session:\(chatID)")
    await host.send(current(again))
    try await until("current again") { told.of(chatID).last == "current" }
    #expect(told.of(chatID) == ["behind", "reset 5", "current", "behind", "failed internal", "current"])
    #expect(told.of(otherID) == ["behind", "reset 3", "current", "failed notFound"])
    await connection.stop()
    told.stop()
}

@Test @MainActor func a724_aResetWithNoSubscribeToACurrentChatIsTheResetAlone() async throws {
    let (host, connection, told) = await connection()
    let handle = try await currentChat(host, connection, told)
    await host.send(reset(handle, epoch: epoch + 1, seq: 40, reason: .tooFarBehind), event(handle, 41))
    try await until("event 41") { told.words.last == "event 41" }
    #expect(told.words == ["behind", "reset 5", "current", "event 6", "reset 40", "event 41"])
    await connection.stop()
    told.stop()
}

@Test @MainActor func a724_aResetWithNoSubscribeAndAReplayIsBehindUntilItsEnd() async throws {
    let (host, connection, told) = await connection()
    let handle = try await currentChat(host, connection, told)
    await host.send(
        reset(handle, epoch: epoch + 1, seq: 40, last: 42, reason: .tooFarBehind), event(handle, 41), event(handle, 42), event(handle, 43))
    try await until("event 43") { told.words.last == "event 43" }
    #expect(told.words.suffix(6) == ["behind", "reset 40", "event 41", "event 42", "current", "event 43"])
    await connection.stop()
    told.stop()
}

@Test @MainActor func a724_afterUnwatchTheOldHandleGivesNothing() async throws {
    let (host, connection, told) = await connection()
    let old = try await currentChat(host, connection, told)
    await connection.unwatchChat(chatID)
    try await until("the unsubscribe") { await host.unsubscribes == [old] }
    await host.send(
        event(old, 7), current(old), delta(old, from: 6, to: 9), reset(old, seq: 20), streamEnd(old, .internal), streamEnd(old, .notFound))
    // The frames of another chat come after them on the same connection: once
    // its reset is here, every frame for the old handle was handled.
    await connection.watchChat(otherID)
    let other = try await subscribe(2, on: host)
    await host.send(reset(other, seq: 0, chat: otherID))
    try await until("the other chat is current") { told.words.last == "other current" }
    // The end of the connection tells nothing of the chat that is not watched.
    await host.cut()
    _ = try await subscribe(3, on: host)
    try await until("the other chat is behind") { told.words.last == "other behind" }
    #expect(told.of(chatID) == ["behind", "reset 5", "current", "event 6"])
    await connection.stop()
    told.stop()
}

@Test @MainActor func a724_unwatchThenWatchOfTheSameChatIsANewWatch() async throws {
    let (host, connection, told) = await connection()
    let old = try await currentChat(host, connection, told)
    await connection.unwatchChat(chatID)
    try await until("the unsubscribe") { await host.unsubscribes == [old] }
    await connection.watchChat(chatID)
    let second = try await subscribe(2, on: host)
    #expect(await !host.subscribes[1].hasPosition, "a new watch holds nothing")
    // A late frame for the old handle gives nothing.
    await host.send(event(old, 7), reset(second, seq: 6), event(second, 7))
    try await until("event 7") { told.words.last == "event 7" }
    #expect(told.words == ["behind", "reset 5", "current", "event 6", "behind", "reset 6", "current", "event 7"])
    await connection.stop()
    told.stop()
}

@Test @MainActor func a724_stopThenStartIsBehindOneTimeThenCurrent() async throws {
    let (host, connection, told) = await connection()
    _ = try await currentChat(host, connection, told)
    await connection.stop()
    try await until("behind at the stop") { told.words.count == 5 }
    #expect(told.words.last == "behind")
    await connection.start()
    let second = try await subscribe(2, on: host)
    let position = await host.subscribes[1].position
    #expect((position.epoch, position.at) == (epoch, 6))
    await host.send(current(second), event(second, 7))
    try await until("event 7") { told.words.last == "event 7" }
    #expect(told.words == ["behind", "reset 5", "current", "event 6", "behind", "current", "event 7"])
    await connection.stop()
    told.stop()
}

@Test @MainActor func a724_twoChatsOnOneConnectionHaveEachTheirOwnState() async throws {
    let (host, connection, told) = await connection()
    await connection.watchChat(chatID)
    await connection.watchChat(otherID)
    _ = try await subscribe(2, on: host)
    let mine = try #require(await host.handle(of: chatID))
    // Only one chat gets its answer: the other stays behind.
    await host.send(reset(mine, seq: 5))
    try await until("mine is current") { told.of(chatID).last == "current" }
    #expect(told.of(otherID) == ["behind"])

    // The connection ends: only the chat that was current is told.
    await host.cut()
    _ = try await subscribe(4, on: host)
    let (mine2, other2) = (try #require(await host.handle(of: chatID)), try #require(await host.handle(of: otherID)))
    await host.send(
        reset(other2, seq: 2, chat: otherID), reset(mine2, seq: 5, last: 7), event(mine2, 6), event(other2, 3), event(mine2, 7))
    try await until("both answers") { told.of(chatID).count == 8 && told.of(otherID).count == 4 }
    #expect(told.of(chatID) == ["behind", "reset 5", "current", "behind", "reset 5", "event 6", "event 7", "current"])
    #expect(told.of(otherID) == ["behind", "reset 2", "current", "event 3"])
    await connection.stop()
    told.stop()
}

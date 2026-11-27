import Foundation
import Testing

@testable import PitwallKit

// Card A1101 (CONTRACTS-11.md 3.1 and 3.5): the `talk:` stream of a
// `Connection`, against a scripted host in memory. The host records what the
// phone sends; the test sends what the engine would.

private let talkID = "0b7c9e4a-2f6d-4c1a-9e3b-5d8f7a6c4b21"
private let fast = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])

/// A host in memory, protocol 2. Each dial is a new link; `cut` drops the newest.
private actor TalkHost {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private(set) var newest = 0
    /// The `talk:` subscribes, with the link that carried each.
    private(set) var talkSubscribes: [(link: Int, subscribe: PWSubscribe)] = []
    private(set) var unsubscribes: [UInt32] = []
    private(set) var audio: [PWTalkAudio] = []
    private(set) var hellos: [PWHello] = []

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

    func cutNewest() { cut(newest) }

    /// Sends a message on the newest link.
    func send(_ message: PWHostMessage) {
        guard links[newest]?.open == true, let frame = try? FrameCodec.encode(message) else { return }
        push(newest, frame)
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = PWHostMessage()
        switch message.body {
        case .hello(let hello):
            hellos.append(hello)
            reply.welcome.protocol = 2
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            if subscribe.stream.hasPrefix("talk:") {
                talkSubscribes.append((link, subscribe))
                return
            }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
        case .unsubscribe(let unsubscribe):
            unsubscribes.append(unsubscribe.handle)
            return
        case .talkAudio(let piece):
            audio.append(piece)
            return
        case .command(let command):
            reply.commandResult.commandID = command.commandID
            reply.commandResult.done = PWDone()
        case .pairRequest, .keyProof, .pairCancel, .speedEcho, nil:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct TalkDialer: TransportDialer {
    let host: TalkHost
    func dial() async throws -> any Transport { TalkTransport(host: host, link: await host.accept()) }
}

private struct TalkTransport: Transport {
    let host: TalkHost
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

/// What the stream of one talk told, as short words in order, and whether it ended.
private actor Heard {
    private(set) var words: [String] = []
    private(set) var finished = false

    func read(_ events: AsyncStream<TalkStreamEvent>) async {
        for await event in events {
            switch event {
            case .reset(let reset): words.append("reset \(reset.part) \(reset.conversationID)")
            case .event(.audio(let pcm)): words.append("audio \(pcm.count)")
            case .event(.line(let line)): words.append("line \(line.seq) \(line.who): \(line.text)")
            case .event(.interruption): words.append("interruption")
            case .event(.ideaSaved(let idea)): words.append("idea \(idea.title)")
            case .event(.ended(let ended)): words.append("ended \(ended.reason)")
            case .failed(let code, let message): words.append("failed \(code) \(message)")
            case .lost: words.append("lost")
            }
        }
        finished = true
    }
}

private func until(_ what: String, _ done: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while !(await done()) {
        guard ContinuousClock.now < deadline else { throw TalkTestFailure(what) }
        try await Task.sleep(for: .milliseconds(5))
    }
}

private struct TalkTestFailure: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}

private func ready(_ host: TalkHost) async throws -> Connection {
    let connection = Connection(dialer: TalkDialer(host: host), credentials: Credentials(deviceID: "d", token: "t", build: "b"), timing: fast)
    await connection.start()
    try await until("the connection is ready") { await connection.connectionVersion == 2 }
    return connection
}

/// One talk: subscribed, and its reader running.
private func talking(_ connection: Connection, _ host: TalkHost, link: Int = 1) async throws -> (TalkLink, Heard, UInt32) {
    let talk = await connection.talk(talkID)
    let heard = Heard()
    Task { await heard.read(talk.events) }
    try await until("the talk is subscribed") { await host.talkSubscribes.contains { $0.link == link } }
    let handle = try #require(await host.talkSubscribes.last?.subscribe.handle)
    return (talk, heard, handle)
}

private func event(_ handle: UInt32, _ body: PWTalkEvent.OneOf_Event) -> PWHostMessage {
    var message = PWHostMessage()
    message.talkEvent.handle = handle
    message.talkEvent.event = body
    return message
}

@Test func a1101_theTalkStreamName() {
    #expect(StreamName("talk:\(talkID)") == .talk(talkID))
    #expect(StreamName.talk(talkID).name == "talk:\(talkID)")
    for bad in ["talk", "talk:", "talk:abc", "Talk:\(talkID)", "talk:\(talkID.uppercased())", "talks:\(talkID)"] {
        #expect(StreamName(bad) == nil, "\(bad) must not parse")
    }
}

@Test func a1101_aTalkFromItsResetToItsEnd() async throws {
    let host = TalkHost()
    let connection = try await ready(host)
    let (talk, heard, handle) = try await talking(connection, host)

    // A talk has no position, and never rides in hello.resume.
    let subscribe = try #require(await host.talkSubscribes.first?.subscribe)
    #expect(subscribe.stream == "talk:\(talkID)")
    #expect(!subscribe.hasPosition)
    #expect(await host.hellos.allSatisfy { $0.resume.isEmpty })

    var reset = PWHostMessage()
    reset.resumeReset.handle = handle
    reset.resumeReset.talk.talkID = talkID
    reset.resumeReset.talk.conversationID = "conv_1"
    reset.resumeReset.talk.part = 1
    await host.send(reset)
    var line = PWTalkLine()
    line.seq = 1
    line.who = "owner"
    line.text = "Leagues of eight."
    line.part = 1
    var corrected = line
    corrected.seq = 2
    corrected.who = "agent"
    corrected.text = "Who is it for?"
    var idea = PWIdea()
    idea.title = "Weekly leagues"
    await host.send(event(handle, .audio(Data(repeating: 1, count: 3200))))
    await host.send(event(handle, .line(line)))
    await host.send(event(handle, .line(corrected)))
    await host.send(event(handle, .interruption(PWTalkInterruption())))
    await host.send(event(handle, .ideaSaved(idea)))
    // Another handle is not this talk.
    await host.send(event(handle + 40, .audio(Data([9, 9]))))

    // The mic, from a thread that is not the actor's: it never waits.
    let pcm = Data(repeating: 7, count: 3200)
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
        DispatchQueue.global().async {
            talk.send(pcm)
            done.resume()
        }
    }
    try await until("the mic reaches the host") { await host.audio.count == 1 }
    let sent = try #require(await host.audio.first)
    #expect(sent.handle == handle && sent.pcm == pcm)

    var ended = PWTalkEnded()
    ended.reason = .agent
    await host.send(event(handle, .ended(ended)))
    try await until("the stream ends") { await heard.finished }
    #expect(
        await heard.words == [
            "reset 1 conv_1", "audio 3200", "line 1 owner: Leagues of eight.", "line 2 agent: Who is it for?", "interruption",
            "idea Weekly leagues", "ended agent",
        ])
    // Nothing goes out for a talk that ended.
    talk.send(pcm)
    await connection.probe()
    try await Task.sleep(for: .milliseconds(50))
    #expect(await host.audio.count == 1)
    await connection.stop()
}

@Test func a1101_stopUnsubscribesTheTalk() async throws {
    let host = TalkHost()
    let connection = try await ready(host)
    let (talk, heard, handle) = try await talking(connection, host)
    talk.stop()
    try await until("the unsubscribe") { await host.unsubscribes.contains(handle) }
    try await until("the stream ends") { await heard.finished }
    #expect(await heard.words.isEmpty)
    // A late event of the host and a late piece of the mic go nowhere.
    var ended = PWTalkEnded()
    ended.reason = .stopped
    await host.send(event(handle, .ended(ended)))
    talk.send(Data([1, 2]))
    try await Task.sleep(for: .milliseconds(50))
    #expect(await host.audio.isEmpty)
    // A second Stop sends nothing more.
    talk.stop()
    try await Task.sleep(for: .milliseconds(20))
    #expect(await host.unsubscribes.filter { $0 == handle }.count == 1)
    await connection.stop()
}

@Test func a1101_aStreamErrorBeforeTheResetEndsTheTalkWithItsMessage() async throws {
    let host = TalkHost()
    let connection = try await ready(host)
    let (_, heard, handle) = try await talking(connection, host)
    var notice = PWHostMessage()
    notice.streamError.handle = handle
    notice.streamError.error.code = .invalidArgument
    notice.streamError.ended = false
    await host.send(notice)
    var error = PWHostMessage()
    error.streamError.handle = handle
    error.streamError.error.code = .notFound
    error.streamError.error.message = "Voice is off on this host. Run: pitwall voice key"
    error.streamError.ended = true
    await host.send(error)
    try await until("the stream ends") { await heard.finished }
    #expect(await heard.words == ["failed notFound Voice is off on this host. Run: pitwall voice key"])
    await connection.stop()
}

@Test func a1101_theEndOfTheConnectionLosesTheTalkAndNothingResumesIt() async throws {
    let host = TalkHost()
    let connection = try await ready(host)
    let (_, heard, _) = try await talking(connection, host)
    await host.cutNewest()
    try await until("the stream ends") { await heard.finished }
    #expect(await heard.words == ["lost"])
    // The connection comes back by itself; the talk does not.
    try await until("a new link") { await host.newest == 2 }
    try await until("ready again") { await connection.connectionVersion == 2 }
    try await Task.sleep(for: .milliseconds(50))
    #expect(await host.talkSubscribes.count == 1)
    let hellos = await host.hellos
    #expect(hellos.count == 2 && hellos.allSatisfy { $0.resume.isEmpty })

    // A talk on the new link works as the first did.
    let (_, again, _) = try await talking(connection, host, link: 2)
    await connection.stop()
    try await until("stop loses it") { await again.finished }
    #expect(await again.words == ["lost"])
}

@Test func a1101_aTalkOnAConnectionThatIsNotReadyIsLostAtOnce() async throws {
    let host = TalkHost()
    let connection = Connection(dialer: TalkDialer(host: host), credentials: Credentials(deviceID: "d", token: "t", build: "b"), timing: fast)
    let talk = await connection.talk(talkID)
    var words: [TalkStreamEvent] = []
    for await event in talk.events { words.append(event) }
    #expect(words.count == 1)
    if case .lost? = words.first {} else { Issue.record("not lost: \(words)") }
    talk.send(Data([1, 2]))
    talk.stop()
    #expect(await host.newest == 0, "nothing was dialed")
}

import Foundation
import Testing

@testable import BastionKit

// Part 28 (CONTRACTS-28.md 2 and 4.2): the words of a dictation in a text,
// the `dictate:` stream of a `Connection`, and one whole `Dictation` against
// a scripted host in memory with a fake mic.

private let fast = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])

// MARK: - The words in the text

@Test func a2801_partialWordsAreATailAndOwnerWordsStay() {
    var draft = DictationDraft(base: "Fix the build.")
    var text = draft.heard("and then", final: false, seq: 1, in: "Fix the build.")
    #expect(text == "Fix the build. and then")
    text = draft.heard("and then the tests", final: false, seq: 1, in: text)
    #expect(text == "Fix the build. and then the tests")
    text = draft.heard("And then the tests.", final: true, seq: 1, in: text)
    #expect(text == "Fix the build. And then the tests.")
    text = draft.heard("ship", final: false, seq: 2, in: text)
    #expect(text == "Fix the build. And then the tests. ship")
    text = draft.heard("Ship it.", final: true, seq: 2, in: text)
    #expect(text == "Fix the build. And then the tests. Ship it.")
    // Nothing heard adds nothing.
    #expect(draft.heard("  ", final: true, seq: 3, in: text) == text)
}

@Test func a2801_noSpaceIsAddedAfterASpaceOrInAnEmptyText() {
    var empty = DictationDraft(base: "")
    #expect(empty.heard("Hello.", final: true, seq: 1, in: "") == "Hello.")
    var line = DictationDraft(base: "First line\n")
    #expect(line.heard("second", final: true, seq: 1, in: "First line\n") == "First line\nsecond")
}

@Test func a2801_aTailThatTheOwnerChangedStays() {
    var draft = DictationDraft(base: "")
    var text = draft.heard("make it", final: false, seq: 1, in: "")
    text += " red"
    text = draft.heard("make it blue", final: false, seq: 1, in: text)
    #expect(text == "make it red make it blue")
}

@Test func a2801_aPartialOfAnotherPhraseKeepsTheTailBeforeIt() {
    var draft = DictationDraft(base: "")
    var text = draft.heard("one", final: false, seq: 1, in: "")
    text = draft.heard("two", final: false, seq: 2, in: text)
    #expect(text == "one two")
}

@Test func a2801_cancelGivesBackTheTextAtTheTap() {
    var draft = DictationDraft(base: "Keep this")
    var text = draft.heard("Words.", final: true, seq: 1, in: "Keep this")
    text = draft.heard("more", final: false, seq: 2, in: text)
    #expect(draft.cancelled(in: text) == "Keep this")
    // The owner typed: only the tail goes.
    #expect(draft.cancelled(in: "Keep this Words.! more") == "Keep this Words.!")
    #expect(draft.cancelled(in: "Something else") == "Something else")
}

@Test func a2801_theLevelOfAPiece() {
    #expect(Dictation.level(of: Data()) == 0)
    #expect(Dictation.level(of: Data(count: 3200)) == 0)
    var loud = Data()
    for index in 0..<1600 {
        let sample = Int16(index.isMultiple(of: 2) ? 32_000 : -32_000)
        withUnsafeBytes(of: sample.littleEndian) { loud.append(contentsOf: $0) }
    }
    #expect(Dictation.level(of: loud) > 0.95)
}

@Test func a2801_theDictateStreamName() {
    let id = BastionID.make()
    #expect(StreamName("dictate:\(id)") == .dictate(id))
    #expect(StreamName.dictate(id).name == "dictate:\(id)")
    #expect(StreamName("dictate:abc") == nil)
}

// MARK: - A host in memory

private actor DictateHost {
    private var queue: [Data?] = []
    private var waiter: CheckedContinuation<Data?, Never>?
    private var open = true
    private(set) var subscribes: [BNSubscribe] = []
    private(set) var unsubscribes: [UInt32] = []
    private(set) var audio: [BNTalkAudio] = []

    func next() async -> Data? {
        if !queue.isEmpty { return queue.removeFirst() }
        guard open else { return nil }
        return await withCheckedContinuation { waiter = $0 }
    }

    private func push(_ frame: Data?) {
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: frame)
        } else {
            queue.append(frame)
        }
    }

    func cut() {
        guard open else { return }
        open = false
        push(nil)
    }

    func send(_ message: BNHostMessage) {
        guard open, let frame = try? FrameCodec.encode(message) else { return }
        push(frame)
    }

    func received(_ frame: Data) throws {
        guard open else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            if subscribe.stream.hasPrefix("dictate:") {
                subscribes.append(subscribe)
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
            reply.commandResult.done = BNDone()
        case .pairRequest, .keyProof, .pairCancel, .speedEcho, nil:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(frame) }
    }
}

private struct DictateDialer: TransportDialer {
    let host: DictateHost
    func dial() async throws -> any Transport { DictateTransport(host: host) }
}

private struct DictateTransport: Transport {
    let host: DictateHost
    func send(_ frame: Data) async throws { try await host.received(frame) }
    func receive() async throws -> Data? { await host.next() }
    func close() async { await host.cut() }
}

private func until(_ what: String, isolation: isolated (any Actor)? = #isolation, _ done: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while !(await done()) {
        guard ContinuousClock.now < deadline else { throw DictateTestFailure(what) }
        try await Task.sleep(for: .milliseconds(5))
    }
}

private struct DictateTestFailure: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}

private func ready(_ host: DictateHost) async throws -> Connection {
    let connection = Connection(dialer: DictateDialer(host: host), credentials: Credentials(deviceID: "d", token: "t", build: "b"), timing: fast)
    await connection.start()
    try await until("the connection is ready") { await connection.connectionVersion == 2 }
    return connection
}

private func event(_ handle: UInt32, _ body: BNTalkEvent.OneOf_Event) -> BNHostMessage {
    var message = BNHostMessage()
    message.talkEvent.handle = handle
    message.talkEvent.event = body
    return message
}

private func line(_ seq: UInt32, _ who: String, _ text: String) -> BNTalkEvent.OneOf_Event {
    var line = BNTalkLine()
    line.seq = seq
    line.who = who
    line.text = text
    line.part = 1
    return .line(line)
}

private func ended(_ reason: BNTalkEndReason, _ message: String = "") -> BNTalkEvent.OneOf_Event {
    var ended = BNTalkEnded()
    ended.reason = reason
    ended.message = message
    return .ended(ended)
}

@Test func a2801_doneGoesAfterThePiecesSentBeforeIt() async throws {
    let host = DictateHost()
    let connection = try await ready(host)
    let link = await connection.dictate()
    try await until("the dictation is subscribed") { await !host.subscribes.isEmpty }
    let subscribe = try #require(await host.subscribes.first)
    #expect(subscribe.stream.hasPrefix("dictate:") && StreamName(subscribe.stream) != nil)
    #expect(!subscribe.hasPosition)
    for byte in UInt8(1)...5 { link.send(Data(repeating: byte, count: 3200)) }
    // An empty piece of the mic is never sent: only done is empty.
    link.send(Data())
    link.finish()
    try await until("six pieces") { await host.audio.count == 6 }
    let audio = await host.audio
    #expect(audio.map(\.pcm.count) == [3200, 3200, 3200, 3200, 3200, 0])
    #expect(audio.allSatisfy { $0.handle == subscribe.handle })
    await connection.stop()
}

// MARK: - One whole dictation

@MainActor
private final class FakeMic: DictationMic {
    var chunk: (@Sendable (Data) -> Void)?
    var ended: (@MainActor (String?) -> Void)?
    var stops = 0

    func start(chunk: @escaping @Sendable (Data) -> Void, ended: @escaping @MainActor (String?) -> Void) throws {
        self.chunk = chunk
        self.ended = ended
    }

    func stop() { stops += 1 }
}

@MainActor
private final class Field {
    var text: String
    init(_ text: String) { self.text = text }
    var target: DictationTarget { DictationTarget(read: { self.text }, write: { self.text = $0 }) }
}

@MainActor
private func dictation(_ mic: FakeMic, allowed: Bool = true, endWait: TimeInterval = 5) -> Dictation {
    Dictation(permission: { allowed }, denied: "No mic.", makeMic: { mic }, endWait: endWait)
}

@MainActor @Test func a2801_aDictationPutsItsWordsInTheFieldAndEndsWhenDone() async throws {
    let host = DictateHost()
    let connection = try await ready(host)
    let mic = FakeMic()
    let field = Field("Hello")
    let run = dictation(mic)
    run.start(key: "chat-1", target: field.target) { connection }
    #expect(run.phase == .starting && run.key == "chat-1")
    try await until("the subscribe") { await !host.subscribes.isEmpty }
    let handle = try #require(await host.subscribes.first?.handle)
    try await until("the mic") { mic.chunk != nil }
    mic.chunk?(Data(repeating: 9, count: 3200))
    try await until("a piece") { await host.audio.count == 1 }

    var reset = BNHostMessage()
    reset.resumeReset.handle = handle
    reset.resumeReset.talk.part = 1
    await host.send(reset)
    try await until("listening") { run.phase == .listening }
    await host.send(event(handle, line(1, "partial", "make the")))
    try await until("the partial words") { field.text == "Hello make the" }
    await host.send(event(handle, line(1, "owner", "Make the button red.")))
    try await until("the words that stay") { field.text == "Hello Make the button red." }

    run.finish()
    #expect(run.phase == .finishing && mic.stops == 1)
    try await until("done") { await host.audio.last?.pcm.isEmpty == true }
    await host.send(event(handle, line(2, "owner", "Thanks.")))
    await host.send(event(handle, ended(.stopped)))
    try await until("idle") { run.phase == .idle }
    #expect(field.text == "Hello Make the button red. Thanks.")
    #expect(run.failure(of: "chat-1") == nil && run.key == nil)
    await connection.stop()
}

@MainActor @Test func a2801_cancelUnsubscribesAndGivesTheTextBack() async throws {
    let host = DictateHost()
    let connection = try await ready(host)
    let mic = FakeMic()
    let field = Field("Before")
    let run = dictation(mic)
    run.start(key: "c", target: field.target) { connection }
    try await until("the subscribe") { await !host.subscribes.isEmpty }
    let handle = try #require(await host.subscribes.first?.handle)
    try await until("the mic") { mic.chunk != nil }
    await host.send(event(handle, line(1, "owner", "Oops.")))
    try await until("the words") { field.text == "Before Oops." }
    run.cancel()
    #expect(run.phase == .idle && field.text == "Before" && mic.stops == 1)
    try await until("the unsubscribe") { await host.unsubscribes.contains(handle) }
    await connection.stop()
}

@MainActor @Test func a2801_aFailureKeepsTheWordsAndSaysWhy() async throws {
    let host = DictateHost()
    let connection = try await ready(host)
    let mic = FakeMic()
    let field = Field("")
    let run = dictation(mic)
    run.start(key: "c", target: field.target) { connection }
    try await until("the subscribe") { await !host.subscribes.isEmpty }
    let handle = try #require(await host.subscribes.first?.handle)
    await host.send(event(handle, line(1, "owner", "Kept.")))
    await host.send(event(handle, ended(.failed, "Azure Speech refused the key.")))
    try await until("idle") { run.phase == .idle }
    #expect(field.text == "Kept.")
    #expect(run.failure(of: "c") == "Azure Speech refused the key.")
    #expect(run.failure(of: "other") == nil)
    await connection.stop()
}

@MainActor @Test func a2801_aRefusedMicOrNoConnectionEndsAtOnce() async throws {
    let mic = FakeMic()
    let field = Field("x")
    let denied = dictation(mic, allowed: false)
    denied.start(key: "c", target: field.target) { nil }
    try await until("idle") { denied.phase == .idle }
    #expect(denied.failure(of: "c") == "No mic.")
    let alone = dictation(mic)
    alone.start(key: "c", target: field.target) { nil }
    try await until("idle") { alone.phase == .idle }
    #expect(alone.failure(of: "c") == "No connection to the host of this chat.")
    #expect(field.text == "x" && mic.chunk == nil)
}

@MainActor @Test func a2801_doneWithNoEndStopsAfterTheWait() async throws {
    let host = DictateHost()
    let connection = try await ready(host)
    let mic = FakeMic()
    let field = Field("")
    let run = dictation(mic, endWait: 0.1)
    var idle = false
    run.start(key: "c", target: field.target) { connection }
    run.onIdle { idle = true }
    try await until("the mic") { mic.chunk != nil }
    run.finish()
    try await until("idle") { run.phase == .idle }
    #expect(idle)
    #expect(run.failure(of: "c") == "The last words did not come.")
    await connection.stop()
}

@MainActor @Test func a2801_aCallEndsTheDictationAsDone() async throws {
    let host = DictateHost()
    let connection = try await ready(host)
    let mic = FakeMic()
    let run = dictation(mic)
    run.start(key: "c", target: Field("").target) { connection }
    try await until("the mic") { mic.ended != nil }
    mic.ended?(nil)
    #expect(run.phase == .finishing)
    try await until("done") { await host.audio.last?.pcm.isEmpty == true }
    run.cancel()
    await connection.stop()
}

// MARK: - Live, by hand

/// A mic that plays a recording at the speed of speech, then stays silent.
@MainActor
private final class RecordingMic: DictationMic {
    let pcm: Data
    var playing: Task<Void, Never>?

    init(_ pcm: Data) { self.pcm = pcm }

    func start(chunk: @escaping @Sendable (Data) -> Void, ended: @escaping @MainActor (String?) -> Void) throws {
        let pcm = pcm
        playing = Task.detached {
            var at = 0
            while !Task.isCancelled {
                let end = min(at + 3_200, pcm.count)
                chunk(at < end ? pcm.subdata(in: at..<end) : Data(count: 3_200))
                at = end
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    func stop() { playing?.cancel() }
}

/// CONTRACTS-28.md 6: the app's whole dictation against a real host
/// (`BASTION_LIVE_HOST_URL`, `BASTION_LIVE_DEVICE`, `BASTION_LIVE_TOKEN`)
/// with raw 16 kHz speech (`BASTION_LIVE_SPEECH`), with the dictation of the
/// host's setting. Passes at once when one is not set.
@MainActor @Test func a2801_live_aDictationAgainstARealHost() async throws {
    let env = ProcessInfo.processInfo.environment
    guard let address = env["BASTION_LIVE_HOST_URL"], let url = URL(string: address), let device = env["BASTION_LIVE_DEVICE"],
        let token = env["BASTION_LIVE_TOKEN"], let speech = env["BASTION_LIVE_SPEECH"]
    else { return }
    let pcm = try Data(contentsOf: URL(fileURLWithPath: speech))
    let connection = Connection(
        dialer: WebSocketDialer(url: url), credentials: Credentials(deviceID: device, token: token, build: "live-test"), timing: .standard)
    await connection.start()
    try await until("the connection is ready") { await connection.connectionVersion == 2 }
    let field = Field("Note:")
    let run = Dictation(permission: { true }, denied: "", makeMic: { RecordingMic(pcm) })
    run.start(key: "live", target: field.target) { connection }
    try await until("listening") { run.phase == .listening }
    // The speech, and a second more.
    try await Task.sleep(for: .milliseconds(pcm.count / 32 + 1_000))
    print("before done: \(field.text)")
    let done = ContinuousClock.now
    run.finish()
    let deadline = ContinuousClock.now + .seconds(80)
    while run.phase != .idle, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    print("after done (\(ContinuousClock.now - done)): \(field.text)")
    #expect(run.phase == .idle)
    #expect(run.failure(of: "live") == nil)
    #expect(field.text.hasPrefix("Note: ") && field.text.count > 30)
    await connection.stop()
}

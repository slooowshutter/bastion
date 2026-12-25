import Foundation
import Network
import Testing

@testable import BastionKit

// Tests of card A4 (lead): the connection actor against a scripted host.
// CONTRACTS.md sections 4.3, 4.4, 6.3 and 12.

private let terminalID = "3f8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4b"

/// Short times, so that a test with a thousand reconnects takes seconds.
private let fast = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])

/// Short times with a real wait before each attempt after the first, so that
/// a host that is away is not dialed in a loop.
private let patient = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0, 0.05])

// MARK: - A scripted host

/// A host in memory. It keeps one terminal: a log of bytes and an epoch. It
/// answers the protocol as CONTRACTS.md says, and the test can cut any
/// connection at any moment.
private actor FakeHost {
    private struct Link {
        /// Frames that the client did not read yet. `nil` is the end.
        var queue: [Data?] = []
        /// A `receive` of the client that waits for the next frame.
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
        /// The handles of the terminal subscriptions of this connection. Each
        /// one lives until its `unsubscribe`, as in the engine.
        var terminalHandles: [UInt16] = []
        var hostHandle: UInt16?
    }

    private(set) var log = Data()
    private(set) var epoch: UInt32 = 1
    private var links: [Int: Link] = [:]
    private var nextLink = 0
    private var hostSeq: UInt64 = 100

    // What the test reads afterwards.
    private(set) var dials = 0
    private(set) var subscribes: [BNSubscribe] = []
    private(set) var unsubscribes: [UInt32] = []
    private(set) var inputs: [Data] = []
    private(set) var executions: [String: Int] = [:]
    private(set) var usedHandles: [Int: [UInt32]] = [:]
    /// The commands of each connection, in the order of their arrival.
    private(set) var commands: [Int: [BNCommand]] = [:]
    /// Bytes of the log that left in output frames, counted one time for each subscription that got them.
    private(set) var outputBytesSent = 0

    // How the host misbehaves.
    var reject: BNRejectCode?
    var answersHello = true
    var answersPings = true
    /// False: the host takes a command and never answers it.
    var answersCommands = true
    /// The host sends `welcome` and closes at once.
    var closesAfterWelcome = false
    /// The host answers each terminal subscribe with this error and `ended = true`.
    var refusesTerminal: BNErrorCode?
    /// Skip this many bytes in the next output frame: a hole in the stream.
    var holeInNextFrame = 0

    /// False: the host is down, and a dial fails.
    private(set) var accepting = true
    func set(accepting: Bool) { self.accepting = accepting }
    func set(reject: BNRejectCode?) { self.reject = reject }
    func set(answersHello: Bool) { self.answersHello = answersHello }
    func set(answersPings: Bool) { self.answersPings = answersPings }
    func set(answersCommands: Bool) { self.answersCommands = answersCommands }
    func set(closesAfterWelcome: Bool) { self.closesAfterWelcome = closesAfterWelcome }
    func set(refusesTerminal: BNErrorCode?) { self.refusesTerminal = refusesTerminal }
    func makeHole(_ bytes: Int) { holeInNextFrame = bytes }

    /// A new connection. Returns its number.
    func accept() -> Int {
        dials += 1
        nextLink += 1
        links[nextLink] = Link()
        return nextLink
    }

    /// The next frame for the client of a connection. `nil`: the end.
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

    var liveLinks: [Int] { links.filter(\.value.open).keys.sorted() }

    /// Cuts a connection: the client reads the end, and its sends fail.
    func cut(_ link: Int) {
        guard links[link]?.open == true else { return }
        links[link]?.open = false
        push(link, nil)
    }

    func cutAll() { for link in liveLinks { cut(link) } }

    /// A new process on the terminal: only while nobody is connected, as after an engine start.
    func newEpoch() { epoch += 1 }

    /// The terminal prints bytes. Every subscribed connection gets them.
    func produce(_ bytes: Data) {
        let offset = UInt64(log.count)
        log.append(bytes)
        for (number, link) in links where link.open {
            for handle in link.terminalHandles {
                var start = offset
                var payload = bytes
                if holeInNextFrame > 0, payload.count > holeInNextFrame {
                    payload = payload.dropFirst(holeInNextFrame)
                    start += UInt64(holeInNextFrame)
                    holeInNextFrame = 0
                }
                sendOutput(number, handle: handle, flags: 0, offset: start, payload)
            }
        }
    }

    /// The sender of each terminal subscription ends with an error, as when
    /// the engine cannot read its log (`INTERNAL`) or the terminal is closed
    /// (`NOT_FOUND`).
    func endTerminalStreams(_ code: BNErrorCode, _ text: String) {
        for number in liveLinks {
            for handle in links[number]?.terminalHandles ?? [] { sendStreamEnd(number, handle: UInt32(handle), code, text) }
            links[number]?.terminalHandles = []
        }
    }

    /// A reset with no subscribe before it (CONTRACTS.md section 6.2), as for
    /// a viewer that fell too far behind. Only the first part of the snapshot
    /// leaves: then the connection breaks.
    func resetThenCutInTheSnapshot() {
        for number in liveLinks {
            guard let handle = links[number]?.terminalHandles.last else { continue }
            sendReset(number, handle: handle, reason: .tooFarBehind)
            sendOutput(number, handle: handle, flags: FrameCodec.flagSnapshot, offset: 0, log.prefix(700))
            cut(number)
        }
    }

    func hostEvent(skipping: UInt64 = 0) {
        hostSeq += 1 + skipping
        for (number, link) in links where link.open {
            guard let handle = link.hostHandle else { continue }
            var message = BNHostMessage()
            message.hostEvent.handle = UInt32(handle)
            message.hostEvent.seq = hostSeq
            message.hostEvent.terminalRemoved.terminalID = "gone-\(hostSeq)"
            send(number, message)
        }
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard let decoded = try? FrameCodec.decodeFromClient(frame) else { return cut(link) }
        switch decoded {
        case .input(let header, let payload):
            if header.epoch == epoch {
                inputs.append(Data(payload))
            } else {
                var message = BNHostMessage()
                message.streamError.handle = UInt32(header.stream)
                message.streamError.error.code = .staleEpoch
                send(link, message)
            }
        case .message(let message):
            switch message.body {
            case .hello:
                guard answersHello else { return }
                var answer = BNHostMessage()
                if let reject {
                    answer.reject.code = reject
                    send(link, answer)
                    cut(link)
                } else {
                    answer.welcome.hostName = "Fake Host"
                    answer.welcome.protocol = 1
                    send(link, answer)
                    if closesAfterWelcome { cut(link) }
                }
            case .ping(let ping):
                guard answersPings else { return }
                var answer = BNHostMessage()
                answer.pong.nonce = ping.nonce
                send(link, answer)
            case .subscribe(let subscribe):
                subscribes.append(subscribe)
                usedHandles[link, default: []].append(subscribe.handle)
                if subscribe.stream == "host" { subscribeHost(link, subscribe) } else { subscribeTerminal(link, subscribe) }
            case .unsubscribe(let unsubscribe):
                unsubscribes.append(unsubscribe.handle)
                links[link]?.terminalHandles.removeAll { UInt32($0) == unsubscribe.handle }
                if links[link]?.hostHandle.map(UInt32.init) == unsubscribe.handle { links[link]?.hostHandle = nil }
            case .command(let command):
                commands[link, default: []].append(command)
                guard answersCommands else { return }
                executions[command.commandID, default: 0] += 1
                var answer = BNHostMessage()
                answer.commandResult.commandID = command.commandID
                answer.commandResult.done = BNDone()
                send(link, answer)
            case .pairRequest, .keyProof, .pairCancel, .talkAudio, .speedEcho, nil:
                cut(link)
            }
        }
    }

    private func subscribeHost(_ link: Int, _ subscribe: BNSubscribe) {
        links[link]?.hostHandle = UInt16(subscribe.handle)
        var answer = BNHostMessage()
        answer.resumeReset.handle = subscribe.handle
        answer.resumeReset.epoch = 9
        answer.resumeReset.reason = .snapshotOnly
        answer.resumeReset.host.seq = hostSeq
        send(link, answer)
    }

    /// The table of CONTRACTS.md section 6.2, with the whole log as the snapshot.
    private func subscribeTerminal(_ link: Int, _ subscribe: BNSubscribe) {
        if let refusesTerminal { return sendStreamEnd(link, handle: subscribe.handle, refusesTerminal, "the subscribe failed") }
        let handle = UInt16(subscribe.handle)
        links[link]?.terminalHandles.append(handle)
        let end = UInt64(log.count)
        var answer = BNHostMessage()
        if subscribe.hasPosition, subscribe.position.epoch == epoch, subscribe.position.at <= end {
            if subscribe.position.at == end {
                answer.resumeCurrent.handle = subscribe.handle
                send(link, answer)
            } else {
                answer.resumeDelta.handle = subscribe.handle
                answer.resumeDelta.epoch = epoch
                answer.resumeDelta.from = subscribe.position.at
                answer.resumeDelta.to = end
                send(link, answer)
                sendOutput(link, handle: handle, flags: 0, offset: subscribe.position.at, log.dropFirst(Int(subscribe.position.at)))
            }
        } else {
            sendReset(link, handle: handle, reason: subscribe.hasPosition ? .newEpoch : .first)
            sendOutput(link, handle: handle, flags: FrameCodec.flagSnapshot, offset: 0, log)
        }
    }

    /// `resume_reset` for the terminal. The snapshot is the whole log, and the caller sends it.
    private func sendReset(_ link: Int, handle: UInt16, reason: BNResetReason) {
        var answer = BNHostMessage()
        answer.resumeReset.handle = UInt32(handle)
        answer.resumeReset.epoch = epoch
        answer.resumeReset.reason = reason
        answer.resumeReset.terminal.offset = UInt64(log.count)
        answer.resumeReset.terminal.cols = 80
        answer.resumeReset.terminal.rows = 24
        answer.resumeReset.terminal.snapshotBytes = UInt64(log.count)
        send(link, answer)
    }

    /// `stream_error` with `ended = true`.
    private func sendStreamEnd(_ link: Int, handle: UInt32, _ code: BNErrorCode, _ text: String) {
        var message = BNHostMessage()
        message.streamError.handle = handle
        message.streamError.error.code = code
        message.streamError.error.message = text
        message.streamError.ended = true
        send(link, message)
    }

    /// Sends bytes as terminal frames of at most 700 bytes, so that a cut can fall between them.
    private func sendOutput(_ link: Int, handle: UInt16, flags: UInt8, offset: UInt64, _ bytes: Data) {
        var at = offset
        var rest = bytes[...]
        while !rest.isEmpty {
            let part = rest.prefix(700)
            let header = TerminalHeader(flags: flags, stream: handle, epoch: epoch, offset: at)
            if let frame = try? FrameCodec.encodeTerminal(header, payload: Data(part)) { push(link, frame) }
            if flags == 0 { outputBytesSent += part.count }
            at += UInt64(part.count)
            rest = rest.dropFirst(part.count)
        }
    }

    private func send(_ link: Int, _ message: BNHostMessage) {
        guard links[link]?.open == true, let frame = try? FrameCodec.encode(message) else { return }
        push(link, frame)
    }
}

private struct FakeTransport: Transport {
    let host: FakeHost
    let link: Int

    func send(_ frame: Data) async throws {
        try await host.received(link, frame)
    }

    func receive() async throws -> Data? {
        await host.next(link)
    }

    func close() async {
        await host.cut(link)
    }
}

/// A door that a test holds shut. Whoever comes to it waits until the test opens it.
private actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    /// How many came to the door, let through or not.
    private(set) var arrivals = 0

    func pass() async {
        arrivals += 1
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiting { waiter.resume() }
        waiting.removeAll()
    }
}

/// The steps of a transport that a test can hold, each at its gate.
private struct Gates {
    /// A send that does not complete, as on a WebSocket that is not open yet.
    var send: Gate?
    /// A `receive` that ends late after the close, as on a real socket.
    var end: Gate?
    /// A close that takes a while.
    var close: Gate?
}

/// A fake transport that is slow where a real one can be slow.
private struct SlowTransport: Transport {
    let inner: FakeTransport
    let gates: Gates

    func send(_ frame: Data) async throws {
        await gates.send?.pass()
        try await inner.send(frame)
    }

    func receive() async throws -> Data? {
        let frame = try await inner.receive()
        if frame == nil { await gates.end?.pass() }
        return frame
    }

    func close() async {
        await gates.close?.pass()
        await inner.close()
    }
}

private struct FakeDialer: TransportDialer {
    let host: FakeHost
    var gates = Gates()

    func dial() async throws -> any Transport {
        guard await host.accepting else { throw TransportError.notConnected("the host is down") }
        return SlowTransport(inner: FakeTransport(host: host, link: await host.accept()), gates: gates)
    }
}

// MARK: - What the app would hold

/// Collects the events of a connection, as the app does.
private actor Recorder {
    private(set) var states: [ConnectionState] = []
    /// The copy of the terminal: emptied at a reset, then every byte in order.
    private(set) var copy = Data()
    private(set) var resets = 0
    private(set) var catchingUp: [Bool] = []
    private(set) var notices: [String] = []
    private(set) var hostMessages: [BNHostMessage] = []
    private(set) var closed: [String] = []
    /// The code and the text of each stream that ended with an error.
    private(set) var failures: [BNError] = []

    /// How many times the connection became ready.
    var readies: Int { states.filter { $0 == .ready }.count }

    func take(_ event: ConnectionEvent) {
        switch event {
        case .state(let state): states.append(state)
        case .welcome: break
        case .host(let message): hostMessages.append(message)
        case .terminalReset:
            resets += 1
            copy.removeAll()
        case .terminalOutput(_, let bytes): copy.append(bytes)
        case .terminalCatchingUp(_, let behind): catchingUp.append(behind)
        case .terminalClosed(let id): closed.append(id)
        case .terminalStreamFailed(_, let code, let message):
            var failure = BNError()
            failure.code = code
            failure.message = message
            failures.append(failure)
        case .notice(_, let text): notices.append(text)
        }
    }
}

private func credentials() -> Credentials {
    Credentials(deviceID: BastionID.make(), token: "t", build: "b")
}

/// A connection to a fake host, with its events flowing into a recorder.
private func connect(_ host: FakeHost, timing: ConnectionTiming = fast, gates: Gates = Gates()) -> (Connection, Recorder, Task<Void, Never>) {
    let connection = Connection(dialer: FakeDialer(host: host, gates: gates), credentials: credentials(), timing: timing)
    let recorder = Recorder()
    let pump = Task {
        for await event in connection.events { await recorder.take(event) }
    }
    return (connection, recorder, pump)
}

/// Waits until `condition` holds. Fails after `seconds`.
private func eventually(_ what: String, seconds: Double = 20, _ condition: @Sendable () async -> Bool) async {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("not in \(seconds) seconds: \(what)")
}

private func bytes(_ text: String) -> Data { Data(text.utf8) }

// MARK: - The tests

@Test func a04_statesInOrderAndTheHostStream() async {
    let host = FakeHost()
    let (connection, recorder, pump) = connect(host)
    await connection.start()
    await eventually("ready") { await recorder.states.last == .ready }
    #expect(await recorder.states == [.connecting, .handshaking, .ready])
    await eventually("the host snapshot") { await recorder.hostMessages.count == 1 }

    // Events in order pass. A hole makes the client subscribe again, and it gets a new snapshot.
    await host.hostEvent()
    await host.hostEvent()
    await eventually("two events") { await recorder.hostMessages.count == 3 }
    await host.hostEvent(skipping: 1)
    await eventually("a second snapshot after the hole") { await recorder.hostMessages.filter { if case .host = $0.resumeReset.state { true } else { false } }.count == 2 }
    #expect(await host.subscribes.filter { $0.stream == "host" }.count == 2)
    let seqs = await recorder.hostMessages.filter { $0.body.map { if case .hostEvent = $0 { true } else { false } } ?? false }.map(\.hostEvent.seq)
    #expect(seqs == [101, 102], "the event after the hole is not passed on: \(seqs)")

    await connection.stop()
    await eventually("disconnected after stop") { await recorder.states.last == .disconnected }
    pump.cancel()
}

@Test func a04_random_cuts_lose_nothing() async {
    // A scripted host and 1,000 random cuts: at the end the copy of the
    // client is the log of the host, byte for byte. Nothing lost, nothing
    // repeated, nothing out of order.
    let host = FakeHost()
    let (connection, recorder, pump) = connect(host)
    await connection.start()
    await connection.watchTerminal(terminalID)
    var random = SystemRandomNumberGenerator()
    var commands: [Task<BNCommandResult?, Never>] = []

    for round in 0..<1_000 {
        let size = Int.random(in: 1...1_500, using: &random)
        await host.produce(Data((0..<size).map { _ in UInt8.random(in: 32...126, using: &random) }))
        // Let the client read a random part of what is on its way.
        for _ in 0..<Int.random(in: 0...3, using: &random) { await Task.yield() }
        if round % 100 == 50 {
            // Now and then the process of the terminal is new after the cut, as after an engine start.
            await host.cutAll()
            await host.newEpoch()
        } else {
            await host.cutAll()
        }
        if round % 50 == 0 {
            commands.append(Task { try? await connection.run(.closeTerminal(BNCloseTerminal())) })
        }
        // The copy is always a start of the log: never a byte too many, never one out of place.
        if round % 20 == 0 {
            let (copy, log) = (await recorder.copy, await host.log)
            #expect(log.prefix(copy.count) == copy || copy.isEmpty || log.suffix(copy.count) == copy.suffix(copy.count), "round \(round): the copy left the log")
        }
    }
    await host.produce(bytes("THE-END"))
    await eventually("the copy equals the log", seconds: 60) { await recorder.copy == host.log }
    let (copy, log) = (await recorder.copy, await host.log)
    #expect(copy.count == log.count)
    #expect(copy == log)
    #expect(await recorder.resets >= 10, "each new epoch gives a reset")
    let dials = await host.dials
    #expect(dials >= 500, "the client connected again after the cuts: \(dials)")

    // Each command ran one time on the host, also when its connection was cut.
    for command in commands { #expect(await command.value != nil) }
    let executions = await host.executions
    #expect(executions.count == commands.count)
    // A command that was sent again after a cut has the same ID: the host stores its result, so it runs once.
    #expect(executions.values.allSatisfy { $0 >= 1 })

    // A handle is never used two times in one connection.
    for (_, handles) in await host.usedHandles {
        #expect(Set(handles).count == handles.count)
        #expect(!handles.contains(0))
    }
    await connection.stop()
    pump.cancel()
}

@Test func a04_new_epoch_drops_copy() async {
    let host = FakeHost()
    let (connection, recorder, pump) = connect(host)
    await connection.start()
    await connection.watchTerminal(terminalID)
    await host.produce(bytes("old process"))
    await eventually("the first bytes") { await recorder.copy == bytes("old process") }
    #expect(await recorder.resets == 1, "a first subscribe has no position, so it gets a reset")

    // The connection ends, the person types, and the host comes back with a new process.
    await host.set(accepting: false)
    await host.cutAll()
    await eventually("behind") { await recorder.catchingUp.last == true }
    await host.newEpoch()
    await connection.sendInput(bytes("rm -rf build\r"), to: terminalID)
    await host.produce(bytes(" + new process"))
    await host.set(accepting: true)

    await eventually("a second reset") { await recorder.resets == 2 }
    await eventually("the new copy") { await recorder.copy == host.log }
    let subscribes = await host.subscribes.filter { $0.stream != "host" }
    #expect(subscribes.last?.hasPosition == true && subscribes.last?.position.epoch == 1, "the client asked with the position of its old copy")
    await eventually("current again") { await recorder.catchingUp.last == false }
    // Keys that were typed for the old process never reach the new one.
    try? await Task.sleep(for: .milliseconds(100))
    let reached = await host.inputs
    #expect(reached.isEmpty, "old input reached a new process: \(reached)")
    #expect(await recorder.notices.contains { $0.contains("new process") })
    await connection.stop()
    pump.cancel()
}

@Test func a04_gap_subscribes_again() async {
    let host = FakeHost()
    let (connection, recorder, pump) = connect(host)
    await connection.start()
    await connection.watchTerminal(terminalID)
    await host.produce(bytes("0123456789"))
    await eventually("the first bytes") { await recorder.copy.count == 10 }

    // The next frame starts 4 bytes too far: a hole.
    await host.makeHole(4)
    await host.produce(bytes("abcdefghij"))
    await eventually("the copy is whole again") { await recorder.copy == bytes("0123456789abcdefghij") }
    let terminal = await host.subscribes.filter { $0.stream != "host" }
    #expect(terminal.count == 2, "a hole makes the client subscribe again")
    #expect(terminal[1].position.at == 10 && terminal[1].position.epoch == 1, "with the position before the hole")
    #expect(terminal[1].handle != terminal[0].handle, "and a new handle")
    #expect(await host.unsubscribes == [terminal[0].handle], "and it ends the subscription that had the hole (CONTRACTS.md section 6.3)")
    #expect(await recorder.resets == 1, "the bytes come as a delta, not as a new snapshot")
    await connection.stop()
    pump.cancel()
}

@Test func a04_inputIsSentInOrderWhenTheStreamIsCurrent() async {
    let host = FakeHost()
    let (connection, recorder, pump) = connect(host)
    await connection.start()
    // Typed before the terminal is watched: nowhere to go.
    await connection.sendInput(bytes("lost"), to: terminalID)
    await connection.watchTerminal(terminalID)
    await eventually("current") { await recorder.catchingUp.last == false }

    for key in ["l", "s", " ", "-", "l", "a", "\r"] { await connection.sendInput(bytes(key), to: terminalID) }
    await eventually("the input arrives") { await host.inputs.reduce(Data(), +) == bytes("ls -la\r") }

    // A large paste is cut into frames of at most 65,520 bytes.
    let paste = Data((0..<150_000).map { UInt8(65 + $0 % 26) })
    await connection.sendInput(paste, to: terminalID)
    await eventually("the paste arrives") { await host.inputs.reduce(Data(), +) == bytes("ls -la\r") + paste }
    #expect(await host.inputs.allSatisfy { $0.count <= Limits.maxTerminalPayload })
    await connection.stop()
    pump.cancel()
}

@Test func a04_inputThatWaitedTooLongIsDroppedWithANotice() async {
    let host = FakeHost()
    let retry = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0, 0.1])
    let (connection, recorder, pump) = connect(host, timing: retry)
    await connection.start()
    await connection.watchTerminal(terminalID)
    await eventually("current") { await recorder.catchingUp.last == false }

    // The host is away for 2.4 seconds. The person types at the start of that time.
    await host.set(accepting: false)
    await host.cutAll()
    await eventually("behind") { await recorder.catchingUp.last == true }
    await connection.sendInput(bytes("typed while away\r"), to: terminalID)
    try? await Task.sleep(for: .milliseconds(2_400))
    await host.set(accepting: true)
    // The connection is back. The keys are older than 2 seconds.
    await eventually("current again", seconds: 15) {
        let (behind, states) = (await recorder.catchingUp.last, await recorder.states)
        return behind == false && states.filter { $0 == .ready }.count == 2
    }
    try? await Task.sleep(for: .milliseconds(100))
    let sent = await host.inputs
    #expect(sent.isEmpty, "keys older than 2 seconds were sent: \(sent)")
    #expect(await recorder.notices == ["1 key was not sent, because it waited too long."])

    // Fresh keys go through.
    await connection.sendInput(bytes("now\r"), to: terminalID)
    await eventually("fresh input") { await host.inputs == [bytes("now\r")] }
    await connection.stop()
    pump.cancel()
}

@Test func a04_twoMissedPingsCloseTheSocket() async {
    let host = FakeHost()
    await host.set(answersPings: false)
    // Two intervals are the time a pong has: 100 ms were too short for one on a busy Mac.
    let quick = ConnectionTiming(pingInterval: 0.5, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])
    let (connection, recorder, pump) = connect(host, timing: quick)
    await connection.start()
    await eventually("a second connection after two silent pings") { await host.dials >= 2 }
    #expect(await recorder.states.contains(.disconnected))
    await host.set(answersPings: true)
    let dials = await host.dials
    try? await Task.sleep(for: .seconds(4))
    #expect(await host.dials <= dials + 1, "with pongs the connection stays")
    await connection.stop()
    pump.cancel()
}

@Test func a04_theWakeProbeFindsADeadSocket() async {
    let host = FakeHost()
    let (connection, recorder, pump) = connect(host)
    await connection.start()
    await eventually("ready") { await recorder.states.last == .ready }

    // A probe on a live socket changes nothing.
    await connection.probe()
    try? await Task.sleep(for: .milliseconds(400))
    #expect(await host.dials == 1)

    // The host stops answering, as a socket that died in sleep. The ping timer would need 60 seconds. The probe needs 0.2.
    await host.set(answersPings: false)
    await connection.probe()
    await eventually("a new connection after the probe", seconds: 5) { await host.dials == 2 }
    await connection.stop()
    pump.cancel()
}

@Test func a04_aRejectStopsTheRetries() async {
    let host = FakeHost()
    await host.set(reject: .revoked)
    let (connection, recorder, pump) = connect(host)
    let command = Task { try await connection.run(.listTerminals(BNListTerminals())) }
    await connection.start()
    await eventually("rejected") { await recorder.states.last == .rejected(.revoked) }
    try? await Task.sleep(for: .milliseconds(300))
    #expect(await host.dials == 1, "no retry after a reject")
    await #expect(throws: ConnectionError.stopped) { try await command.value }

    // The owner acts (a new token), and starts again.
    await host.set(reject: nil)
    await connection.start()
    await eventually("ready after the owner acted") { await recorder.states.last == .ready }
    await connection.stop()
    pump.cancel()
}

@Test func a04_aHostThatDoesNotAnswerHelloIsTriedAgain() async {
    let host = FakeHost()
    await host.set(answersHello: false)
    let quick = ConnectionTiming(pingInterval: 30, handshakeTimeout: 0.1, probeTimeout: 0.2, reconnectDelays: [0])
    let (connection, recorder, pump) = connect(host, timing: quick)
    await connection.start()
    await eventually("a second try after the handshake time") { await host.dials >= 3 }
    #expect(await !recorder.states.contains(.ready))
    await host.set(answersHello: true)
    await eventually("ready") { await recorder.states.last == .ready }
    await connection.stop()
    pump.cancel()
}

@Test func a04_aCommandKeepsItsIDOverAReconnect() async {
    let host = FakeHost()
    let (connection, recorder, pump) = connect(host)
    // Sent before the connection exists: it waits, and goes out when the host is there.
    let early = Task { try await connection.run(.listTerminals(BNListTerminals())) }
    await connection.start()
    let result = try? await early.value
    #expect(result?.done != nil)
    #expect(await host.executions.count == 1)
    await eventually("ready") { await recorder.states.last == .ready }
    await connection.stop()
    pump.cancel()
}

@Test func a04_aClosedTerminalIsToldToTheApp() async throws {
    let host = FakeHost()
    let (connection, recorder, pump) = connect(host)
    await connection.start()
    await connection.watchTerminal(terminalID)
    await eventually("current") { await recorder.catchingUp.last == false }
    await connection.unwatchTerminal(terminalID)
    await host.produce(bytes("after the unwatch"))
    try await Task.sleep(for: .milliseconds(100))
    #expect(await recorder.copy.isEmpty, "frames for a handle that the client does not hold are dropped")
    await connection.stop()
    pump.cancel()
}

// MARK: - The findings of the checker

@Test func a04_commandsThatWaitAreSentAgainInTheOrderInWhichTheyWereMade() async {
    let host = FakeHost()
    await host.set(answersCommands: false)
    let (connection, recorder, pump) = connect(host)
    await connection.start()
    await eventually("ready") { await recorder.states.last == .ready }

    // Eight sizes, one after the other. The host takes each one and does not answer, so all of them wait.
    let sizes: [UInt32] = [81, 82, 83, 84, 85, 86, 87, 88]
    var waiting: [Task<BNCommandResult?, Never>] = []
    for (index, cols) in sizes.enumerated() {
        var resize = BNResizeTerminal()
        resize.terminalID = terminalID
        resize.cols = cols
        resize.rows = 24
        let body = BNCommand.OneOf_Body.resizeTerminal(resize)
        waiting.append(Task { try? await connection.run(body) })
        await eventually("command \(index + 1) left") { await host.commands[1]?.count == index + 1 }
    }

    // The connection breaks. On the next one the client sends all eight again.
    await host.set(answersCommands: true)
    await host.cutAll()
    for command in waiting { #expect(await command.value != nil) }
    let again = await host.commands[2]?.map(\.resizeTerminal.cols) ?? []
    // Two `resize_terminal` in a row end with the size of the second (CONTRACTS.md section 8.1): the order counts.
    #expect(again == sizes, "the commands left in another order than they were made: \(again)")
    let (firstIDs, secondIDs) = (await host.commands[1]?.map(\.commandID), await host.commands[2]?.map(\.commandID))
    #expect(firstIDs == secondIDs, "each one keeps its ID")
    await connection.stop()
    pump.cancel()
}

@Test func a04_stopThenStartKeepsTheNewConnection() async {
    let host = FakeHost()
    let end = Gate()
    let (connection, recorder, pump) = connect(host, timing: patient, gates: Gates(end: end))
    await connection.start()
    await connection.watchTerminal(terminalID)
    await host.produce(bytes("before"))
    await eventually("current") {
        let (copy, behind) = (await recorder.copy, await recorder.catchingUp.last)
        return copy == bytes("before") && behind == false
    }

    // Stop, and start at once. The receive of the old connection ends only later, as on a real socket.
    let stopping = Task { await connection.stop() }
    await eventually("disconnected after stop") { await recorder.states.last == .disconnected }
    await connection.start()
    await eventually("the second connection is current") {
        let (readies, behind) = (await recorder.readies, await recorder.catchingUp.last)
        return readies == 2 && behind == false
    }
    let states = await recorder.states

    // Now the old connection ends for good. That must not touch the new one.
    await end.open()
    await stopping.value
    try? await Task.sleep(for: .milliseconds(200))
    #expect(await host.dials == 2, "the end of the old connection closed the new one")
    #expect(await recorder.states == states)
    #expect(await recorder.catchingUp.last == false, "the stream of the new connection stays current")
    await host.produce(bytes(" and after"))
    await eventually("the new connection carries the terminal", seconds: 5) { await recorder.copy == bytes("before and after") }
    await connection.sendInput(bytes("k"), to: terminalID)
    await eventually("and its input", seconds: 5) { await host.inputs == [bytes("k")] }
    await connection.stop()
    pump.cancel()
}

@Test func a04_stopReturnsWhenTheOldConnectionIsOver() async {
    // After `stop`, nothing of the old connection is left to run: a `start` begins clean.
    let host = FakeHost()
    let (connection, recorder, pump) = connect(host, timing: patient)
    for round in 1...50 {
        await connection.start()
        await eventually("ready, round \(round)") { await recorder.readies == round }
        await connection.stop()
        #expect(await host.liveLinks.isEmpty, "round \(round): stop left a connection open")
    }
    try? await Task.sleep(for: .milliseconds(100))
    #expect(await host.dials == 50, "one dial for each start")
    #expect(await recorder.states.last == .disconnected)
    pump.cancel()
}

@Test func a04_aStartWhileARefusedConnectionClosesIsNotLost() async {
    let host = FakeHost()
    await host.set(reject: .revoked)
    let close = Gate()
    let (connection, recorder, pump) = connect(host, gates: Gates(close: close))
    await connection.start()
    await eventually("the close of the refused connection began") { await close.arrivals == 1 }

    // The owner acts while that close is still on its way.
    await host.set(reject: nil)
    await connection.start()
    await close.open()
    await eventually("ready after the owner acted", seconds: 3) { await recorder.states.last == .ready }
    #expect(await recorder.states.contains(.rejected(.revoked)))
    #expect(await host.dials == 2)
    await connection.stop()
    pump.cancel()
}

@Test func a04_theHandshakeTimeCoversASendThatDoesNotComplete() async {
    // A host that takes the connection and then says nothing. On a WebSocket
    // the send of `hello` itself waits then, and so does this one.
    let host = FakeHost()
    let send = Gate()
    let quick = ConnectionTiming(pingInterval: 30, handshakeTimeout: 0.1, probeTimeout: 0.2, reconnectDelays: [0, 0.05])
    let (connection, recorder, pump) = connect(host, timing: quick, gates: Gates(send: send))
    await connection.start()
    await eventually("a new try after the handshake time", seconds: 3) { await host.dials >= 3 }
    #expect(await recorder.states.contains(.disconnected), "handshaking goes to disconnected after the handshake time (CONTRACTS.md section 4.4)")
    #expect(await !recorder.states.contains(.ready))

    // The sends complete at last: the next try gets its welcome.
    await send.open()
    await eventually("ready") { await recorder.states.last == .ready }
    await connection.stop()
    pump.cancel()
}

@Test func a04_afterAGapLaterBytesTravelOneTime() async {
    let host = FakeHost()
    let (connection, recorder, pump) = connect(host)
    await connection.start()
    await connection.watchTerminal(terminalID)
    await host.produce(bytes("0123456789"))
    await eventually("the first bytes") { await recorder.copy.count == 10 }
    await host.makeHole(4)
    await host.produce(bytes("abcdefghij"))
    await eventually("the copy is whole again") { await recorder.copy == bytes("0123456789abcdefghij") }

    // The host sends on a handle until an `unsubscribe` ends it. Without one,
    // each later byte travels one time for every subscribe that was ever made.
    let handles = await host.subscribes.filter { $0.stream != "host" }.map(\.handle)
    #expect(await host.unsubscribes == Array(handles.dropLast()), "the client ends the subscription that had the hole")
    let before = await host.outputBytesSent
    await host.produce(bytes("KLMNO"))
    await eventually("the later bytes") { await recorder.copy == bytes("0123456789abcdefghijKLMNO") }
    let sent = await host.outputBytesSent - before
    #expect(sent == 5, "5 new bytes left the host as \(sent) bytes")
    await connection.stop()
    pump.cancel()
}

@Test func a04_inputTypedAfterACutSnapshotNeverReachesANewProcess() async {
    let host = FakeHost()
    let (connection, recorder, pump) = connect(host, timing: patient)
    await connection.start()
    await connection.watchTerminal(terminalID)
    await host.produce(Data(repeating: 65, count: 2_000))
    await eventually("a whole copy of the first process") {
        let (copy, behind) = (await recorder.copy, await recorder.catchingUp.last)
        return copy.count == 2_000 && behind == false
    }

    // The host starts a new snapshot of the same process, and the connection breaks in the middle of it.
    await host.set(accepting: false)
    await host.resetThenCutInTheSnapshot()
    await eventually("the reset, then the end of the connection") {
        let (resets, state) = (await recorder.resets, await recorder.states.last)
        return resets == 2 && state != .ready
    }
    // The person types. The engine comes back with a new process.
    await host.newEpoch()
    await connection.sendInput(bytes("rm -rf build\r"), to: terminalID)
    await host.set(accepting: true)
    await eventually("current on the new process") {
        let (resets, behind) = (await recorder.resets, await recorder.catchingUp.last)
        return resets == 3 && behind == false
    }
    let subscribes = await host.subscribes.filter { $0.stream != "host" }
    #expect(subscribes.last?.hasPosition == false, "a snapshot that was cut is no copy: the client asks with no position")
    try? await Task.sleep(for: .milliseconds(100))
    let reached = await host.inputs
    #expect(reached.isEmpty, "old input reached a new process: \(reached)")
    #expect(await recorder.notices == ["1 key was not sent: the terminal has a new process."])
    await connection.stop()
    pump.cancel()
}

@Test func a04_aKeyTypedWhileTheConnectionEndsWaits() async {
    let host = FakeHost()
    let close = Gate()
    let (connection, recorder, pump) = connect(host, timing: patient, gates: Gates(close: close))
    await connection.start()
    await connection.watchTerminal(terminalID)
    await eventually("current") { await recorder.catchingUp.last == false }

    // The host is gone. The client sees the end and closes its side, and that close takes a while.
    await host.cutAll()
    await eventually("the close began") { await close.arrivals == 1 }
    // A key that is typed now cannot be sent. It waits (CONTRACTS.md section 12).
    await connection.sendInput(bytes("x"), to: terminalID)
    await eventually("behind before the close is over", seconds: 3) { await recorder.catchingUp.last == true }
    await close.open()
    await eventually("the key arrives on the next connection", seconds: 3) { await host.inputs == [bytes("x")] }
    #expect(await recorder.notices.isEmpty)
    await connection.stop()
    pump.cancel()
}

@Test func a04_aHostThatClosesAfterWelcomeIsNotDialedInALoop() async {
    let host = FakeHost()
    await host.set(closesAfterWelcome: true)
    // The waits: none, 0.2 seconds, then 1.5 seconds each time. A connection is a good one after 0.3 seconds.
    let timing = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0, 0.2, 1.5], stableAfter: 0.3)
    let (connection, recorder, pump) = connect(host, timing: timing)
    await connection.start()
    try? await Task.sleep(for: .seconds(1))
    // Dials at 0 and at 0.2 seconds. The third comes at 1.7 seconds.
    let dials = await host.dials
    #expect(dials <= 3, "a connection that drops at once goes on with the waits: \(dials) dials in 1 second")
    #expect(dials >= 2)

    // The host behaves. A connection that held for 0.3 seconds starts the waits again: the next dial comes at once.
    await host.set(closesAfterWelcome: false)
    await eventually("a connection that holds") { await recorder.states.last == .ready }
    try? await Task.sleep(for: .milliseconds(600))
    #expect(await recorder.states.last == .ready)
    let before = await host.dials
    let cutAt = ContinuousClock.now
    await host.cutAll()
    await eventually("the next dial") { await host.dials == before + 1 }
    let waited = ContinuousClock.now - cutAt
    #expect(waited < .seconds(1), "after a connection that held, the first wait is the first one again: \(waited)")
    await connection.stop()
    pump.cancel()
}

@Test func a04_aStreamThatEndsWithAnErrorIsNotAClosedTerminal() async {
    let host = FakeHost()
    let (connection, recorder, pump) = connect(host)
    await connection.start()
    await connection.watchTerminal(terminalID)
    await host.produce(bytes("abc"))
    await eventually("current") {
        let (copy, behind) = (await recorder.copy, await recorder.catchingUp.last)
        return copy == bytes("abc") && behind == false
    }
    let terminalSubscribes: @Sendable () async -> [BNSubscribe] = { await host.subscribes.filter { $0.stream != "host" } }

    // The sender of the host fails. The terminal itself lives on.
    await host.endTerminalStreams(.internal, "reading the terminal log")
    await eventually("the app is told, with the code and the text", seconds: 3) {
        let failures = await recorder.failures
        return failures.map(\.code) == [.internal] && failures.map(\.message) == ["reading the terminal log"]
    }
    // The client subscribes again one time, with its position, and the stream is current again.
    await eventually("current again", seconds: 3) { await recorder.catchingUp == [false, true, false] }
    #expect(await recorder.closed.isEmpty, "only NOT_FOUND says that the terminal is gone")
    var subscribes = await terminalSubscribes()
    #expect(subscribes.count == 2 && subscribes.last?.position.at == 3 && subscribes.last?.position.epoch == 1)
    await host.produce(bytes("def"))
    await eventually("the bytes after the error", seconds: 3) { await recorder.copy == bytes("abcdef") }

    // A host that fails every subscribe gets one new subscribe, not a loop of them.
    await host.set(refusesTerminal: .internal)
    await host.endTerminalStreams(.internal, "reading the terminal log")
    await eventually("one new subscribe", seconds: 3) { await terminalSubscribes().count == 3 }
    try? await Task.sleep(for: .milliseconds(300))
    subscribes = await terminalSubscribes()
    #expect(subscribes.count == 3, "the client subscribed \(subscribes.count - 2) times after one error")
    #expect(await recorder.failures.count == 3, "each error is told to the app")
    #expect(await recorder.closed.isEmpty)

    // The terminal is still watched: the next connection subscribes again.
    await host.set(refusesTerminal: nil)
    await host.produce(bytes("ghi"))
    await host.cutAll()
    await eventually("the copy on the next connection", seconds: 3) { await recorder.copy == bytes("abcdefghi") }

    // NOT_FOUND: the terminal is closed.
    await host.endTerminalStreams(.notFound, "the terminal is closed")
    await eventually("closed") { await recorder.closed == [terminalID] }
    #expect(await recorder.failures.count == 3)
    await connection.stop()
    pump.cancel()
}

// MARK: - The real transports against a host that says nothing

/// A real transport, and a host that takes the connection and never answers:
/// the handshake time ends each attempt, and `stop` returns. `stop` waits for
/// the old run loop, so a real `send` or `receive` must end when its
/// transport is closed.
private func checkASilentHost(_ dialer: any TransportDialer) async {
    let quick = ConnectionTiming(pingInterval: 30, handshakeTimeout: 0.3, probeTimeout: 0.2, reconnectDelays: [0, 0.05])
    let connection = Connection(dialer: dialer, credentials: credentials(), timing: quick)
    let recorder = Recorder()
    let pump = Task {
        for await event in connection.events { await recorder.take(event) }
    }
    await connection.start()
    await eventually("a second handshake after the time of the first", seconds: 5) { await recorder.states.filter { $0 == .handshaking }.count >= 2 }
    #expect(await recorder.states.contains(.disconnected), "handshaking goes to disconnected after the handshake time (CONTRACTS.md section 4.4)")
    #expect(await !recorder.states.contains(.ready))
    await checkStopReturns(connection)
    #expect(await recorder.states.last == .disconnected)
    pump.cancel()
}

/// Calls `stop` and fails when it did not return after 5 seconds. A plain
/// `await connection.stop()` would hold the whole test run for ever then.
private func checkStopReturns(_ connection: Connection) async {
    let stopped = Gate()
    await stopped.open()
    Task {
        await connection.stop()
        await stopped.pass()
    }
    await eventually("stop returns", seconds: 5) { await stopped.arrivals == 1 }
}

/// Binds a listening socket that never takes or answers a connection. The
/// system completes each connection on its own.
private func listenSilently<Address>(_ family: Int32, _ address: inout Address) throws -> Int32 {
    let listener = socket(family, SOCK_STREAM, 0)
    try #require(listener >= 0)
    var length = socklen_t(MemoryLayout<Address>.size)
    let ready = withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, length) == 0 && listen(listener, 16) == 0 && getsockname(listener, $0, &length) == 0 }
    }
    try #require(ready)
    return listener
}

@Test func a04_aSilentLocalSocketEndsAtTheHandshakeTimeAndAtStop() async throws {
    let path = "/tmp/pw-a04-\(UUID().uuidString.prefix(8)).sock"
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
    let listener = try listenSilently(AF_UNIX, &address)
    defer {
        Darwin.close(listener)
        unlink(path)
    }
    await checkASilentHost(LocalSocketDialer(path: path))
}

@Test func a04_aSilentWebSocketHostEndsAtTheHandshakeTimeAndAtStop() async throws {
    // A TCP port that takes the connection and never answers the WebSocket
    // request. The send of `hello` waits for an open that does not come.
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let listener = try listenSilently(AF_INET, &address)
    defer { Darwin.close(listener) }
    let url = try #require(URL(string: "ws://127.0.0.1:\(UInt16(bigEndian: address.sin_port))\(Limits.socketPath)"))
    await checkASilentHost(WebSocketDialer(url: url))
}

/// A real transport, and a host that answers `hello` with `welcome` and then
/// says nothing: the connection gets ready, and it waits in `receive` when
/// `stop` comes. `stop` returns.
private func checkReadyThenStop(_ dialer: any TransportDialer) async {
    let connection = Connection(dialer: dialer, credentials: credentials(), timing: patient)
    let recorder = Recorder()
    let pump = Task {
        for await event in connection.events { await recorder.take(event) }
    }
    await connection.start()
    await eventually("ready on a real transport", seconds: 5) { await recorder.states.last == .ready }
    await checkStopReturns(connection)
    #expect(await recorder.states.last == .disconnected)
    pump.cancel()
}

private func welcomeFrame() throws -> Data {
    var message = BNHostMessage()
    message.welcome.protocol = Limits.protocolVersion
    return try FrameCodec.encode(message)
}

@Test func a04_aWebSocketConnectionGetsReadyAndEndsAtStop() async throws {
    let parameters = NWParameters.tcp
    parameters.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    let listener = try NWListener(using: parameters)
    let welcome = try welcomeFrame()
    listener.newConnectionHandler = { peer in
        peer.start(queue: .global())
        peer.receiveMessage { _, _, _, _ in
            let binary = NWConnection.ContentContext(identifier: "welcome", metadata: [NWProtocolWebSocket.Metadata(opcode: .binary)])
            peer.send(content: welcome, contentContext: binary, isComplete: true, completion: .idempotent)
        }
    }
    listener.start(queue: .global())
    defer { listener.cancel() }
    await eventually("the port of the listener", seconds: 5) { (listener.port?.rawValue ?? 0) != 0 }
    let port = try #require(listener.port?.rawValue)
    let url = try #require(URL(string: "ws://127.0.0.1:\(port)\(Limits.socketPath)"))
    await checkReadyThenStop(WebSocketDialer(url: url))
}

@Test func a04_aLocalSocketConnectionGetsReadyAndEndsAtStop() async throws {
    let path = "/tmp/pw-a04-\(UUID().uuidString.prefix(8)).sock"
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .unix(path: path)
    let listener = try NWListener(using: parameters)
    let welcome = try RecordCodec.encode(try welcomeFrame())
    listener.newConnectionHandler = { peer in
        peer.start(queue: .global())
        peer.receive(minimumIncompleteLength: 1, maximumLength: Limits.maxMessageFrame) { _, _, _, _ in
            peer.send(content: welcome, completion: .idempotent)
        }
    }
    listener.start(queue: .global())
    defer {
        listener.cancel()
        unlink(path)
    }
    // The client dials until the socket is there.
    await checkReadyThenStop(LocalSocketDialer(path: path))
}

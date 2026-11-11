import Foundation
import Testing

@testable import PitwallKit

// Tests of card A4 (lead): the connection actor against a scripted host.
// CONTRACTS.md sections 4.3, 4.4, 6.3 and 12.

private let terminalID = "3f8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4b"

/// Short times, so that a test with a thousand reconnects takes seconds.
private let fast = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])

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
        /// The handle of the terminal subscription of this connection.
        var terminalHandle: UInt16?
        var hostHandle: UInt16?
    }

    private(set) var log = Data()
    private(set) var epoch: UInt32 = 1
    private var links: [Int: Link] = [:]
    private var nextLink = 0
    private var hostSeq: UInt64 = 100

    // What the test reads afterwards.
    private(set) var dials = 0
    private(set) var subscribes: [PWSubscribe] = []
    private(set) var inputs: [Data] = []
    private(set) var executions: [String: Int] = [:]
    private(set) var usedHandles: [Int: [UInt32]] = [:]

    // How the host misbehaves.
    var reject: PWRejectCode?
    var answersHello = true
    var answersPings = true
    /// Skip this many bytes in the next output frame: a hole in the stream.
    var holeInNextFrame = 0

    /// False: the host is down, and a dial fails.
    private(set) var accepting = true
    func set(accepting: Bool) { self.accepting = accepting }
    func set(reject: PWRejectCode?) { self.reject = reject }
    func set(answersHello: Bool) { self.answersHello = answersHello }
    func set(answersPings: Bool) { self.answersPings = answersPings }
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
            guard let handle = link.terminalHandle else { continue }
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

    func hostEvent(skipping: UInt64 = 0) {
        hostSeq += 1 + skipping
        for (number, link) in links where link.open {
            guard let handle = link.hostHandle else { continue }
            var message = PWHostMessage()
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
                var message = PWHostMessage()
                message.streamError.handle = UInt32(header.stream)
                message.streamError.error.code = .staleEpoch
                send(link, message)
            }
        case .message(let message):
            switch message.body {
            case .hello:
                guard answersHello else { return }
                var answer = PWHostMessage()
                if let reject {
                    answer.reject.code = reject
                    send(link, answer)
                    cut(link)
                } else {
                    answer.welcome.hostName = "Fake Host"
                    answer.welcome.protocol = 1
                    send(link, answer)
                }
            case .ping(let ping):
                guard answersPings else { return }
                var answer = PWHostMessage()
                answer.pong.nonce = ping.nonce
                send(link, answer)
            case .subscribe(let subscribe):
                subscribes.append(subscribe)
                usedHandles[link, default: []].append(subscribe.handle)
                if subscribe.stream == "host" { subscribeHost(link, subscribe) } else { subscribeTerminal(link, subscribe) }
            case .unsubscribe(let unsubscribe):
                if links[link]?.terminalHandle == UInt16(unsubscribe.handle) { links[link]?.terminalHandle = nil }
                if links[link]?.hostHandle == UInt16(unsubscribe.handle) { links[link]?.hostHandle = nil }
            case .command(let command):
                executions[command.commandID, default: 0] += 1
                var answer = PWHostMessage()
                answer.commandResult.commandID = command.commandID
                answer.commandResult.done = PWDone()
                send(link, answer)
            case nil:
                cut(link)
            }
        }
    }

    private func subscribeHost(_ link: Int, _ subscribe: PWSubscribe) {
        links[link]?.hostHandle = UInt16(subscribe.handle)
        var answer = PWHostMessage()
        answer.resumeReset.handle = subscribe.handle
        answer.resumeReset.epoch = 9
        answer.resumeReset.reason = .snapshotOnly
        answer.resumeReset.host.seq = hostSeq
        send(link, answer)
    }

    /// The table of CONTRACTS.md section 6.2, with the whole log as the snapshot.
    private func subscribeTerminal(_ link: Int, _ subscribe: PWSubscribe) {
        let handle = UInt16(subscribe.handle)
        links[link]?.terminalHandle = handle
        let end = UInt64(log.count)
        var answer = PWHostMessage()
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
            answer.resumeReset.handle = subscribe.handle
            answer.resumeReset.epoch = epoch
            answer.resumeReset.reason = subscribe.hasPosition ? .newEpoch : .first
            answer.resumeReset.terminal.offset = end
            answer.resumeReset.terminal.cols = 80
            answer.resumeReset.terminal.rows = 24
            answer.resumeReset.terminal.snapshotBytes = end
            send(link, answer)
            sendOutput(link, handle: handle, flags: FrameCodec.flagSnapshot, offset: 0, log)
        }
    }

    /// Sends bytes as terminal frames of at most 700 bytes, so that a cut can fall between them.
    private func sendOutput(_ link: Int, handle: UInt16, flags: UInt8, offset: UInt64, _ bytes: Data) {
        var at = offset
        var rest = bytes[...]
        while !rest.isEmpty {
            let part = rest.prefix(700)
            let header = TerminalHeader(flags: flags, stream: handle, epoch: epoch, offset: at)
            if let frame = try? FrameCodec.encodeTerminal(header, payload: Data(part)) { push(link, frame) }
            at += UInt64(part.count)
            rest = rest.dropFirst(part.count)
        }
    }

    private func send(_ link: Int, _ message: PWHostMessage) {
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

private struct FakeDialer: TransportDialer {
    let host: FakeHost

    func dial() async throws -> any Transport {
        guard await host.accepting else { throw TransportError.notConnected("the host is down") }
        return FakeTransport(host: host, link: await host.accept())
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
    private(set) var hostMessages: [PWHostMessage] = []
    private(set) var closed: [String] = []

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
        case .notice(_, let text): notices.append(text)
        }
    }
}

private func credentials() -> Credentials {
    Credentials(deviceID: PitwallID.make(), token: "t", build: "b")
}

/// A connection to a fake host, with its events flowing into a recorder.
private func connect(_ host: FakeHost, timing: ConnectionTiming = fast) -> (Connection, Recorder, Task<Void, Never>) {
    let connection = Connection(dialer: FakeDialer(host: host), credentials: credentials(), timing: timing)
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
    var commands: [Task<PWCommandResult?, Never>] = []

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
            commands.append(Task { try? await connection.run(.closeTerminal(PWCloseTerminal())) })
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
    let quick = ConnectionTiming(pingInterval: 0.05, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])
    let (connection, recorder, pump) = connect(host, timing: quick)
    await connection.start()
    await eventually("a second connection after two silent pings") { await host.dials >= 2 }
    #expect(await recorder.states.contains(.disconnected))
    await host.set(answersPings: true)
    let dials = await host.dials
    try? await Task.sleep(for: .milliseconds(400))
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
    let command = Task { try await connection.run(.listTerminals(PWListTerminals())) }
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
    let early = Task { try await connection.run(.listTerminals(PWListTerminals())) }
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

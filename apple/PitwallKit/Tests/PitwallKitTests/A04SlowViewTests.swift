import Foundation
import Testing

@testable import PitwallKit

// Tests of the rule "A slow view slows the socket" (CONTRACTS.md section 12):
// the connection stops reading its socket while too much terminal output
// waits for the app, and it loses nothing.

private let terminalID = "3f8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4b"

/// A host in memory with one terminal that prints a flood at the first
/// subscribe. Its "socket" is a queue: a frame leaves it only when the
/// client calls `receive`, so the test sees how much the client read.
private actor FloodHost {
    private var queue: [Data] = []
    private var waiter: CheckedContinuation<Data?, Never>?
    private var open = true
    private var flooded = false

    let flood: Data
    /// Connections that the client opened.
    private(set) var dials = 0
    /// Bytes of terminal output that the client took from the socket.
    private(set) var outputRead = 0
    private(set) var pings = 0

    init(flood: Data) {
        self.flood = flood
    }

    func accept() { dials += 1 }

    func next() async -> Data? {
        if !queue.isEmpty { return count(queue.removeFirst()) }
        guard open else { return nil }
        return await withCheckedContinuation { waiter = $0 }
    }

    private func count(_ frame: Data) -> Data {
        if case .output(_, let payload)? = try? FrameCodec.decodeFromHost(frame) { outputRead += payload.count }
        return frame
    }

    private func push(_ frame: Data) {
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: count(frame))
        } else {
            queue.append(frame)
        }
    }

    private func send(_ message: PWHostMessage) {
        if let frame = try? FrameCodec.encode(message) { push(frame) }
    }

    func close() {
        open = false
        waiter?.resume(returning: nil)
        waiter = nil
    }

    func received(_ frame: Data) throws {
        guard open else { throw TransportError.notConnected("closed") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var answer = PWHostMessage()
        switch message.body {
        case .hello:
            answer.welcome.hostName = "Flood Host"
            answer.welcome.protocol = 1
            send(answer)
        case .ping(let ping):
            pings += 1
            // As on a real socket: the pong waits behind the output.
            answer.pong.nonce = ping.nonce
            send(answer)
        case .subscribe(let subscribe) where subscribe.stream == "host":
            answer.resumeReset.handle = subscribe.handle
            answer.resumeReset.epoch = 9
            answer.resumeReset.reason = .snapshotOnly
            answer.resumeReset.host.seq = 1
            send(answer)
        case .subscribe(let subscribe):
            // The test has one connection and one subscribe. A second flood would hide a loss.
            guard !flooded else { return }
            flooded = true
            answer.resumeReset.handle = subscribe.handle
            answer.resumeReset.epoch = 1
            answer.resumeReset.reason = .first
            answer.resumeReset.terminal.cols = 80
            answer.resumeReset.terminal.rows = 24
            send(answer)
            var at = 0
            while at < flood.count {
                let part = flood.subdata(in: at..<min(at + Limits.maxTerminalPayload, flood.count))
                let header = TerminalHeader(flags: 0, stream: UInt16(subscribe.handle), epoch: 1, offset: UInt64(at))
                if let frame = try? FrameCodec.encodeTerminal(header, payload: part) { push(frame) }
                at += part.count
            }
        default:
            break
        }
    }
}

private struct FloodTransport: Transport {
    let host: FloodHost
    func send(_ frame: Data) async throws { try await host.received(frame) }
    func receive() async throws -> Data? { await host.next() }
    func close() async { await host.close() }
}

private struct FloodDialer: TransportDialer {
    let host: FloodHost
    func dial() async throws -> any Transport {
        await host.accept()
        return FloodTransport(host: host)
    }
}

/// Bytes with no pattern that repeats soon, so that a lost or a moved frame shows.
private func noise(_ count: Int) -> Data {
    var state: UInt64 = 0x9E37_79B9_7F4A_7C15
    var out = Data(capacity: count)
    for _ in 0..<count {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        out.append(UInt8(truncatingIfNeeded: state >> 33))
    }
    return out
}

private func eventually(_ what: String, seconds: Double = 20, _ condition: @Sendable () async -> Bool) async {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("not in \(seconds) seconds: \(what)")
}

/// What a view took, in order.
private actor Copy {
    private(set) var bytes = Data()
    func append(_ more: Data) { bytes.append(more) }
}

@Test func a04_aViewThatTakesNothingStopsTheReadOfTheSocketAndLosesNothing() async {
    let limit = Limits.clientOutputHeldBytes
    let host = FloodHost(flood: noise(3 * limit))
    // Pings and a probe fall into the pause: their pongs wait behind the flood.
    let timing = ConnectionTiming(pingInterval: 0.2, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])
    let connection = Connection(dialer: FloodDialer(host: host), credentials: Credentials(deviceID: PitwallID.make(), token: "t", build: "b"), timing: timing)
    await connection.watchTerminal(terminalID)
    await connection.start()

    // Nobody reads `events`: the view is busy.
    await eventually("the connection read up to the limit") { await host.outputRead > limit }
    await connection.probe()
    await eventually("four pings went out in the pause") { await host.pings >= 5 }
    let read = await host.outputRead
    #expect(read <= limit + Limits.maxTerminalPayload, "the connection read \(read) bytes that no view took: over the limit of \(limit) plus one frame")
    #expect(await host.dials == 1, "the connection took its own pause for a dead host")

    // The view comes back. It takes everything, in order.
    let copy = Copy()
    let pump = Task {
        for await event in connection.events {
            if case .terminalOutput(_, let bytes) = event {
                await copy.append(bytes)
            }
        }
    }
    let flood = host.flood
    await eventually("every byte of the flood arrived") { await copy.bytes.count >= flood.count }
    // Not the two values in the expectation: a failure would print megabytes.
    let whole = await copy.bytes == flood
    #expect(whole, "the bytes of the flood arrived whole and in order")
    #expect(await host.outputRead == flood.count)
    await connection.stop()
    pump.cancel()
}

@Test func a04_stopEndsAConnectionThatWaitsForItsView() async {
    let limit = Limits.clientOutputHeldBytes
    let host = FloodHost(flood: noise(2 * limit))
    let timing = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])
    let connection = Connection(dialer: FloodDialer(host: host), credentials: Credentials(deviceID: PitwallID.make(), token: "t", build: "b"), timing: timing)
    await connection.watchTerminal(terminalID)
    await connection.start()
    await eventually("the connection read up to the limit") { await host.outputRead > limit }
    try? await Task.sleep(for: .milliseconds(100))

    let stopped = Copy()
    let stop = Task {
        await connection.stop()
        await stopped.append(Data([1]))
    }
    await eventually("stop returned while the reader waited", seconds: 5) { await stopped.bytes.count == 1 }
    #expect(await host.outputRead <= limit + Limits.maxTerminalPayload, "nothing more was read after the stop")
    stop.cancel()
}

@Test func a04_theReadFollowsAViewThatTakesAPart() async {
    let limit = Limits.clientOutputHeldBytes
    let host = FloodHost(flood: noise(3 * limit))
    let timing = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])
    let connection = Connection(dialer: FloodDialer(host: host), credentials: Credentials(deviceID: PitwallID.make(), token: "t", build: "b"), timing: timing)
    await connection.watchTerminal(terminalID)
    await connection.start()
    await eventually("the connection read up to the limit") { await host.outputRead > limit }

    // The view takes one limit of bytes and then is busy again. It holds the
    // last event in its hands: those bytes are not taken yet.
    let copy = Copy()
    let pump = Task {
        for await event in connection.events {
            if case .terminalOutput(_, let bytes) = event {
                await copy.append(bytes)
                if await copy.bytes.count >= limit { return }
            }
        }
    }
    await pump.value
    let took = await copy.bytes.count
    try? await Task.sleep(for: .milliseconds(200))
    let read = await host.outputRead
    #expect(read > limit + Limits.maxTerminalPayload, "the read went on when the view took bytes")
    #expect(read <= took + limit + Limits.maxTerminalPayload, "the connection read \(read) bytes and the view took \(took): more than the limit of \(limit) plus one frame is held")
    let inOrder = await copy.bytes == host.flood.prefix(took)
    #expect(inOrder, "what the view took is the start of the flood")
    await connection.stop()
}

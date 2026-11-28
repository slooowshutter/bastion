import Foundation
import Testing

@testable import PitwallKit

// Part 20 (CONTRACTS-8.md 20.3): a `Connection` asks for probes in its
// `hello`, and answers each `speed_probe` at once with a `speed_echo` of the
// same ID and the bytes asked, never more than `SPEED_CHUNK_BYTES`.

private let fast = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])

/// A host in memory, protocol 2, with one link. It records the hello and the echoes.
private actor EchoHost {
    private var queue: [Data?] = []
    private var waiter: CheckedContinuation<Data?, Never>?
    private(set) var hellos: [PWHello] = []
    private(set) var echoes: [PWSpeedEcho] = []

    func next() async -> Data? {
        if !queue.isEmpty { return queue.removeFirst() }
        return await withCheckedContinuation { waiter = $0 }
    }

    func send(_ message: PWHostMessage) {
        guard let frame = try? FrameCodec.encode(message) else { return }
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: frame)
        } else {
            queue.append(frame)
        }
    }

    func received(_ frame: Data) {
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = PWHostMessage()
        switch message.body {
        case .hello(let hello):
            hellos.append(hello)
            reply.welcome.protocol = 2
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
        case .speedEcho(let echo):
            echoes.append(echo)
            return
        default:
            return
        }
        send(reply)
    }
}

private struct EchoDialer: TransportDialer {
    let host: EchoHost
    func dial() async throws -> any Transport { EchoTransport(host: host) }
}

private struct EchoTransport: Transport {
    let host: EchoHost
    func send(_ frame: Data) async throws { await host.received(frame) }
    func receive() async throws -> Data? { await host.next() }
    func close() async { await host.send(PWHostMessage()) }
}

private func probe(id: UInt32, answer: UInt32, fill: Int) -> PWHostMessage {
    var message = PWHostMessage()
    message.speedProbe.id = id
    message.speedProbe.answerBytes = answer
    message.speedProbe.fill = Data(count: fill)
    return message
}

@Test func a2001_aConnectionEchoesEachProbeAtOnce() async throws {
    let host = EchoHost()
    let connection = Connection(dialer: EchoDialer(host: host), credentials: Credentials(deviceID: "d", token: "t", build: "b"), timing: fast)
    await connection.start()
    let deadline = ContinuousClock.now + .seconds(10)
    while await connection.connectionVersion != 2 {
        guard ContinuousClock.now < deadline else { Issue.record("the connection is not ready"); return }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(await host.hellos.first?.echoes == true, "the hello asks for probes")

    // Down: a full chunk, nothing back. Up: nothing, a chunk back. A host that asks for more gets a chunk.
    await host.send(probe(id: 7, answer: 0, fill: Limits.speedChunkBytes))
    await host.send(probe(id: 8, answer: UInt32(Limits.speedChunkBytes), fill: 0))
    await host.send(probe(id: 9, answer: UInt32(Limits.speedChunkBytes * 4), fill: 0))
    while await host.echoes.count < 3 {
        guard ContinuousClock.now < deadline else { Issue.record("no echo of every probe"); return }
        try await Task.sleep(for: .milliseconds(5))
    }
    let echoes = await host.echoes.map { ($0.id, $0.fill.count) }
    #expect(echoes.map(\.0) == [7, 8, 9])
    #expect(echoes.map(\.1) == [0, Limits.speedChunkBytes, Limits.speedChunkBytes])
    // The connection still runs: a probe is no reason to start again.
    #expect(await connection.connectionVersion == 2)
    await connection.stop()
}

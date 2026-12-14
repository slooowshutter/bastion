import Foundation
import Testing
@testable import BastionKit

private actor A4070Host: TransportDialer, Transport {
    let identity = BastionID.make()
    let version: UInt32
    let inbox = AsyncStream<Data>.makeStream()
    private(set) var streams: [String] = []
    private(set) var closed: [UInt32] = []

    init(_ version: UInt32) { self.version = version }
    func dial() -> any Transport { self }
    func receive() async throws -> Data? {
        var next = inbox.stream.makeAsyncIterator()
        return await next.next()
    }
    func close() async { inbox.continuation.finish() }

    func send(_ bytes: Data) async throws {
        guard case .message(let packet) = try FrameCodec.decodeFromClient(bytes) else { return }
        var reply = BNHostMessage()
        switch packet.body {
        case .hello:
            reply.welcome.hostID = identity
            reply.welcome.protocol = version
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let sub) where sub.stream.hasPrefix("talk:"):
            streams.append(sub.stream)
            reply.resumeReset.handle = sub.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.talk.talkID = String(sub.stream.dropFirst("talk:".count))
            reply.resumeReset.talk.part = 1
        case .unsubscribe(let sub):
            closed.append(sub.handle)
            return
        default:
            return
        }
        inbox.continuation.yield(try FrameCodec.encode(reply))
    }
}

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a4070_onlyThePinnedCurrentConnectionCanOpenTheTalk(_ version: UInt32) async throws {
    let host = A4070Host(version)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    do {
        let generation = try await ready91(client)
        let id = BastionID.make()
        for (requested, stream, target) in [
            (id, generation - 1, host.identity),
            ("bad", generation, host.identity),
            (id, generation, BastionID.make()),
            (id, generation, "")
        ] {
            await #expect(throws: ConnectionError.self) {
                try await client.talk(requested, generation: stream, expectedHostID: target)
            }
        }
        let cancelled = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await client.talk(id, generation: generation, expectedHostID: host.identity)
        }
        cancelled.cancel()
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(await host.streams.isEmpty)
        if version == 1 {
            await #expect(throws: CommandError.self) {
                try await client.talk(id, generation: generation, expectedHostID: host.identity)
            }
            #expect(await host.streams.isEmpty)
        } else {
            let talk = try await client.talk(id, generation: generation, expectedHostID: host.identity)
            let deadline = ContinuousClock.now.advanced(by: .seconds(Limits.engineStopWait))
            while await host.streams.isEmpty && ContinuousClock.now < deadline { await Task.yield() }
            #expect(await host.streams == ["talk:" + id])
            talk.stop()
            while await host.closed.isEmpty && ContinuousClock.now < deadline { await Task.yield() }
            #expect(await host.closed.count == 1)
        }
    } catch {
        await client.stop()
        throw error
    }
    await client.stop()
}

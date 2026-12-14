import Foundation
import Testing
@testable import BastionKit

private struct A3568Dialer: TransportDialer {
    let host = Host()
    func dial() async throws -> any Transport { host }

    actor Host: Transport {
        private let replies = AsyncStream<Data>.makeStream()
        private var nonces: [UInt64] = []

        func send(_ frame: Data) async throws {
            guard case .message(let request) = try FrameCodec.decodeFromClient(frame) else { return }
            var answer = BNHostMessage()
            switch request.body {
            case .hello: answer.welcome.protocol = Limits.protocolVersion
            case .ping(let ping):
                nonces.append(ping.nonce)
                return
            case .command(let command):
                answer.commandResult.commandID = command.commandID
                answer.commandResult.done = BNDone()
            default: return
            }
            replies.continuation.yield(try FrameCodec.encode(answer))
        }

        func pong(at index: Int?) throws {
            var answer = BNHostMessage()
            if let index {
                try #require(nonces.indices.contains(index))
                answer.pong.nonce = nonces[index]
            } else {
                answer.pong.nonce = 0
            }
            replies.continuation.yield(try FrameCodec.encode(answer))
        }

        func receive() async throws -> Data? {
            var iterator = replies.stream.makeAsyncIterator()
            return await iterator.next()
        }

        func close() async { replies.continuation.finish() }
    }
}

@Test func a3568_onlyTheLatestMatchingProbeReportsTimeAndStoppingClearsIt() async throws {
    let dialer = A3568Dialer()
    let client = Connection(dialer: dialer, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    // The response to this command follows all earlier frames on both ends.
    func sync() async throws { _ = try await client.run(.listTerminals(BNListTerminals())) }

    await client.start()
    for await event in client.events {
        if case .state(.ready) = event { break }
    }
    #expect(client.roundTripMilliseconds == nil)
    await client.probe()
    await client.probe()
    try await sync()
    try await dialer.host.pong(at: nil)
    try await dialer.host.pong(at: 0)
    try await sync()
    #expect(client.roundTripMilliseconds == nil)
    try await dialer.host.pong(at: 1)
    try await sync()
    let ms = try #require(client.roundTripMilliseconds)
    #expect(ms >= 0)
    try await dialer.host.pong(at: 1)
    try await sync()
    #expect(client.roundTripMilliseconds == ms)
    await client.probe()
    await client.probe()
    try await sync()
    #expect(client.roundTripMilliseconds == nil)
    try await dialer.host.pong(at: 3)
    try await sync()
    #expect(client.roundTripMilliseconds != nil)
    await client.stop()
    #expect(client.roundTripMilliseconds == nil)
}

import Foundation
import Testing
@testable import BastionKit

private actor ReceiptHost84: TransportDialer {
    let id = BastionID.make()
    let ask = BastionID.make()
    private(set) var requests = Set<String>()

    func dial() -> any Transport { Wire(host: self) }

    private func answer(_ id: String) -> Int {
        if !requests.insert(id).inserted { Issue.record("Replayed receipt request") }
        return requests.count
    }

    private struct Wire: Transport {
        let host: ReceiptHost84
        let inbound = AsyncStream<Data>.makeStream()

        func receive() async -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }

        func close() async { inbound.continuation.finish() }

        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var reply = BNHostMessage()
            switch packet.body {
            case .hello:
                reply.welcome.protocol = Limits.protocolVersion
                reply.welcome.hostID = host.id
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                guard case .listAsks = command.body else {
                    Issue.record("Unexpected command")
                    inbound.continuation.finish()
                    return
                }
                reply.commandResult.commandID = command.commandID
                switch await host.answer(command.commandID) {
                case 1:
                    inbound.continuation.finish()
                    return
                case 2:
                    reply.commandResult.error.code = .notFound
                    reply.commandResult.error.message = "Private diagnostic"
                case 3: reply.commandResult.done = BNDone()
                case 4: reply.commandResult.asks.asks = Array(repeating: BNAsk(), count: Limits.asksListMax + 1)
                default:
                    var ask = BNAsk()
                    ask.askID = host.ask
                    ask.state = "started"
                    reply.commandResult.asks.asks = [ask]
                }
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test func a3984_onlyAsksForTheTappedReceiptOnTheOriginalConnection() async throws {
    let host = ReceiptHost84()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.listAsks(generation: generation, expectedHostID: BastionID.make())
    }
    #expect(await host.requests.isEmpty)
    await #expect(throws: ConnectionError.stopped) {
        try await client.listAsks(generation: generation, expectedHostID: host.id)
    }
    let fresh = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.listAsks(generation: generation, expectedHostID: host.id)
    }
    #expect(await host.requests.count == 1)
    do {
        _ = try await client.listAsks(generation: fresh, expectedHostID: host.id)
        Issue.record("Refusal reported as success")
    } catch let error as CommandError {
        #expect(error.code == .notFound && !error.message.contains("Private diagnostic"))
    }
    for _ in 0..<2 {
        await #expect(throws: CommandError.self) {
            try await client.listAsks(generation: fresh, expectedHostID: host.id)
        }
    }
    let asks = try await client.listAsks(generation: fresh, expectedHostID: host.id)
    #expect(asks.map(\.askID) == [host.ask])
    #expect(asks.first?.state == "started")
    #expect(await host.requests.count == 5)
}

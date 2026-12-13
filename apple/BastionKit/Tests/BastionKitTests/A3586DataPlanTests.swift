@testable import BastionKit
import Foundation
import Testing

private actor A3586PlanHost: TransportDialer {
    private(set) var runs: [String] = []

    func dial() -> any Transport { Wire(host: self) }

    private func received(_ query: BNRunDataQuery) -> Bool {
        runs.append(query.runID)
        return runs.count > 1
    }

    private struct Wire: Transport {
        let host: A3586PlanHost
        let inbound = AsyncStream<Data>.makeStream()

        func receive() async -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }

        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var answer = BNHostMessage()
            switch packet.body {
            case .hello: answer.welcome.protocol = Limits.protocolVersion
            case .ping(let ping): answer.pong.nonce = ping.nonce
            case .command(let command):
                guard case .runDataQuery(let query)? = command.body else { return }
                guard await host.received(query) else {
                    inbound.continuation.finish()
                    return
                }
                answer.commandResult.commandID = command.commandID
                answer.commandResult.dataResult.tag = "EXPLAIN 3"
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(answer))
        }

        func close() { inbound.continuation.finish() }
    }
}

@Test func a3586_aConfirmedReadDoesNotReplayOrCrossAReconnect() async throws {
    let host = A3586PlanHost()
    let link = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await link.start()
    func ready() async throws -> Int {
        for await event in link.events { if case .state(.ready) = event { break } }
        return try #require(await link.chatActionGeneration)
    }
    do {
        let generation = try await ready()
        let first = BNRunDataQuery.with { $0.runID = BastionID.make(); $0.sql = "EXPLAIN (ANALYZE) SELECT 1" }
        await #expect(throws: ConnectionError.self) { try await link.runDataQuery(first, generation: generation) }
        let fresh = try await ready()
        try #require(fresh != generation)
        let second = BNRunDataQuery.with { $0.runID = BastionID.make(); $0.sql = first.sql }
        await #expect(throws: ConnectionError.self) { try await link.runDataQuery(second, generation: generation) }
        let result = try await link.runDataQuery(second, generation: fresh)
        #expect(result.tag == "EXPLAIN 3")
        #expect(await host.runs == [first.runID, second.runID])
    } catch {
        await link.stop()
        throw error
    }
    await link.stop()
}

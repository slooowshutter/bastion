import Foundation
import Testing
@testable import BastionKit

private actor HistoryHost04: TransportDialer {
    let pages: [[UInt64]]
    private(set) var requests: [BNLimitHistory] = []

    init(_ pages: [[UInt64]]) { self.pages = pages }

    func dial() -> any Transport { Wire(host: self) }

    private func answer(_ request: BNLimitHistory) -> BNLimitSamples {
        let index = requests.count
        requests.append(request)
        guard index < pages.count else {
            Issue.record("Extra page requested")
            return BNLimitSamples()
        }
        var result = BNLimitSamples()
        result.samples = pages[index].map { time in .with { $0.tsMs = time } }
        result.cut = index + 1 < pages.count
        return result
    }

    private struct Wire: Transport {
        let host: HistoryHost04
        let inbound = AsyncStream<Data>.makeStream()

        func receive() async throws -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }

        func close() async { inbound.continuation.finish() }

        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var answer = BNHostMessage()
            switch packet.body {
            case .hello: answer.welcome.protocol = Limits.protocolVersion
            case .ping(let ping): answer.pong.nonce = ping.nonce
            case .command(let command):
                guard case .limitHistory(let history) = command.body else {
                    Issue.record("Unexpected command")
                    inbound.continuation.finish()
                    return
                }
                answer.commandResult.commandID = command.commandID
                answer.commandResult.limitSamples = await host.answer(history)
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(answer))
        }
    }

    func start() async throws -> Connection {
        let client = Connection(dialer: self, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
        await client.start()
        _ = try await ready91(client)
        return client
    }
}

@Test func a3604_onlyACompleteTimestampAdvancesTheRange() async throws {
    for budget in 1...2 {
        let host = HistoryHost04([[10, 10, 12, 12], [13, 19]])
        let client = try await host.start()
        let result = try await client.limitHistory(fromMs: 10, toMs: 20, bucketMs: 2, pages: budget)
        await client.stop()
        #expect(result.cut == (budget == 1))
        let expected: [UInt64] = budget == 1 ? [10, 10, 12, 12] : [10, 10, 12, 12, 13, 19]
        #expect(result.samples.map(\.tsMs) == expected)
        let asked = await host.requests
        #expect(asked.map(\.fromMs) == (budget == 1 ? [10] : [10, 13]))
        #expect(asked.allSatisfy { $0.toMs == 20 && $0.bucketMs == 2 })
    }
}

@Test func a3604_malformedPagesNeverSendAWrappedOrInvalidCursor() async throws {
    let badPages: [[[UInt64]]] = [
        [[.max], [14]], [[], [14]], [[8], [14]], [[20], [21]], [[19], [21]],
        [[14, 12], [16]], [[12], [12]], [[12], [11], [14]], [[12], [20]]
    ]
    for pages in badPages {
        let host = HistoryHost04(pages)
        let client = try await host.start()
        await #expect(throws: CommandError.self) {
            _ = try await client.limitHistory(fromMs: 10, toMs: 20)
        }
        await client.stop()
        let asked = await host.requests
        #expect(asked.map(\.fromMs) == (pages.first == [12] ? [10, 13] : [10]))
    }
}

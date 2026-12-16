import Foundation
import Testing
@testable import BastionKit

private func toolRows99() -> BNUsageReport {
    .with {
        $0.rows = [
            .with { $0.keys = ["agent"]; $0.calls = 3; $0.failures = 1; $0.durationMs = 8 },
            .with { $0.keys = ["mcp"]; $0.calls = 2; $0.outputBytes = 100 }
        ]
    }
}

@Test func a4299_onlyCompleteToolSourceTotalsAreAccepted() {
    #expect(SpendFooter.callCount(BNUsageReport()) == 0)
    #expect(SpendFooter.callCount(toolRows99()) == 5)
    let invalid: [(inout BNUsageReport) -> Void] = [
        { $0.cut = true }, { $0.priceCoverage = [.init()] }, { $0.workspaceModels = [.init()] },
        { $0.rows[1].keys = ["agent"] }, { $0.rows[0].keys = [" "] }, { $0.rows[0].keys = ["a", "b"] },
        { $0.rows[0].turns = 1 }, { $0.rows[0].calls = 0 }, { $0.rows[0].failures = 4 },
        { $0.rows[1].calls = .max }, { $0.rows[0].tsMs = 1 }, { $0.rows[0].turnID = "turn" },
        { $0.rows[0].inputNew.value = 1 }, { $0.rows[0].costReportedUsd = 1 }
    ]
    for change in invalid {
        var report = toolRows99()
        change(&report)
        #expect(SpendFooter.callCount(report) == nil)
    }
}

@MainActor @Test func a4299_tokensAndAnExplicitRetryStaySeparateFromRetiredRequests() async throws {
    var report = BNUsageReport()
    #expect(SpendFooter.tokenText(try #require(WorkspaceBreakdown(report))) == "Token count unavailable")
    report.rows = [.with { $0.keys = ["workspace"]; $0.turns = 1; $0.inputNew = .with { $0.reported = 1; $0.value = 7 } }]
    #expect(SpendFooter.tokenText(try #require(WorkspaceBreakdown(report))) == "7 tokens reported · Incomplete")
    let reader = SpendCallReader()
    let started = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    reader.start {
        started.continuation.finish()
        for await _ in release.stream {}
        return 12
    }
    for await _ in started.stream {}
    let first = reader.task
    #expect(reader.phase == .loading)
    reader.start { Issue.record("Duplicate read"); return 0 }
    reader.close()
    reader.start { throw ConnectionError.stopped }
    await reader.task?.value
    #expect(reader.phase == .failed)
    reader.start { 5 }
    await reader.task?.value
    release.continuation.finish()
    await first?.value
    #expect(reader.phase == .ready(5))
}

private actor Calls99: TransportDialer, Transport {
    let host = BastionID.make()
    let inbox = AsyncStream<Data>.makeStream()
    private(set) var queries: [BNUsageQuery] = []
    func dial() -> any Transport { self }
    func close() { inbox.continuation.finish() }
    func receive() async -> Data? {
        var next = inbox.stream.makeAsyncIterator()
        return await next.next()
    }

    func send(_ frame: Data) throws {
        guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else {
            Issue.record("Unexpected transport message")
            inbox.continuation.finish()
            return
        }
        var result = BNHostMessage()
        switch packet.body {
        case .hello:
            result.welcome.protocol = Limits.protocolVersion
            result.welcome.hostID = host
        case .ping(let ping): result.pong.nonce = ping.nonce
        case .command(let command):
            guard case .usageQuery(let query) = command.body else {
                Issue.record("Unexpected command")
                inbox.continuation.finish()
                return
            }
            queries.append(query)
            result.commandResult.commandID = command.commandID
            result.commandResult.usageReport = toolRows99()
        default: return
        }
        inbox.continuation.yield(try FrameCodec.encode(result))
    }
}

@Test func a4299_readIsLimitedToOneVerifiedHostGenerationAndTheSelectedInterval() async throws {
    let wire = Calls99()
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    func read(_ host: String, _ visit: Int) async throws -> UInt64 {
        try await client.spendToolCalls(interval: 100..<353, offsetMinutes: -180, generation: visit, expectedHostID: host)
    }
    await #expect(throws: ConnectionError.stopped) { try await read("other", generation) }
    await #expect(throws: ConnectionError.stopped) { try await read(wire.host, generation + 1) }
    let count = try await read(wire.host, generation)
    #expect(count == 5)
    let queries = await wire.queries
    #expect(queries.count == 1)
    let query = try #require(queries.first)
    #expect(query.groupBy == [.source] && query.filter.isEmpty)
    #expect(query.fromMs == 100 && query.toMs == 353 && query.utcOffsetMinutes == -180)
}

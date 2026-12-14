import Foundation
import Testing
@testable import BastionKit

private struct Facts98: Sendable {
    let host = BastionID.make()
    let workspace = BastionID.make()
    let chat = BastionID.make()
    let start: UInt64 = 1_790_000_000_000
    let end: UInt64 = 1_800_000_000_000

    func row(_ time: UInt64, chatID: String? = nil) -> BNUsageRow {
        var row = BNUsageRow()
        row.chatID = chatID ?? chat
        row.turnID = "auto-" + BastionID.make()
        row.keys = [workspace, row.chatID + "/" + row.turnID]
        row.turns = 1
        row.tsMs = time
        row.durationMs = 5_000
        row.costReportedUsd = 0.125
        row.output.value = 42
        row.output.reported = 1
        return row
    }

    func report(_ rows: [BNUsageRow], cut: Bool = false) -> WorkspaceTurnReport? {
        var response = BNUsageReport()
        response.rows = rows
        response.cut = cut
        return WorkspaceTurnReport(response, hostID: host, workspaceID: workspace, fromMs: start, toMs: end)
    }
}

@Test func a3698_elapsedTimeIsReportedPerTurnWithLocalDaysEvenAcrossTheAutumnClockChange() throws {
    let f = Facts98()
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
    let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 25)))
    let span = try #require(calendar.dateInterval(of: .day, for: day))
    #expect(span.duration == 25 * 3_600)
    let first = UInt64(span.start.timeIntervalSince1970 * 1_000)
    let next = UInt64(span.end.timeIntervalSince1970 * 1_000)
    var unknown = f.row(next - 1)
    unknown.durationMs = 0
    unknown.costReportedUsd = 0
    unknown.clearOutput()
    let report = try #require(f.report([f.row(first), unknown, f.row(next, chatID: BastionID.make())]))
    #expect(report.total.turns == 3 && report.total.chats == 2)
    let figures = try #require(report.figures(on: day, calendar: calendar))
    #expect(figures.chats == 1 && figures.turns == 2)
    #expect(figures.durationPartial && figures.durationMs == 5_000)
    #expect(figures.costPartial && figures.costUSD == 0.125)
    #expect(figures.tokensPartial && figures.tokens == 42)
    #expect(report.figures(on: span.end, calendar: calendar)?.turns == 1)
    #expect(f.report([])?.total.costUSD == nil)
}

@Test func a3698_an_incomplete_or_inconsistent_report_never_gives_a_total() {
    let f = Facts98()
    let row = f.row(f.start)
    #expect(f.report([row]) != nil)
    #expect(f.report([row], cut: true) == nil)
    #expect(f.report([row, row]) == nil)
    #expect(f.report([f.row(f.end)]) == nil)
    for change: (inout BNUsageRow) -> Void in [
        { $0.keys[0] = BastionID.make() }, { $0.turnID += "x" }, { $0.turns = 2 },
        { $0.durationMs = UInt64.max }, { $0.costReportedUsd = .nan }, { $0.costReportedUsd = -1 },
        { $0.output.reported = 0 }, { $0.inputNew.value = UInt64.max; $0.inputNew.reported = 1 }
    ] {
        var bad = row
        change(&bad)
        #expect(f.report([bad]) == nil)
    }
    var large = f.row(f.start)
    large.output.value = UInt64.max
    #expect(f.report([row, large]) == nil)
}

private actor ReadHost98: TransportDialer {
    let facts = Facts98()
    let version: UInt32
    private(set) var queries = [BNUsageQuery]()
    init(_ version: UInt32) { self.version = version }
    func dial() -> any Transport { Wire(host: self) }
    private func answer(_ query: BNUsageQuery) -> BNCommandResult {
        queries.append(query)
        var reply = BNCommandResult()
        switch queries.count {
        case 1:
            reply.error.code = .invalidArgument
            reply.error.message = "Private error"
        case 2:
            reply.usageReport.cut = true
        default:
            reply.usageReport.rows = [facts.row(facts.start)]
        }
        return reply
    }

    private struct Wire: Transport {
        let host: ReadHost98
        let inbound = AsyncStream<Data>.makeStream()
        func receive() async throws -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }
        func close() async { inbound.continuation.finish() }
        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var reply = BNHostMessage()
            switch packet.body {
            case .hello:
                reply.welcome.protocol = host.version
                reply.welcome.hostID = host.facts.host
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                guard case .usageQuery(let query) = command.body else {
                    Issue.record("Only one workspace can be queried")
                    inbound.continuation.finish()
                    return
                }
                reply.commandResult = await host.answer(query)
                reply.commandResult.commandID = command.commandID
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a3698_onlyOneWorkspaceOnTheOriginalHostIsQueried(_ version: UInt32) async throws {
    let host = ReadHost98(version)
    let f = host.facts
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    func read(_ id: String, _ epoch: Int) async throws -> WorkspaceTurnReport {
        try await client.workspaceTurns(workspaceID: f.workspace, fromMs: f.start, toMs: f.end,
                                        generation: epoch, expectedHostID: id)
    }
    await #expect(throws: ConnectionError.stopped) { try await read("other", generation) }
    await #expect(throws: ConnectionError.stopped) { try await read(f.host, generation - 1) }
    #expect(await host.queries.isEmpty)
    await #expect(throws: CommandError.self) { try await read(f.host, generation) }
    if version == 1 {
        #expect(await host.queries.isEmpty)
        return
    }
    await #expect(throws: CommandError.self) { try await read(f.host, generation) }
    let report = try await read(f.host, generation)
    #expect(report.total.turns == 1 && report.hostID == f.host && report.workspaceID == f.workspace)
    let queries = await host.queries
    #expect(queries.count == 3)
    for query in queries {
        #expect(query.groupBy == [.workspace, .turn])
        #expect(query.filter.count == 1 && query.filter.first?.key == .workspace)
        #expect(query.filter.first?.values == [f.workspace])
        #expect(query.fromMs == f.start && query.toMs == f.end)
    }
}

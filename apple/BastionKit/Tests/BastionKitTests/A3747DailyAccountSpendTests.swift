import Foundation
import Testing
@testable import BastionKit

private struct DailyFixture: Sendable {
    let owner = BastionID.make()
    var work = WorkState()

    init() {
        var org = BNOrganization()
        org.organizationID = owner
        org.createdMs = 1
        org.name = "Workshop"
        org.accounts = ["Team", "Personal"].map { name in
            .with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = name }
        }
        work.organizations = [org]
        work.agents = ["cli", "other-cli"].map { name in .with { $0.agentID = name; $0.kind = .claude } }
    }

    func request() throws -> DailyAccountSpend.Request {
        let zone = try #require(TimeZone(identifier: "Europe/Paris"))
        let format = ISO8601DateFormatter()
        func ms(_ s: String) throws -> UInt64 {
            let time = try #require(format.date(from: s))
            return try #require(UInt64(exactly: time.timeIntervalSince1970 * 1000))
        }
        let interval = try ms("2026-03-27T22:00:00Z")..<ms("2026-03-29T22:00:00Z")
        return try #require(DailyAccountSpend.Request(interval: interval, timeZone: zone, work: work))
    }

    func row(_ day: String, _ cost: Double, agent: String = "cli", account: String = "Team") -> BNUsageRow {
        .with { $0.keys = [day, owner, agent, account]; $0.turns = 1; $0.costReportedUsd = cost }
    }
}

@Test func a3747_daysUseTheQueryOffsetAcrossTheSpringClockChangeAndGroupCustomAgents() throws {
    let f = DailyFixture()
    let request = try f.request()
    let input = BNUsageReport.with {
        $0.rows = [
            f.row("2026-03-29", 1.25), f.row("2026-03-28", 2),
            f.row("2026-03-29", 0.25, agent: "other-cli"),
            f.row("2026-03-29", 0.75, account: "Personal")
        ]
    }
    let report = try #require(DailyAccountSpend(input, request: request))
    #expect(report.offsetMinutes == 120)
    #expect(report.days.map(\.key) == ["2026-03-28", "2026-03-29"])
    #expect(report.days.map(\.totalUSD) == [2, 2.25])
    #expect(report.accounts == ["Workshop · Claude Code · Personal", "Workshop · Claude Code · Team"])
    #expect(report.days.last?.parts.map(\.usd) == [0.75, 1.5])
    #expect(report.totalUSD == 4.25)
    #expect(DailyAccountSpend(BNUsageReport(), request: request)?.days.isEmpty == true)
}

@Test func a3747_noGuessesForUnknownMixedOrAmbiguousAccountNames() throws {
    var f = DailyFixture()
    let original = try f.request()
    let valid = f.row("2026-03-29", 1)
    var other = valid
    other.keys[1] = BastionID.make()
    let mixed = BNUsageReport.with {
        $0.rows = [valid, other, f.row("2026-03-29", 2, agent: "removed"),
                   f.row("2026-03-29", 3, account: "team"), f.row("2026-03-29", 1, account: "private-name")]
    }
    let report = try #require(DailyAccountSpend(mixed, request: original))
    #expect(report.accounts == ["Other", "Workshop · Claude Code · Team"])
    #expect(report.days.first?.parts.map(\.usd) == [7, 1])
    f.work.organizations[0].accounts[0].accountID = BastionID.make()
    let changed = try f.request()
    #expect(changed != original)
    f.work.organizations[0].accounts[1].name = "team"
    let ambiguous = try f.request()
    #expect(DailyAccountSpend(mixed, request: ambiguous)?.accounts == ["Other"])
    f.work.organizations[0].accounts[1].name = "Café"
    let before = try f.request()
    f.work.organizations[0].accounts[1].name = "Cafe\u{301}"
    let after = try f.request()
    #expect(before != after)
}

@Test func a3747_incompleteInvalidOrOutsideDaysNeverReceiveATotal() throws {
    let f = DailyFixture()
    let request = try f.request()
    let valid = f.row("2026-03-28", 1)
    var malformed = valid
    malformed.keys.removeLast()
    var noTurns = valid
    noTurns.turns = 0
    for rows in [[valid, valid], [malformed], [noTurns],
                 [f.row("2026-03-30", 1)], [f.row("2026-03-27", 1)],
                 [f.row("2026-02-29", 1)], [f.row("2026-3-29", 1)],
                 [f.row("2026-03-29", -.infinity)], [f.row("2026-03-28", -1)],
                 [f.row("2026-03-28", .nan)], [f.row("2026-03-28", .infinity)],
                 [f.row("2026-03-28", .greatestFiniteMagnitude), f.row("2026-03-29", .greatestFiniteMagnitude)]] {
        #expect(DailyAccountSpend(.with { $0.rows = rows }, request: request) == nil)
    }
    #expect(DailyAccountSpend(.with { $0.rows = [valid]; $0.cut = true }, request: request) == nil)
}

private actor DailyHost: TransportDialer {
    let id = BastionID.make()
    private(set) var queries = [BNUsageQuery]()
    func dial() -> any Transport { Wire(host: self) }
    private func record(_ query: BNUsageQuery) -> Int {
        queries.append(query)
        return queries.count
    }

    private struct Wire: Transport {
        let host: DailyHost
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
                reply.welcome.protocol = Limits.protocolVersion
                reply.welcome.hostID = host.id
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                guard case .usageQuery(let query) = command.body else {
                    Issue.record("Only a usage query is expected")
                    inbound.continuation.finish()
                    return
                }
                reply.commandResult.commandID = command.commandID
                switch await host.record(query) {
                case 1: reply.commandResult.usageReport.cut = true
                case 2: reply.commandResult.usageReport.rows = [DailyFixture().row("2026-03-29", 1.25)]
                default:
                    inbound.continuation.finish()
                    return
                }
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test func a3747_onlyOneReadOnTheConfirmedConnectionPerRequest() async throws {
    let host = DailyHost()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let request = try DailyFixture().request()
    func read(_ id: String, _ epoch: Int) async throws -> DailyAccountSpend {
        try await client.dailyAccountSpend(request, generation: epoch, expectedHostID: id)
    }
    await #expect(throws: ConnectionError.stopped) { try await read("other", generation) }
    await #expect(throws: ConnectionError.stopped) { try await read(host.id, generation - 1) }
    #expect(await host.queries.isEmpty)
    await #expect(throws: CommandError.self) { try await read(host.id, generation) }
    let report = try await read(host.id, generation)
    #expect(report.totalUSD == 1.25)
    await #expect(throws: ConnectionError.stopped) { try await read(host.id, generation) }
    let current = try await ready91(client)
    #expect(current != generation)
    let queries = await host.queries
    #expect(queries.count == 3)
    for query in queries {
        #expect(query.groupBy == [.day, .organization, .agent, .account])
        #expect(query.filter.isEmpty)
        #expect(query.utcOffsetMinutes == 120)
        #expect(query.fromMs == request.interval.lowerBound && query.toMs == request.interval.upperBound)
    }
}

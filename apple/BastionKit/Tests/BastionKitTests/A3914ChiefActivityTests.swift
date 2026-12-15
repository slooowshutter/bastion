import Foundation
import Testing
@testable import BastionKit

private actor ChiefHost14: TransportDialer, Transport {
    let host = BastionID.make()
    let workspace = BastionID.make()
    private let incoming = AsyncStream<Data>.makeStream()
    private var rows = [BNUsageRow]()
    private(set) var queries = [BNUsageQuery]()

    func set(_ rows: [BNUsageRow]) { self.rows = rows }
    func dial() -> any Transport { self }
    func close() { incoming.continuation.finish() }

    func receive() async -> Data? {
        var reader = incoming.stream.makeAsyncIterator()
        return await reader.next()
    }

    func send(_ frame: Data) throws {
        guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch packet.body {
        case .hello:
            reply.welcome.protocol = Limits.protocolVersion
            reply.welcome.hostID = host
        case .ping(let ping): reply.pong.nonce = ping.nonce
        case .command(let command):
            reply.commandResult.commandID = command.commandID
            guard case .usageQuery(let query) = command.body else {
                Issue.record("Only workspace usage should be requested")
                throw ConnectionError.stopped
            }
            queries.append(query)
            var report = BNUsageReport()
            report.rows = rows
            reply.commandResult.usageReport = report
        default: return
        }
        incoming.continuation.yield(try FrameCodec.encode(reply))
    }

    nonisolated func turn(_ end: UInt64, time: UInt64 = 0, cost: Double = 0) -> BNUsageRow {
        var row = BNUsageRow()
        row.chatID = BastionID.make()
        row.turnID = "turn"
        row.keys = [workspace, row.chatID + "/" + row.turnID]
        row.turns = 1
        row.tsMs = end
        row.durationMs = time
        row.costReportedUsd = cost
        return row
    }
}

@Test func a3914_oneChiefOnTheCurrentMacAndTheLongLocalDay() async throws {
    let host = ChiefHost14()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 23)))
    let day = try #require(calendar.dateInterval(of: .day, for: now))
    #expect(day.duration == 25 * 3_600)
    let start = UInt64(day.start.timeIntervalSince1970 * 1_000)
    let end = UInt64(now.timeIntervalSince1970 * 1_000)
    let created = start - 60_000
    func read(hostID: String, epoch: Int) async throws -> ChiefActivity {
        try await ChiefActivity.read(on: client, workspaceID: host.workspace, createdMs: created, generation: epoch,
                                     expectedHostID: hostID, now: now, calendar: calendar)
    }
    await #expect(throws: ConnectionError.stopped) { try await read(hostID: BastionID.make(), epoch: generation) }
    await #expect(throws: ConnectionError.stopped) { try await read(hostID: host.host, epoch: generation - 1) }
    #expect(await host.queries.isEmpty)
    await host.set([host.turn(start, time: 31_000, cost: 1), host.turn(start, time: 31_000, cost: 0.25)])
    let result = try await read(hostID: host.host, epoch: generation)
    #expect(result.summary == "2 recorded turns · Agent time 1m 2s · Reported cost $1.25")
    #expect(result.hostID == host.host && result.workspaceID == host.workspace)
    #expect(result.generation == generation && result.createdMs == created)
    #expect(result.fromMs == start && result.toMs == end)
    let queries = await host.queries
    let query = try #require(queries.first)
    #expect(queries.count == 1 && query.fromMs == start && query.toMs == end)
    #expect(query.groupBy == [.workspace, .turn] && query.filter.count == 1)
    #expect(query.filter.first?.key == .workspace && query.filter.first?.values == [host.workspace])
    #expect(result.isCurrent(now: now, calendar: calendar))
    #expect(result.isCurrent(now: day.end.addingTimeInterval(-1), calendar: calendar))
    #expect(!result.isCurrent(now: day.end, calendar: calendar))
    #expect(!result.isCurrent(now: now.addingTimeInterval(-0.0001), calendar: calendar))
    var changed = calendar
    changed.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
    #expect(!result.isCurrent(now: now, calendar: changed))
}

@Test func a3914_missingAndPartiallyReportedTimeAndCostStaySeparate() async throws {
    let host = ChiefHost14()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 8, day: 1, hour: 12)))
    let end = UInt64(now.timeIntervalSince1970 * 1_000)
    let created = end - 120_000
    func read(_ rows: [BNUsageRow]) async throws -> String {
        await host.set(rows)
        let result = try await ChiefActivity.read(on: client, workspaceID: host.workspace, createdMs: created,
                                                  generation: generation, expectedHostID: host.host, now: now, calendar: calendar)
        return result.summary
    }
    let untimed = host.turn(end - 1, cost: 0.125)
    let unpriced = host.turn(end - 1, time: 357)
    #expect(try await read([]) == "No turns reported today.")
    #expect(try await read([host.turn(created)]) == "1 recorded turn · Agent time not reported · Cost not reported")
    #expect(try await read([unpriced]) == "1 recorded turn · Agent time 357 ms · Cost not reported")
    #expect(try await read([untimed, unpriced]) ==
            "2 recorded turns · Agent time 357 ms (partial) · Reported cost \(WorkspaceSpend.dollars(0.125)) (partial)")
    let both = host.turn(end - 1, time: 643, cost: 0.5)
    #expect(try await read([unpriced, both]) == "2 recorded turns · Agent time 1s · Reported cost $0.50 (partial)")
    await #expect(throws: CommandError.self) { try await read([host.turn(created - 1)]) }
    await #expect(throws: CommandError.self) { try await read([host.turn(created, time: 1)]) }
    await #expect(throws: CommandError.self) { try await read([host.turn(end)]) }
    await #expect(throws: CommandError.self) { try await read([untimed, untimed]) }
    let queries = await host.queries
    #expect(queries.count == 9)
    #expect(queries.allSatisfy { $0.fromMs == created && $0.toMs == end })
}

@Test func a3914_invalidBoundsNeverReadTheWorkspace() async throws {
    let host = ChiefHost14()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 5, day: 3, hour: 13)))
    let end = UInt64(now.timeIntervalSince1970 * 1_000)
    func read(_ id: String, _ created: UInt64, _ when: Date) async throws -> ChiefActivity {
        try await ChiefActivity.read(on: client, workspaceID: id, createdMs: created, generation: generation,
                                     expectedHostID: host.host, now: when, calendar: calendar)
    }
    for created in [0, end, UInt64.max] {
        await #expect(throws: CommandError.self) { try await read(host.workspace, created, now) }
    }
    await #expect(throws: CommandError.self) { try await read("", 1, now) }
    await #expect(throws: CommandError.self) { try await read(host.workspace, 1, calendar.startOfDay(for: now)) }
    await #expect(throws: CommandError.self) { try await read(host.workspace, 1, .distantFuture) }
    await #expect(throws: CommandError.self) { try await read(host.workspace, 1, .distantPast) }
    #expect(await host.queries.isEmpty)
}

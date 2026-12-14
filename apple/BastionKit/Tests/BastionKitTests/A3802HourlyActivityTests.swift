import Foundation
import Testing
@testable import BastionKit

private actor ActivityWire82: TransportDialer {
    let owner = BastionID.make()
    let hour: String
    private(set) var queries: [BNUsageQuery] = []

    init(_ hour: String) { self.hour = hour }
    func dial() -> any Transport { Channel(wire: self) }

    func handle(_ command: BNCommand) -> BNCommandResult? {
        guard case .usageQuery(let query) = command.body else {
            Issue.record("Unexpected tool activity command")
            return nil
        }
        queries.append(query)
        var reply = BNCommandResult()
        reply.commandID = command.commandID
        var item = BNUsageRow()
        item.keys = [hour, "cli"]
        item.calls = 4
        var report = BNUsageReport()
        switch queries.count {
        case 1: report.rows = [item]
        case 2: report.cut = true
        case 3: report.rows = [item, item]
        case 4:
            item.failures = 5
            report.rows = [item]
        case 5: return nil
        default: break
        }
        reply.usageReport = report
        return reply
    }

    private struct Channel: Transport {
        let wire: ActivityWire82
        let inbound = AsyncStream<Data>.makeStream()
        func receive() async -> Data? {
            var next = inbound.stream.makeAsyncIterator()
            return await next.next()
        }
        func close() async { inbound.continuation.finish() }
        func send(_ frame: Data) async throws {
            guard case .message(let request) = try FrameCodec.decodeFromClient(frame) else { return }
            var reply = BNHostMessage()
            switch request.body {
            case .hello:
                reply.welcome.protocol = Limits.protocolVersion
                reply.welcome.hostID = wire.owner
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                guard let answer = await wire.handle(command) else { inbound.continuation.finish(); return }
                reply.commandResult = answer
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test func a3802_currentHoursUseVerifiedDayHourAndSourceWithNoReplay() async throws {
    let zone = try #require(TimeZone(identifier: "Europe/Paris"))
    let now = try #require(ISO8601DateFormatter().date(from: "2026-10-25T02:25:00Z"))
    let range = try #require(HourlyToolActivity.Window(now: now, zone: zone))
    #expect(range.keys.count == 24 && Set(range.keys).count == 24 && range.offsetMinutes == 60)
    #expect(range.keys.last == "2026-10-25 03")
    let host = ActivityWire82(try #require(range.keys.last))
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    func load(_ ticket: Int) async throws -> HourlyToolActivity.Counts {
        try await client.hourlyToolActivity(range, generation: ticket, expectedHostID: host.owner)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.hourlyToolActivity(range, generation: generation, expectedHostID: BastionID.make())
    }
    #expect(await host.queries.isEmpty)
    let counts = try await load(generation)
    #expect(counts.hours.last == 4 && counts.total == 4)
    let query = try #require(await host.queries.first)
    #expect(query.groupBy == [.dayHour, .source])
    #expect(query.utcOffsetMinutes == 60 && query.fromMs == range.fromMs && query.toMs == range.toMs)
    for _ in 2...4 {
        await #expect(throws: CommandError.self) { try await load(generation) }
    }
    await #expect(throws: ConnectionError.stopped) { try await load(generation) }
    let renewed = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await load(generation) }
    let empty = try await load(renewed)
    #expect(empty.hours.count == 24 && empty.total == 0)
    #expect(await host.queries.count == 6)
}

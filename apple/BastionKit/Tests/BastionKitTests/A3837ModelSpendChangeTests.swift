import Foundation
import Testing
@testable import BastionKit

private struct Costs37: Sendable {
    let host = BastionID.make()
    let zone = TimeZone.gmt

    func query(_ range: Range<UInt64> = 100..<200) throws -> ModelSpendChange.Request {
        let displayed = ModelSpend(.with { $0.rows = rows.map { input in
            var value = input
            value.keys.removeLast()
            return value
        } })
        return try #require(ModelSpendChange.Request(shown: displayed, interval: range, period: .rolling, zone: zone))
    }

    var rows: [BNUsageRow] {
        [BNUsageRow.with { $0.keys = ["caf\u{e9}", "reported"]; $0.turns = 2; $0.costReportedUsd = 3 },
         BNUsageRow.with { $0.keys = ["second", "reported"]; $0.turns = 1; $0.costReportedUsd = 2 }]
    }

    var raw: BNUsageReport { .with { $0.rows = rows } }
}

@Test func a3837_comparisonUsesTheSelectedCalendarAndLocalTimeOfDay() throws {
    let source = Costs37()
    let shown = try source.query().shown
    let zone = try #require(TimeZone(identifier: "Europe/Paris"))
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = zone
    func ms(_ day: Int, _ hour: Int) throws -> UInt64 {
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour)))
        return UInt64(date.timeIntervalSince1970 * 1000)
    }
    let today = try ms(30, 0)..<ms(30, 13)
    let request = try #require(ModelSpendChange.Request(shown: shown, interval: today, period: .previousDay, zone: zone))
    let yesterday = try ms(29, 0)..<ms(29, 13)
    #expect(request.prior == yesterday)
    let week = try #require(ModelSpendChange.Request(shown: shown, interval: today, period: .previousWeek, zone: zone))
    let last = try ms(23, 0)..<ms(23, 13)
    #expect(week.prior == last)
    let missedHour = try ms(30, 0)..<ms(30, 2)
    #expect(ModelSpendChange.Request(shown: shown, interval: missedHour, period: .previousDay, zone: zone) == nil)
    #expect(ModelSpendChange.Request(shown: shown, interval: 50..<60, period: .previousDay, zone: zone) == nil)
    #expect(ModelSpendChange.Request(shown: shown, interval: 5..<UInt64.max, period: .rolling, zone: zone) == nil)
}

@Test func a3837_missingPartialOrWronglyGroupedPricesAreNeverZero() throws {
    let source = Costs37()
    let request = try source.query()
    for i in 0...8 {
        var raw = source.raw
        switch i {
        case 0: raw.cut = true
        case 1: raw.rows[0].keys[1] = "missing"
        case 2: raw.rows.append(source.rows[0])
        case 3: raw.rows[0].costReportedUsd = .infinity
        case 4: raw.rows[1].turns = 0
        case 5: raw.rows[1].calls = 1
        case 6: raw.rows[1].keys.removeLast()
        case 7: raw.rows[1].sharedTurns = 2
        default: raw.rows[0].costReportedUsd = 0
        }
        #expect(ModelSpendChange.priced(raw) == nil)
    }
    var changed = source.raw
    changed.rows[0].keys[0] = "cafe\u{301}"
    let checked = try #require(ModelSpendChange.priced(changed))
    #expect(!request.matches(ModelSpend(checked)))
}

private actor Prices37: Transport, TransportDialer {
    let source: Costs37
    let inbox = AsyncStream<Data>.makeStream()
    private(set) var requests = [BNUsageQuery]()

    init(_ fixture: Costs37) { source = fixture }
    func dial() -> any Transport { self }
    func close() async { inbox.continuation.finish() }
    func receive() async throws -> Data? {
        var reader = inbox.stream.makeAsyncIterator()
        return await reader.next()
    }

    func send(_ frame: Data) async throws {
        guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else {
            Issue.record("Unexpected transport message")
            inbox.continuation.finish()
            return
        }
        var response = BNHostMessage()
        switch packet.body {
        case .hello:
            response.welcome.protocol = Limits.protocolVersion
            response.welcome.hostID = source.host
        case .ping(let ping): response.pong.nonce = ping.nonce
        case .command(let command):
            guard case .usageQuery(let query) = command.body else {
                Issue.record("Unexpected command")
                inbox.continuation.finish()
                return
            }
            requests.append(query)
            response.commandResult.commandID = command.commandID
            var prices = source.raw
            switch requests.count {
            case 1:
                prices.rows[0].costReportedUsd += 1
                prices.rows[1].costReportedUsd -= 1
            case 2:
                response.commandResult.error.code = .invalidArgument
                response.commandResult.error.message = "Private error"
            case 4:
                prices.rows[0].costReportedUsd = 2
            default: break
            }
            if requests.count != 2 { response.commandResult.usageReport = prices }
        default: return
        }
        inbox.continuation.yield(try FrameCodec.encode(response))
    }
}

@Test func a3837_oneExplicitPairOnlyAfterMatchingTheDisplayedGroupingOnThisMac() async throws {
    let data = Costs37()
    let request = try data.query(200..<300)
    let host = Prices37(data)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    func read(_ pin: String, _ epoch: Int) async throws -> ModelSpendChange {
        try await client.modelSpendChange(request, generation: epoch, expectedHostID: pin)
    }
    await #expect(throws: ConnectionError.stopped) { try await read(data.host, generation - 1) }
    await #expect(throws: ConnectionError.stopped) { try await read("another", generation) }
    #expect(await host.requests.isEmpty)
    await #expect(throws: CommandError.self) { try await read(data.host, generation) }
    #expect(await host.requests.count == 1)
    do {
        _ = try await read(data.host, generation)
        Issue.record("Unsupported host was accepted")
    } catch let error as CommandError {
        #expect(error.code == .invalidArgument && !error.message.contains("Private"))
    }
    let result = try await read(data.host, generation)
    #expect(result.priorTotal == 4 && result.fraction == 0.25)
    let queries = await host.requests
    #expect(queries.map(\.fromMs) == [200, 200, 200, 100])
    #expect(queries.map(\.toMs) == [300, 300, 300, 200])
    #expect(queries.allSatisfy { $0.groupBy == [.model, .costReported] && $0.filter.isEmpty })
}

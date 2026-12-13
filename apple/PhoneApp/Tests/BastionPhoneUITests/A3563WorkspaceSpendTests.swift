import BastionKit
import Foundation
import Testing
@testable import BastionPhoneUI

private actor Reports63 {
    var ranges: [PhoneUsageRange] = []
    func read(_ range: PhoneUsageRange, cut: Bool, fails: Bool) throws -> BNUsageReport {
        ranges.append(range)
        if fails && ranges.count == 2 { throw CancellationError() }
        var result = BNUsageReport()
        var row = BNUsageRow()
        row.keys = ["space"]
        row.costReportedUsd = ranges.count == 1 ? 2 : 1
        result.rows = [row]
        result.cut = cut
        return result
    }
}

private func source63(_ reports: Reports63, cut: Bool = false, fails: Bool = false) -> PhoneUsageSource {
    let identity = PhoneToolActivity.Identity(recordID: "mac", hostID: "paired", connection: ObjectIdentifier(reports), generation: 1)
    var source = PhoneUsageSource(connectionID: identity.connection, now: Date(timeIntervalSince1970: 1_794_493_380),
                                  limits: { _ in Issue.record("Spend does not refresh account limits"); return .init() },
                                  tokens: { try await reports.read($0, cut: cut, fails: fails) })
    source.tools = .init(identity: identity, query: { _ in Issue.record("Unexpected tool query"); return .init() })
    return source
}

@Test func a3563_matchingPeriodAndOneComparisonOnly() async throws {
    for period in PhoneUsagePeriod.allCases {
        let calls = Reports63()
        let source = source63(calls)
        let request = try #require(PhoneSpendRequest(source, recordID: "mac", period: period, refresh: nil, zone: .gmt))
        #expect(await calls.ranges.isEmpty)
        let result = await request.read(from: source)
        #expect(result?.current?.total == 2)
        #expect(result?.delta == 1)
        let ranges = await calls.ranges
        try #require(ranges.count == 2)
        let previous = period == .today ? 86_400_000 : 604_800_000
        #expect(ranges[0].tokensFromMs == request.from)
        #expect(ranges[1].tokensFromMs + UInt64(previous) == request.from)
        #expect(ranges[1].toMs + UInt64(previous) == ranges[0].toMs)
    }
}

@MainActor @Test func a3563_unverifiedConnectionAndOldTimesDoNotLoad() async throws {
    let calls = Reports63()
    let source = source63(calls)
    let request = try #require(PhoneSpendRequest(source, recordID: "mac", period: .today, refresh: nil, zone: .gmt))
    #expect(PhoneSpendRequest(source, recordID: "another", period: .today, refresh: nil, zone: .gmt) == nil)
    var other = source
    other.tools = nil
    #expect(await request.read(from: other) == nil)
    other = source
    other.now.addTimeInterval(86_400)
    #expect(await request.read(from: other) == nil)
    other = source
    other.activeClaude = "different"
    #expect(await request.read(from: other) == nil)
    #expect(await request.read(from: source63(Reports63())) == nil)
    #expect(await calls.ranges.isEmpty)
}

@Test func a3563_partialOrFailedComparisonKeepsOnlyTheCurrentAmount() async throws {
    for cut in [true, false] {
        let calls = Reports63()
        let source = source63(calls, cut: cut, fails: true)
        let request = try #require(PhoneSpendRequest(source, recordID: "mac", period: .week, refresh: nil, zone: .gmt))
        let reading = await request.read(from: source)
        #expect(reading?.current?.total == 2 && reading?.delta == nil)
        #expect(reading?.current?.partial == cut)
        #expect((reading?.error != nil) == !cut)
        #expect(await calls.ranges.count == (cut ? 1 : 2))
    }
}

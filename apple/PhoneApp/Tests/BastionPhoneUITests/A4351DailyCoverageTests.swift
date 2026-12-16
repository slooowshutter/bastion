import BastionKit
import Foundation
import Testing
@testable import BastionPhoneUI

private let today51 = "2026-10-25"
private let yesterday51 = "2026-10-24"

private func window51() throws -> PhoneToday.Window {
    let zone = try #require(TimeZone(identifier: "Europe/Paris"))
    let now = try #require(ISO8601DateFormatter().date(from: "2026-10-25T22:30:00Z"))
    return try #require(PhoneToday.Window(now: now, zone: zone))
}

private func report51(_ day: String = today51, priced: UInt64, timed: UInt64, cost: Double = 0, ms: UInt64 = 0) -> BNUsageReport {
    .with { report in
        report.rows = [.with {
            $0.keys = [day]
            $0.turns = 2
            $0.costReportedUsd = cost
            $0.durationMs = ms
            $0.inputNew.value = 45
            $0.inputNew.reported = 3
        }]
        report.dayCoverage = [.with {
            $0.day = day
            $0.rows = 3
            $0.reported = priced
            $0.timedTurns = timed
        }]
    }
}

@Test func a4351_distinguishZeroFromMissingOnRecentAndOldHosts() throws {
    let window = try window51()
    let raw = report51(priced: 3, timed: 2)
    let zero = try #require(PhoneToday.Totals(raw, window: window))
    #expect(zero.spendText == "$0.00" && zero.timeText == ChatRows.duration(0))
    #expect(!zero.partialSpend && !zero.partialTime && zero.tokens == 45)
    var legacy = raw
    legacy.dayCoverage = []
    for report in [legacy, report51(priced: 0, timed: 0)] {
        let absent = try #require(PhoneToday.Totals(report, window: window))
        #expect(absent.spendText == "Not reported" && absent.timeText == "Not reported")
        let mixed = try #require(PhoneToday.Totals.sum([zero, absent]))
        #expect(mixed.spendText == "$0.00" && mixed.partialSpend && mixed.partialTime)
        #expect(mixed.comparison == nil && mixed.tokens == 90)
    }
    let empty = try #require(PhoneToday.Totals(BNUsageReport(), window: window))
    let combined = try #require(PhoneToday.Totals.sum([zero, empty]))
    #expect(!combined.partialSpend && !combined.partialTime)
    legacy.rows[0].durationMs = 2_000
    legacy.rows[0].costReportedUsd = 0.001
    let positive = try #require(PhoneToday.Totals(legacy, window: window))
    #expect(positive.spendText == "<$0.01" && positive.timeText == ChatRows.duration(2_000))
    legacy.rows[0].durationMs = 500
    for brief in [legacy, report51(priced: 3, timed: 2, ms: 500)] {
        #expect(PhoneToday.Totals(brief, window: window)?.timeText == "500 ms")
    }
}

@Test func a4351_twoDayKeysCanBelongToOneDayAndIncompleteChargesNeverSetATrend() throws {
    let window = try window51()
    let previous = report51(yesterday51, priced: 3, timed: 0, cost: 2)
    let late = report51("2026-10-26", priced: 3, timed: 1, cost: 1, ms: 1_000)
    var report = report51(priced: 3, timed: 2, cost: 2, ms: 7_000)
    try #require(window.today.contains("2026-10-26"))
    for part in [late, previous] {
        report.rows += part.rows
        report.dayCoverage += part.dayCoverage
    }
    let full = try #require(PhoneToday.Totals(report, window: window))
    #expect(full.turns == 4 && full.durationMs == 8_000 && full.partialTime)
    #expect(full.comparison == "+50% vs yesterday" && !full.partialSpend)
    for index in report.rows.indices {
        var copy = report
        copy.dayCoverage[index].reported = 2
        let partial = try #require(PhoneToday.Totals(copy, window: window))
        #expect(partial.spend == 3 && partial.comparison == nil)
        #expect(partial.partialSpend == (index != 2))
        #expect(PhoneToday.Totals.sum([full, partial])?.comparison == nil)
    }
    report.rows[2].costReportedUsd = 0
    #expect(PhoneToday.Totals(report, window: window)?.comparison == nil)
}

@Test func a4351_refuseMalformedOrUnrelatedCoverageAsAWhole() throws {
    let window = try window51()
    let raw = report51(priced: 3, timed: 2, cost: 1, ms: 500)
    let invalid: [(inout BNUsageReport) -> Void] = [
        { $0.dayCoverage[0].day = yesterday51 },
        { $0.dayCoverage[0].rows = 1 },
        { $0.dayCoverage[0].reported = 4 },
        { $0.dayCoverage[0].timedTurns = 3 },
        { $0.dayCoverage[0].timedTurns = 0 },
        { $0.dayCoverage[0].reported = 0 },
        { $0.rows[0].inputNew.reported = 4 },
        { $0.dayCoverage += raw.dayCoverage },
        { $0.rows += report51(yesterday51, priced: 1, timed: 0).rows },
        { $0.priceCoverage = [.init()] },
        { $0.workspaceModels = [.init()] },
        { $0.cut = true }
    ]
    for edit in invalid {
        var changed = raw
        edit(&changed)
        #expect(PhoneToday.Totals(changed, window: window) == nil)
    }
}

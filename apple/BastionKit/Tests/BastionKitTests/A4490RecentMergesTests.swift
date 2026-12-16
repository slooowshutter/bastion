import Foundation
import Testing
@testable import BastionKit

@Test func a4490_mergeRowsRespectBothBoundariesAndSortBeforeDisplayingLocalTimes() throws {
    let zone = try #require(TimeZone(identifier: "Europe/Paris"))
    let start = try Date("2026-10-24T22:00:00Z", strategy: .iso8601)
    let end = try Date("2026-10-25T22:00:00Z", strategy: .iso8601)
    var target = BNReadProjectMerges()
    target.fromMs = UInt64(start.timeIntervalSince1970 * 1000)
    let through = UInt64(end.timeIntervalSince1970 * 1000)

    func row(_ number: UInt64, _ stamp: String) -> BNProjectMerge {
        .with { $0.number = number; $0.mergedAt = stamp }
    }
    var page = BNProjectMerges()
    page.target = target
    page.cut = true
    page.merges = [
        row(7, "2026-10-24T21:59:59.999999Z"), row(8, "2026-10-24T22:00:00Z"),
        row(10, "2026-10-25T00:30:00Z"), row(13, "2026-10-25T01:30:00Z"),
        row(20, "2026-10-25T21:59:59.9990Z"), row(19, "2026-10-25T21:59:59.9999Z"),
        row(21, "2026-10-25T21:59:59.999Z"), row(99, "2026-10-25T22:00:00Z")
    ]
    let report = try #require(ProjectMergeReport(page, target: target, throughMs: through))
    #expect(report.cut && report.count == report.merges.count)
    #expect(report.merges.map(\.number) == [19, 21, 20, 13, 10, 8])
    #expect(report.merges.last?.mergedAt == start)
    // Paris observes the same half-hour twice that morning.
    for merge in report.merges where merge.number == 10 || merge.number == 13 {
        let style = Date.FormatStyle(timeZone: zone).hour().minute().timeZone(.specificName(.short))
        let when = try Date(merge.number == 10 ? "2026-10-25T00:30:00Z" : "2026-10-25T01:30:00Z", strategy: .iso8601)
        #expect(merge.mergedAt == when)
        #expect(merge.detail(in: zone) == "Pull request #\(merge.number) · \(when.formatted(style))")
        #expect(merge.detail(in: zone) != merge.detail(in: .gmt))
    }

    page.merges.append(row(8, "2026-10-25T23:00:00Z"))
    #expect(ProjectMergeReport(page, target: target, throughMs: through) == nil)
    page.merges = [row(5, "2026-10-25T22:00:00Z")]
    let clipped = try #require(ProjectMergeReport(page, target: target, throughMs: through))
    #expect(clipped.merges.isEmpty && clipped.count == 0 && clipped.cut)
}

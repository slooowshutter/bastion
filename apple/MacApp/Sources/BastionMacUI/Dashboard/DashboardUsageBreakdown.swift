import BastionKit
import Foundation

enum DashboardUsagePeriod: String, CaseIterable {
    case today = "Today"
    case week = "Last 7 days"

    @MainActor func fromMs(now: Date, timeZone: TimeZone, toMs: UInt64) -> UInt64 {
        switch self {
        case .today: DashboardUsage.startOfDay(now, timeZone: timeZone)
        case .week: toMs > UsageRange.week.milliseconds ? toMs - UsageRange.week.milliseconds : 0
        }
    }
}

/// One grouping of one report. A cut workspace list says nothing about the completeness of the chat list.
struct DashboardUsageBreakdown: Equatable {
    let rows: [UsageRowValue]
    let cut: Bool
    let partial: Bool
    let total: UInt64?

    init(_ report: BNUsageReport) {
        // UsageRowValue preserves which buckets are missing, but drops how many rows reported each.
        let partial = report.rows.contains { row in
            let counts = [row.inputNew, row.cacheRead, row.cacheWrite, row.output, row.reasoning].map(\.reported)
            let most = max(row.turns, counts.max() ?? 0)
            return counts.contains { $0 < most }
        }
        self.init(rows: report.rows.map(UsageRowValue.init), cut: report.cut, partial: partial)
    }

    init(rows: [UsageRowValue] = [], cut: Bool = false, partial: Bool = false) {
        self.rows = rows
        self.cut = cut
        self.partial = partial || cut || rows.contains { $0.buckets.contains(nil) }
        self.total = Self.sum(rows.flatMap(\.buckets))
    }

    private static func sum(_ values: [UInt64?]) -> UInt64? {
        var sum: UInt64?
        for case let value? in values {
            let (next, overflow) = (sum ?? 0).addingReportingOverflow(value)
            guard !overflow else { return nil }
            sum = next
        }
        return sum
    }

    /// The wire has no presence bit for a zero cost, so it cannot establish that the work was free.
    static func cost(_ value: Double) -> String {
        guard value.isFinite && value > 0 else { return "Not available" }
        let cost = UsageBoard.costText(value)
        return cost == UsageBoard.costText(0) ? "$\(value)" : cost
    }

    /// The preview shows the largest token counts. The full list also exposes rows with only time or cost.
    func ranked(hostID: String, make: (String) -> (title: String, detail: String, opens: Bool)) -> [DashboardUsageShare] {
        rows.compactMap { row -> DashboardUsageShare? in
            guard let id = row.keys.first else { return nil }
            let name = make(id)
            let tokens = Self.sum(row.buckets)
            var share: Int?
            if let tokens, let total, total > 0 { share = Int((Double(tokens) / Double(total) * 100).rounded()) }
            return DashboardUsageShare(
                id: id, title: name.title, detail: name.detail, tokens: tokens, share: share, opens: name.opens, hostID: hostID, value: row)
        }.sorted { a, b in
            if let x = a.tokens, let y = b.tokens, x != y { return x > y }
            if (a.tokens == nil) != (b.tokens == nil) { return b.tokens == nil }
            return a.id < b.id
        }
    }

    var note: String {
        if cut { return "The host sent part of this list. Shares only cover the returned rows." }
        if !rows.isEmpty && total == nil { return "Token total unavailable." }
        return partial ? "Some token buckets are missing. Shares use reported tokens." : ""
    }
}

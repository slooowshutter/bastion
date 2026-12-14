import Foundation

/// A comparison of reported model charges on one Mac. Missing prices never count as zero.
public struct ModelSpendChange: Sendable, Equatable {
    public struct Request: Sendable, Equatable {
        public let shown: ModelSpend
        public let interval: Range<UInt64>
        public let prior: Range<UInt64>
        public let period: WorkspaceSpend.Comparison
        let zone: TimeZone

        public init?(shown: ModelSpend, interval: Range<UInt64>, period: WorkspaceSpend.Comparison, zone: TimeZone) {
            let end = Date(timeIntervalSince1970: Double(interval.upperBound) / 1_000)
            guard !shown.partial, !shown.cut, let total = shown.total, total > 0, end < Date.distantFuture,
                  let prior = WorkspaceSpend.previous(interval, relativeTo: period, in: zone) else { return nil }
            if period != .rolling {
                var calendar = Calendar(identifier: .iso8601)
                calendar.timeZone = zone
                let unit: Calendar.Component = period == .previousDay ? .day : .weekOfYear
                guard let start = calendar.dateInterval(of: unit, for: end)?.start,
                      UInt64(exactly: (start.timeIntervalSince1970 * 1_000).rounded()) == interval.lowerBound
                else { return nil }
            }
            self.shown = shown
            self.interval = interval
            self.prior = prior
            self.period = period
            self.zone = zone
        }

        func query(_ range: Range<UInt64>) -> BNUsageQuery {
            var query = BNUsageQuery()
            query.fromMs = range.lowerBound
            query.toMs = range.upperBound
            let end = Date(timeIntervalSince1970: Double(query.toMs) / 1_000)
            query.utcOffsetMinutes = Int32(clamping: zone.secondsFromGMT(for: end) / 60)
            query.groupBy = [.model, .costReported]
            return query
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.interval == rhs.interval && lhs.prior == rhs.prior && lhs.period == rhs.period
                && lhs.zone == rhs.zone && lhs.matches(rhs.shown)
        }

        func matches(_ current: ModelSpend) -> Bool {
            current == shown && zip(current.parts, shown.parts).allSatisfy { $0.id.utf8.elementsEqual($1.id.utf8) }
        }
    }

    public let request: Request
    public let fraction: Double
    public let priorTotal: Double

    // Strip the verified price-presence key before applying the existing model
    // and workspace cost rules. The two queries use the same grouping.
    static func priced(_ raw: BNUsageReport) -> BNUsageReport? {
        guard !raw.cut, !raw.rows.isEmpty, raw.rows.count <= Limits.usageRowsMax else { return nil }
        var values = BNUsageReport()
        var ids = Set<String>()
        for var row in raw.rows {
            guard row.keys.count == 2, row.keys[1] == "reported", ids.insert(row.keys[0]).inserted,
                  row.turns > 0, row.sharedTurns <= row.turns, row.calls == 0,
                  row.costReportedUsd.isFinite, row.costReportedUsd > 0,
                  row.tsMs == 0, row.chatID.isEmpty, row.turnID.isEmpty else { return nil }
            row.keys.removeLast()
            values.rows.append(row)
        }
        return values
    }

    init?(request: Request, verifiedCurrent: BNUsageReport, verifiedPrior: BNUsageReport) {
        let baseline = WorkspaceSpend(verifiedPrior)
        guard let total = baseline.total, let change = WorkspaceSpend(verifiedCurrent).change(from: baseline) else { return nil }
        self.request = request
        priorTotal = total
        fraction = change
    }
}

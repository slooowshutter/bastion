import Foundation

/// A host reports the sum of the costs it knows. Zero on the wire can also mean no price was reported.
public struct WorkspaceSpend: Equatable, Sendable {
    public struct Part: Equatable, Sendable {
        public let workspaceID: String?
        public let count: Int
        public let amount: Double
    }

    public let parts: [Part]
    public let total: Double?
    public let partial: Bool

    public init(rows: [UsageRowValue], cut: Bool) {
        let report = ReportedSpend(rows: rows, cut: cut)
        total = report.total
        partial = report.partial
        let priced = report.amounts.map { Part(workspaceID: $0.key, count: 1, amount: $0.value) }
        // Overview groups the tail only when it would replace more than one row.
        let top = 6
        if priced.count > top + 1 {
            let rest = priced.dropFirst(top)
            parts = Array(priced.prefix(top)) + [Part(workspaceID: nil, count: rest.count, amount: rest.reduce(0) { $0 + $1.amount })]
        } else {
            parts = priced
        }
    }

    public init(_ report: BNUsageReport) {
        self.init(rows: UsageRowValue.pricedRows(in: report), cut: report.cut)
    }

    public func change(from previous: Self) -> Double? {
        guard !partial, !previous.partial, let total, let baseline = previous.total, baseline > 0 else { return nil }
        let fraction = (total - baseline) / baseline
        return fraction.isFinite && (fraction * 100).isFinite ? fraction : nil
    }

    /// Only for an amount whose presence has been established.
    public static func reportedDollars(_ value: Double) -> String {
        value == 0 ? "$0.00" : dollars(value)
    }

    public static func dollars(_ value: Double) -> String {
        guard value.isFinite && value > 0 else { return "Not reported" }
        let text = UsageBoard.costText(value)
        return text == UsageBoard.costText(0) ? "<$0.01" : text
    }

    public enum Comparison: Sendable, Equatable { case previousDay, previousWeek, rolling }

    /// Use the same time of day at the prior calendar boundary. The Mac also has a rolling week.
    public static func previous(_ range: Range<UInt64>, relativeTo period: Comparison, in zone: TimeZone) -> Range<UInt64>? {
        let start = range.lowerBound, end = range.upperBound
        guard start > 0, start < end else { return nil }
        if period == .rolling {
            guard start >= end - start else { return nil }
            return (start - (end - start))..<start
        }
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = zone
        func shift(_ ms: UInt64) -> UInt64? {
            let date = Date(timeIntervalSince1970: Double(ms) / 1000)
            guard date < Date.distantFuture,
                  let prior = calendar.date(byAdding: period == .previousDay ? .day : .weekOfYear, value: -1, to: date),
                  calendar.component(.hour, from: date) == calendar.component(.hour, from: prior) else { return nil }
            return UInt64(exactly: (prior.timeIntervalSince1970 * 1000).rounded())
        }
        guard let from = shift(start), let to = shift(end), from < to, to <= start else { return nil }
        return from..<to
    }
}

/// A cut report can still show individual prices, but a fraction of that
/// subset would be misleading as the model's share of the total.
public struct ModelSpend: Equatable, Sendable {
    public struct Part: Identifiable, Equatable, Sendable {
        public let id: String
        public let amount: Double
        public let share: Double?
        public var title: String {
            id.isEmpty || id == "unknown" || id.rangeOfCharacter(from: .controlCharacters) != nil ? "Unknown model" : id
        }
    }

    public let parts: [Part]
    public let total: Double?
    public let partial: Bool
    public let cut: Bool

    public init(_ report: BNUsageReport) {
        let spend = ReportedSpend(rows: UsageRowValue.pricedRows(in: report), cut: report.cut)
        total = spend.total
        partial = spend.partial
        cut = report.cut
        parts = spend.amounts.map { entry in
            Part(id: entry.key, amount: entry.value, share: report.cut ? nil : spend.total.flatMap { $0 > 0 ? entry.value / $0 : nil })
        }
    }
}

struct ReportedSpend {
    let valid: Bool
    let amounts: [(key: String, value: Double)]
    let total: Double?
    let partial: Bool

    init(rows: [UsageRowValue], cut: Bool) {
        var seen = Set<String>()
        var priced: [(key: String, value: Double)] = []
        var missing = cut
        var sum = 0.0
        for row in rows {
            guard row.keys.count == 1, let id = row.keys.first, seen.insert(id).inserted,
                  row.costUsd.isFinite, row.costUsd >= 0, (sum + row.costUsd).isFinite else {
                valid = false
                amounts = []
                total = nil
                partial = true
                return
            }
            if row.pricesIncomplete { missing = true }
            guard row.reportedCost != nil else { continue }
            sum += row.costUsd
            priced.append((id, row.costUsd))
        }
        valid = true
        total = priced.isEmpty ? nil : sum
        partial = missing
        amounts = priced.sorted { left, right in
            left.value != right.value ? left.value > right.value : left.key < right.key
        }
    }
}

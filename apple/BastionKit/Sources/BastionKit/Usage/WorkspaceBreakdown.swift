import Foundation

/// One workspace report. A chart compares only the amounts the Mac returned.
public struct WorkspaceBreakdown: Equatable, Sendable {
    /// Grouped rows lack the duration presence flag provided for individual turns.
    public static func groupedDuration(_ ms: UInt64, exact: Bool) -> String? {
        guard ms != 0 else { return nil }
        if ms < 1_000 { return AgentTurnChartState.duration(ms) }
        let span = ChatRows.duration(ms)
        return exact ? "\(span) (\(ms.formatted()) ms)" : span
    }

    public enum Measure: String, CaseIterable, Sendable {
        case cost = "Cost"
        case tokens = "Tokens"
    }

    public struct Row: Identifiable, Equatable, Sendable {
        public let id: String
        public let cost: Double?
        public let tokens: UInt64?
        public let input: UInt64?
        public let output: UInt64?
        public let durationMs: UInt64
        public let modelSummary: String?
        public fileprivate(set) var offset = 0.0
        public fileprivate(set) var width = 0.0

        public var inputShare: Double? {
            guard let input, output != nil, let tokens, tokens > 0 else { return nil }
            return Double(input) / Double(tokens)
        }
    }

    public let totalCost: Double?
    public let totalTokens: UInt64?
    public let input: UInt64?
    public let output: UInt64?
    public let costPartial: Bool
    public let tokensPartial: Bool
    public let cut: Bool
    public let topID: String?
    private let entries: [Row]

    public init?(_ report: BNUsageReport) {
        self.init(rows: UsageRowValue.pricedRows(in: report), cut: report.cut, partial: Self.partialTokens(report))
    }

    /// The flattened row retains missing buckets but loses their reporting counts.
    public static func partialTokens(_ report: BNUsageReport) -> Bool {
        let coverage = UsageRowValue.validatedPriceCoverage(in: report)
        return report.rows.enumerated().contains { index, row in
            let counts = [row.inputNew, row.cacheRead, row.cacheWrite, row.output, row.reasoning].map(\.reported)
            let expected = coverage?[index].rows ?? max(row.turns, counts.max() ?? 0)
            return counts.contains { $0 != expected }
        }
    }

    public init?(rows: [UsageRowValue], cut: Bool, partial: Bool) {
        let spend = ReportedSpend(rows: rows, cut: cut)
        guard spend.valid else { return nil }
        var entries: [Row] = []
        for row in rows {
            guard let id = row.keys.first, !id.isEmpty,
                  !id.unicodeScalars.contains(where: {
                      $0.properties.isWhitespace || $0.properties.generalCategory == .control || $0.properties.isBidiControl
                  }) else { return nil }
            let tokens = row.tokens
            guard tokens != nil || row.buckets.allSatisfy({ $0 == nil }) else { return nil }
            entries.append(Row(id: id, cost: row.reportedCost, tokens: tokens,
                               input: UsageRowValue.sum([row.inputNew, row.cacheRead, row.cacheWrite]),
                               output: UsageRowValue.sum([row.output, row.reasoning]), durationMs: row.durationMs,
                               modelSummary: cut ? nil : row.workspaceModelSummary))
        }
        let count = UsageRowValue.sum(entries.map(\.tokens))
        guard count != nil || entries.allSatisfy({ $0.tokens == nil }) else { return nil }
        self.entries = entries
        self.cut = cut
        totalCost = spend.total
        totalTokens = count
        input = UsageRowValue.sum(entries.map(\.input))
        output = UsageRowValue.sum(entries.map(\.output))
        costPartial = spend.partial
        tokensPartial = cut || partial || rows.contains { $0.buckets.contains(nil) }
        if !spend.partial, let first = spend.amounts.first, first.value > 0, first.value != spend.amounts.dropFirst().first?.value {
            topID = first.key
        } else {
            topID = nil
        }
    }

    public func rows(by measure: Measure) -> [Row] {
        switch measure {
        case .cost: ranked(by: \.cost, total: totalCost, amount: { $0 })
        case .tokens: ranked(by: \.tokens, total: totalTokens, amount: Double.init)
        }
    }

    private func ranked<Value: Comparable>(
        by key: KeyPath<Row, Value?>, total: Value?, amount: (Value) -> Double
    ) -> [Row] {
        let sorted = entries.sorted { lhs, rhs in
            switch (lhs[keyPath: key], rhs[keyPath: key]) {
            case (.some(let a), .some(let b)) where a != b: a > b
            case (.some, nil): true
            case (nil, .some): false
            default: lhs.id < rhs.id
            }
        }
        guard let total, amount(total) > 0 else { return sorted }
        var end = 0.0
        return sorted.map { entry in
            var row = entry
            row.offset = end
            if let value = entry[keyPath: key] {
                row.width = min(1 - end, amount(value) / amount(total))
                end += row.width
            }
            return row
        }
    }
}

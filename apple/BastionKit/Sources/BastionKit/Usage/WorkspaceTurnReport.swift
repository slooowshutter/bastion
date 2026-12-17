import Foundation

/// Usage for a single workspace. The host timestamps a turn at its end.
/// Durations add agent time, including turns that overlap in wall-clock time.
public struct WorkspaceTurnReport: Equatable, Sendable {
    public struct Figures: Equatable, Sendable {
        public let chats: Int
        public let turns: Int
        public let durationMs: UInt64?
        public let costUSD: Double?
        public let tokens: UInt64?
        public let durationPartial: Bool
        public let costPartial: Bool
        public let tokensPartial: Bool

        fileprivate init?(_ rows: [Turn]) {
            let spend = ReportedSpend(rows: rows.map(\.value), cut: false)
            let totals = rows.map(\.value.tokens)
            let count = UsageRowValue.sum(totals)
            let durations = rows.map { $0.value.durationMs > 0 ? $0.value.durationMs : nil }
            let time = UsageRowValue.sum(durations)
            guard spend.valid, count != nil || totals.allSatisfy({ $0 == nil }),
                  time != nil || durations.allSatisfy({ $0 == nil }) else { return nil }
            chats = Set(rows.map(\.value.chatID)).count
            turns = rows.count
            durationMs = time
            durationPartial = durations.contains(nil)
            costUSD = spend.total
            costPartial = spend.partial
            tokens = count
            tokensPartial = rows.contains(where: \.partialTokens)
        }
    }

    /// A position identifies a record only within this checked response.
    /// The original query has no presence keys for price or duration.
    public struct Record: Identifiable, Equatable, Sendable {
        public let id: Int
        public let chatID: String
        public let endMs: UInt64
        public let durationMs: UInt64?
        public let costUSD: Double?
        public let tokens: UInt64?
        public let partialTokens: Bool
        fileprivate let identifier: Data
        fileprivate let source: Data
        fileprivate let workspace: String
    }

    /// An exact row of the current workspace report. A timestamp alone can match
    /// several independent turns, including multiple turns of the same chat.
    public struct Inspection: Equatable, Sendable {
        let hostID: String
        let request: AgentTurnReport.Request
        private let entry: Turn
        private let record: Record

        public init?(record: Record, report: WorkspaceTurnReport, chat: BNChat) {
            guard report.turns.indices.contains(record.id),
                  report.record(at: record.id) == record,
                  record.chatID.utf8.elementsEqual(chat.chatID.utf8),
                  report.workspaceID.utf8.elementsEqual(chat.workspaceID.utf8),
                  chat.createdMs >= report.fromMs, chat.createdMs <= record.endMs,
                  let request = AgentTurnReport.Request(chat: chat, fromMs: report.fromMs, toMs: report.toMs),
                  ChatToolAccess.validID(report.hostID) else { return nil }
            hostID = report.hostID
            self.request = request
            self.record = record
            entry = report.turns[record.id]
        }

        var query: BNUsageQuery {
            var query = request.query
            var selected = BNUsageFilter()
            selected.key = .turn
            selected.values = entry.value.keys
            query.filter.append(selected)
            return query
        }

        func verified(_ response: BNUsageReport) -> AgentTurnReport? {
            guard let report = AgentTurnReport(response, request: request, hostID: hostID),
                  report.turns.count == 1, let turn = report.turns.first,
                  turn.id.utf8.elementsEqual(entry.value.turnID.utf8),
                  turn.endMs == record.endMs, turn.outcome != .unknown,
                  (turn.durationMs ?? 0) == entry.value.durationMs,
                  (turn.costUSD ?? 0) == entry.value.costUsd else { return nil }
            // Only a single presence grouping can be joined to all measured
            // buckets without inferring which model supplied missing prices.
            guard response.rows.count == 1, let raw = response.rows.first else { return nil }
            var value = UsageRowValue(raw)
            value.keys = entry.value.keys
            guard value == entry.value,
                  WorkspaceBreakdown.partialTokens(response) == entry.partialTokens else { return nil }
            return report
        }
    }

    private func record(at position: Int) -> Record {
        let turn = turns[position]
        let row = turn.value
        return Record(id: position, chatID: row.chatID, endMs: row.tsMs,
                      durationMs: row.durationMs > 0 ? row.durationMs : nil,
                      costUSD: row.costUsd > 0 ? row.costUsd : nil,
                      tokens: row.tokens, partialTokens: turn.partialTokens,
                      identifier: Data(row.turnID.utf8), source: Data(hostID.utf8), workspace: workspaceID)
    }

    /// Newest first. Keep equal timestamps in the host's order.
    public var records: [Record] {
        turns.indices.map(record(at:)).sorted { $0.endMs > $1.endMs }
    }

    fileprivate struct Turn: Equatable, Sendable {
        let value: UsageRowValue
        let partialTokens: Bool
    }

    public let hostID: String
    public let workspaceID: String
    public let fromMs: UInt64
    public let toMs: UInt64
    public let total: Figures
    private let turns: [Turn]

    static func valid(_ workspaceID: String, fromMs: UInt64, toMs: UInt64) -> Bool {
        BastionID.isValid(workspaceID) && fromMs > 0 && fromMs < toMs &&
            toMs <= UInt64(Date.distantFuture.timeIntervalSince1970 * 1_000)
    }

    static func matches(_ row: BNUsageRow, workspaceID: String, fromMs: UInt64, toMs: UInt64) -> Bool {
        guard row.keys.count >= 2, row.keys[0].utf8.elementsEqual(workspaceID.utf8),
              row.turns == 1, BastionID.isValid(row.chatID),
              !row.turnID.isEmpty, row.turnID.utf8.count <= Limits.eventNameMaxBytes,
              !row.turnID.unicodeScalars.contains(where: {
                  $0.properties.isWhitespace || $0.properties.generalCategory == .control || $0.properties.isBidiControl
              }),
              row.keys[1].utf8.elementsEqual((row.chatID + "/" + row.turnID).utf8),
              row.tsMs >= fromMs, row.tsMs < toMs, row.durationMs <= row.tsMs,
              row.sharedTurns <= 1, row.calls == 0, row.failures == 0, row.outputBytes == 0 else { return false }
        let sums = [row.inputNew, row.cacheRead, row.cacheWrite, row.output, row.reasoning]
        guard sums.allSatisfy({ $0.reported > 0 || $0.value == 0 }) else { return false }
        return true
    }

    init?(_ report: BNUsageReport, hostID: String, workspaceID: String, fromMs: UInt64, toMs: UInt64) {
        guard !report.cut, report.rows.count <= Limits.usageRowsMax, report.priceCoverage.isEmpty,
              report.workspaceModels.isEmpty, report.dayCoverage.isEmpty, !hostID.isEmpty,
              Self.valid(workspaceID, fromMs: fromMs, toMs: toMs) else { return nil }
        var turns = [Turn]()
        for row in report.rows {
            guard row.keys.count == 2,
                  Self.matches(row, workspaceID: workspaceID, fromMs: fromMs, toMs: toMs) else { return nil }
            var value = UsageRowValue(row)
            value.keys = [row.keys[1]]
            guard value.tokens != nil || value.buckets.allSatisfy({ $0 == nil }) else { return nil }
            var single = BNUsageReport()
            single.rows = [row]
            turns.append(Turn(value: value, partialTokens: WorkspaceBreakdown.partialTokens(single)))
        }
        guard let total = Figures(turns) else { return nil }
        self.total = total
        self.turns = turns
        self.hostID = hostID
        self.workspaceID = workspaceID
        self.fromMs = fromMs
        self.toMs = toMs
    }

    /// The caller supplies the same calendar as the lane labels, including its time zone.
    public func figures(on day: Date, calendar: Calendar) -> Figures? {
        guard let interval = calendar.dateInterval(of: .day, for: day) else { return nil }
        return Figures(turns.filter {
            let at = Date(timeIntervalSince1970: Double($0.value.tsMs) / 1_000)
            return at >= interval.start && at < interval.end
        })
    }
}

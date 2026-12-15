import Foundation

/// Only turns for which the agent submitted usage. This is not a live state.
public struct AgentTurnReport: Equatable, Sendable {
    public struct Request: Equatable, Sendable {
        public let workspaceID: String
        public let chatID: String
        public let createdMs: UInt64
        public let fromMs: UInt64
        public let toMs: UInt64

        public init?(chat: BNChat, fromMs: UInt64, toMs: UInt64) {
            let from = max(fromMs, chat.createdMs)
            guard chat.createdMs > 0, fromMs > 0, BastionID.isValid(chat.chatID),
                  WorkspaceTurnReport.valid(chat.workspaceID, fromMs: from, toMs: toMs) else { return nil }
            workspaceID = chat.workspaceID
            chatID = chat.chatID
            createdMs = chat.createdMs
            self.fromMs = from
            self.toMs = toMs
        }

        var query: BNUsageQuery {
            var query = BNUsageQuery()
            query.fromMs = fromMs
            query.toMs = toMs
            var workspace = BNUsageFilter()
            workspace.key = .workspace
            workspace.values = [workspaceID]
            var chat = BNUsageFilter()
            chat.key = .chat
            chat.values = [chatID]
            query.filter = [workspace, chat]
            query.groupBy = [.workspace, .turn, .turnStatus, .costReported, .durationReported]
            return query
        }
    }

    public enum Outcome: String, Sendable {
        case completed, interrupted, failed, maxTurns = "max_turns", unknown
    }

    struct Tokens: Equatable, Sendable {
        private(set) var count: UInt64?
        private(set) var partial = false

        mutating func add(_ row: BNUsageRow) -> Bool {
            let value = UsageRowValue(row)
            let measured = value.tokens
            guard measured != nil || value.buckets.allSatisfy({ $0 == nil }) else { return false }
            // Compare reporting counts within each price group. A missing
            // bucket in one group cannot be filled by another group's value.
            var split = BNUsageReport()
            split.rows = [row]
            return add(Tokens(count: measured, partial: WorkspaceBreakdown.partialTokens(split)))
        }

        mutating func add(_ other: Tokens) -> Bool {
            let next = UsageRowValue.sum([count, other.count])
            guard next != nil || (count == nil && other.count == nil) else { return false }
            count = next
            partial = partial || other.partial
            return true
        }

        var suffix: String {
            guard let count else { return "" }
            let amount = count == 1 ? "1 reported token" : "\(count.formatted()) reported tokens"
            return " · " + amount + (partial ? " (partial)" : "")
        }
    }

    public struct Turn: Identifiable, Equatable, Sendable {
        public let id: String
        public let endMs: UInt64
        public let outcome: Outcome
        public let costUSD: Double?
        public let durationMs: UInt64?
        let tokens: Tokens
    }

    public let request: Request
    public let hostID: String
    public let turns: [Turn]
    public let durationMs: UInt64?
    public let costUSD: Double?
    let tokens: Tokens

    private enum Presence: String { case reported, missing }
    private struct Shape: Hashable {
        let cost: Presence
        let duration: Presence
    }

    init?(_ report: BNUsageReport, request: Request, hostID: String) {
        guard !report.cut, !hostID.isEmpty, report.rows.count <= Limits.usageRowsMax else { return nil }
        var values = [String: Turn]()
        var seen = [String: Set<Shape>]()
        for row in report.rows {
            guard row.keys.count == 5,
                  WorkspaceTurnReport.matches(row, workspaceID: request.workspaceID,
                                              fromMs: request.fromMs, toMs: request.toMs),
                  row.chatID.utf8.elementsEqual(request.chatID.utf8),
                  let outcome = Outcome(rawValue: row.keys[2]),
                  let cost = Presence(rawValue: row.keys[3]),
                  let duration = Presence(rawValue: row.keys[4]),
                  cost == .reported || row.costReportedUsd == 0,
                  duration == .reported || row.durationMs == 0,
                  row.costReportedUsd.isFinite, row.costReportedUsd >= 0,
                  seen[row.turnID, default: []].insert(Shape(cost: cost, duration: duration)).inserted
            else { return nil }
            let previous = values[row.turnID]
            let time = duration == .reported ? row.durationMs : nil
            // Different model rows can have different price coverage. Duration
            // and outcome are properties of the turn and must agree.
            if let previous {
                guard previous.id.utf8.elementsEqual(row.turnID.utf8),
                      previous.endMs == row.tsMs, previous.outcome == outcome,
                      previous.durationMs == time else { return nil }
            }
            var tokens = previous?.tokens ?? Tokens()
            guard tokens.add(row) else { return nil }
            values[row.turnID] = Turn(id: row.turnID, endMs: row.tsMs, outcome: outcome,
                                      costUSD: previous == nil && cost == .reported ? row.costReportedUsd : nil,
                                      durationMs: time, tokens: tokens)
        }
        self.request = request
        self.hostID = hostID
        turns = values.values.sorted { $0.endMs == $1.endMs ? $0.id < $1.id : $0.endMs > $1.endMs }
        var total = 0.0
        var elapsed: UInt64 = 0
        var measured = Tokens()
        for turn in turns {
            guard measured.add(turn.tokens) else { return nil }
            total += turn.costUSD ?? 0
            let (next, overflow) = elapsed.addingReportingOverflow(turn.durationMs ?? 0)
            guard !overflow, total.isFinite else { return nil }
            elapsed = next
        }
        tokens = measured
        durationMs = !turns.isEmpty && turns.allSatisfy { $0.durationMs != nil } ? elapsed : nil
        costUSD = !turns.isEmpty && turns.allSatisfy { $0.costUSD != nil } ? total : nil
    }
}

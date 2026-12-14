import Foundation

/// Ended tool calls in the selected turn report's time window.
public struct AgentTurnCalls: Sendable, Equatable {
    public struct Request: Sendable, Equatable {
        public let hostID: String
        public let request: AgentTurnReport.Request
        public let turn: AgentTurnReport.Turn

        public init?(turn: AgentTurnReport.Turn, in report: AgentTurnReport) {
            guard ChatToolAccess.validID(report.hostID),
                  report.turns.contains(where: { $0 == turn && $0.id.utf8.elementsEqual(turn.id.utf8) }) else { return nil }
            hostID = report.hostID
            request = report.request
            self.turn = turn
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.request == rhs.request && lhs.hostID.utf8.elementsEqual(rhs.hostID.utf8)
                && lhs.turn == rhs.turn && lhs.turn.id.utf8.elementsEqual(rhs.turn.id.utf8)
        }

        var query: BNUsageQuery {
            var query = request.query
            // End times are inclusive, while the host's upper bound is exclusive.
            query.toMs = min(request.toMs, turn.endMs + 1)
            query.filter.append(.with { $0.key = .toolTurn; $0.values = [turn.id] })
            query.groupBy = [.workspace, .chat, .toolTurn, .toolItem, .tool, .toolStatus, .toolApproval, .toolDurationReported]
            return query
        }
    }

    public enum Outcome: String, Sendable {
        case completed, failed, declined, cancelled, unknown
    }

    public enum Approval: String, Sendable {
        case allowOnce = "allow_once", deny, expired, cancelled, unknown
    }

    public struct Call: Identifiable, Equatable, Sendable {
        /// Position in this reply only. Item IDs stay out of the chart.
        public let id: Int
        public let name: String
        public let endMs: UInt64
        public let durationMs: UInt64?
        public let outcome: Outcome
        public let approval: Approval?
    }

    public let request: Request
    public let calls: [Call]

    init?(_ report: BNUsageReport, request: Request) {
        guard !report.cut, report.rows.count <= Limits.usageRowsMax else { return nil }
        let query = request.query
        var seen = Set<Data>()
        var calls: [Call] = []
        for (index, row) in report.rows.enumerated() {
            let keys = row.keys
            guard keys.count == query.groupBy.count,
                  keys[0].utf8.elementsEqual(request.request.workspaceID.utf8),
                  keys[1].utf8.elementsEqual(request.request.chatID.utf8),
                  keys[2].utf8.elementsEqual(request.turn.id.utf8),
                  row.chatID.utf8.elementsEqual(keys[1].utf8), row.turnID.utf8.elementsEqual(keys[2].utf8),
                  keys[3].utf8.count <= Limits.eventNameMaxBytes, ChatToolAccess.validID(keys[3]),
                  seen.insert(Data(keys[3].utf8)).inserted,
                  row.tsMs >= query.fromMs, row.tsMs < query.toMs, row.durationMs <= row.tsMs,
                  row.calls == 1, row.turns == 0, row.sharedTurns == 0, row.costReportedUsd == 0,
                  !row.hasInputNew, !row.hasCacheRead, !row.hasCacheWrite, !row.hasOutput, !row.hasReasoning,
                  let outcome = Outcome(rawValue: keys[5]), row.failures == (outcome == .failed ? 1 : 0)
            else { return nil }
            let approval = Approval(rawValue: keys[6])
            guard approval != nil || keys[6] == "none" else { return nil }
            let duration: UInt64?
            switch keys[7] {
            case "reported": duration = row.durationMs
            case "missing" where row.durationMs == 0: duration = nil
            default: return nil
            }
            calls.append(Call(id: index, name: Self.name(keys[4]), endMs: row.tsMs, durationMs: duration,
                              outcome: outcome, approval: approval))
        }
        self.request = request
        self.calls = calls.sorted { $0.endMs > $1.endMs }
    }

    private static func name(_ value: String) -> String {
        // A tool name must stand on its own. Never render a command or a path.
        guard value.utf8.count <= Limits.toolTitleMax,
              value.wholeMatch(of: /[a-zA-Z][a-zA-Z0-9_-]*/) != nil,
              !BastionID.isValid(value), !ToolCallText.sensitive(value),
              !ToolCallText.sensitive(value.replacingOccurrences(of: "__", with: " ")) else { return "Tool" }
        return value
    }
}

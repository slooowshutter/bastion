import Foundation

/// A snapshot of recorded turns, limited to the branch the owner chose.
public struct AgentBranchReport: Equatable, Sendable {
    public struct Request: Equatable, Sendable {
        public let rootID: String
        public let chatIDs: [String]
        fileprivate let members: [String: Member]
        private let workspaceCreated: UInt64
        private let project: String
        private let day: DateInterval
        private let zone: TimeZone
        private let reference: Date

        fileprivate struct Member: Equatable, Sendable {
            let parent: String
            let lastSeq: UInt64
            let state: BNSessionState
            let started: UInt64?
            let outcome: BNChatTurnOutcome?
            let request: AgentTurnReport.Request
        }

        public init?(root: BNChat, chats: [BNChat], workspace: BNWorkspace, now: Date, calendar: Calendar) {
            guard workspace.state == .ready, !workspace.hasError, workspace.createdMs > 0, workspace.archivedMs == 0,
                  workspace.moveID.isEmpty, workspace.movedMs == 0, workspace.movedToHostID.isEmpty,
                  workspace.workspaceID == root.workspaceID, root.createdMs >= workspace.createdMs,
                  now < .distantFuture, let day = calendar.dateInterval(of: .day, for: now),
                  let start = UInt64(exactly: (day.start.timeIntervalSince1970 * 1_000).rounded()),
                  let end = UInt64(exactly: (now.timeIntervalSince1970 * 1_000).rounded(.down)) else { return nil }

            let byID = Dictionary(grouping: chats, by: \.chatID)
            guard byID[root.chatID] == [root] else { return nil }
            var ancestors = Set<String>()
            var current = root
            while !current.parentChatID.isEmpty {
                guard ancestors.insert(current.chatID).inserted, BastionID.isValid(current.parentChatID),
                      let rows = byID[current.parentChatID], rows.count == 1, let parent = rows.first,
                      parent.workspaceID == root.workspaceID, parent.createdMs >= workspace.createdMs,
                      parent.createdMs <= current.createdMs else { return nil }
                current = parent
            }

            // Breadth first, so that reversing this order gives children before their parent.
            let children = Dictionary(grouping: chats, by: \.parentChatID)
            var queue = [root]
            var members = [String: Member]()
            var next = 0
            while next < queue.count {
                let chat = queue[next]
                next += 1
                guard byID[chat.chatID]?.count == 1, members[chat.chatID] == nil,
                      chat.workspaceID == workspace.workspaceID,
                      let request = AgentTurnReport.Request(chat: chat, fromMs: start, toMs: end) else { return nil }
                members[chat.chatID] = Member(
                    parent: chat.parentChatID, lastSeq: chat.lastSeq, state: chat.state,
                    started: chat.hasTurnStartedMs ? chat.turnStartedMs : nil,
                    outcome: chat.hasLastTurn ? chat.lastTurn : nil, request: request)
                if let direct = children[chat.chatID] {
                    guard direct.count <= Limits.usageRowsMax - queue.count,
                          direct.allSatisfy({ $0.createdMs >= chat.createdMs }) else { return nil }
                    queue += direct.sorted { $0.chatID < $1.chatID }
                }
            }
            self.rootID = root.chatID
            self.chatIDs = queue.map(\.chatID)
            self.members = members
            self.workspaceCreated = workspace.createdMs
            self.project = workspace.projectID
            self.day = day
            self.zone = calendar.timeZone
            self.reference = now
        }

        public func matches(root: BNChat, chats: [BNChat], workspace: BNWorkspace, now: Date, calendar: Calendar) -> Bool {
            now >= reference && now < day.end && calendar.timeZone == zone
                && Self(root: root, chats: chats, workspace: workspace, now: reference, calendar: calendar) == self
        }

        var query: BNUsageQuery? {
            guard var query = members[rootID]?.request.query,
                  let index = query.filter.firstIndex(where: { $0.key == .chat }) else { return nil }
            query.filter[index].values = chatIDs
            return query
        }
    }

    private struct Totals: Equatable, Sendable {
        var count = 0
        var agentTime: UInt64? = 0
        var cost: Double? = 0
        var tokens = AgentTurnReport.Tokens()

        mutating func add(_ value: Totals) -> Bool {
            guard value.count > 0 else { return true }
            guard tokens.add(value.tokens) else { return false }
            count += value.count
            if let time = agentTime, let other = value.agentTime {
                let (total, overflow) = time.addingReportingOverflow(other)
                guard !overflow else { return false }
                agentTime = total
            } else {
                agentTime = nil
            }
            if let amount = cost, let other = value.cost {
                let total = amount + other
                guard total.isFinite else { return false }
                cost = total
            } else {
                cost = nil
            }
            return true
        }

        var summary: String {
            guard count > 0 else { return "No turns reported today." }
            let turns = count == 1 ? "1 reported turn today" : "\(count) reported turns today"
            let duration = LoadedToolCall.formatted(agentTime) ?? "not reported"
            let price = cost.map(WorkspaceSpend.reportedDollars) ?? "not reported"
            return "\(turns) · Agent time \(duration) · Cost \(price)\(tokens.suffix)"
        }
    }

    public let request: Request
    public let hostID: String
    private let individual: [String: Totals]
    private let branches: [String: Totals]

    init?(_ report: BNUsageReport, request: Request, hostID: String) {
        guard !report.cut, report.rows.count <= Limits.usageRowsMax, report.priceCoverage.isEmpty,
              report.dayCoverage.isEmpty, ChatToolAccess.validID(hostID),
              report.rows.allSatisfy({ request.members[$0.chatID] != nil }) else { return nil }
        let rows = Dictionary(grouping: report.rows, by: \.chatID)
        var individual = [String: Totals]()
        var branches = [String: Totals]()
        for id in request.chatIDs.reversed() {
            guard let member = request.members[id] else { return nil }
            var own = Totals()
            if let records = rows[id] {
                let part = BNUsageReport.with { $0.rows = records }
                guard let turns = AgentTurnReport(part, request: member.request, hostID: hostID),
                      turns.turns.allSatisfy({ ($0.durationMs ?? 0) <= $0.endMs - member.request.createdMs }) else { return nil }
                own = Totals(count: turns.turns.count, agentTime: turns.durationMs, cost: turns.costUSD, tokens: turns.tokens)
            }
            individual[id] = own
            var branch = branches[id] ?? Totals()
            guard branch.add(own) else { return nil }
            branches[id] = branch
            if id != request.rootID {
                guard branches[member.parent, default: Totals()].add(branch) else { return nil }
            }
        }
        self.request = request
        self.hostID = hostID
        self.individual = individual
        self.branches = branches
    }

    public func summary(for chatID: String, includingChildren: Bool) -> String? {
        (includingChildren ? branches : individual)[chatID]?.summary
    }
}

import Foundation

/// A snapshot of recorded turns, limited to the branch the owner chose.
public struct AgentBranchReport: Equatable, Sendable {
    public struct Request: Equatable, Sendable {
        public let rootID: String
        public let chatIDs: [String]
        fileprivate let members: [String: Member]
        private let workspaceCreated: UInt64
        private let project: String
        private let branch: Data?
        let interval: Range<UInt64>
        private let day: Day?
        fileprivate var today: Bool { day != nil }

        private struct Day: Equatable, Sendable {
            let bounds: DateInterval
            let zone: TimeZone
            let reference: Date
        }

        fileprivate struct Member: Equatable, Sendable {
            let parent: String
            let agent: Data?
            let session: Data?
            let lastSeq: UInt64
            let state: BNSessionState
            let started: UInt64?
            let outcome: BNChatTurnOutcome?
            let request: AgentTurnReport.Request
        }

        public init?(root: BNChat, chats: [BNChat], workspace: BNWorkspace, now: Date, calendar: Calendar) {
            guard now < .distantFuture, let day = calendar.dateInterval(of: .day, for: now),
                  let start = UInt64(exactly: (day.start.timeIntervalSince1970 * 1_000).rounded()),
                  let end = UInt64(exactly: (now.timeIntervalSince1970 * 1_000).rounded(.down)), start < end else { return nil }
            self.init(root: root, chats: chats, workspace: workspace, interval: start..<end,
                      day: Day(bounds: day, zone: calendar.timeZone, reference: now))
        }

        public init?(root: BNChat, chats: [BNChat], workspace: BNWorkspace, interval: Range<UInt64>) {
            self.init(root: root, chats: chats, workspace: workspace, interval: interval, day: nil)
        }

        private init?(root: BNChat, chats: [BNChat], workspace: BNWorkspace, interval: Range<UInt64>, day: Day?) {
            let start = interval.lowerBound
            let end = interval.upperBound
            guard workspace.state == .ready, !workspace.hasError, workspace.createdMs > 0, workspace.archivedMs == 0,
                  workspace.moveID.isEmpty, workspace.movedMs == 0, workspace.movedToHostID.isEmpty,
                  workspace.workspaceID == root.workspaceID, root.createdMs >= workspace.createdMs,
                  root.createdMs < end else { return nil }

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
                      chat.workspaceID == workspace.workspaceID else { return nil }
                if let direct = children[chat.chatID] {
                    guard direct.count <= Limits.usageRowsMax - queue.count,
                          direct.allSatisfy({ $0.createdMs >= chat.createdMs }) else { return nil }
                    queue += direct.sorted { $0.chatID < $1.chatID }
                }
                // Validate the whole tree, but later chats cannot have contributed to an earlier report.
                if day == nil && chat.createdMs >= end {
                    guard BastionID.isValid(chat.chatID), BranchHistory.validTime(chat.createdMs) else { return nil }
                    continue
                }
                guard let request = AgentTurnReport.Request(chat: chat, fromMs: start, toMs: end) else { return nil }
                members[chat.chatID] = Member(
                    parent: chat.parentChatID, agent: day == nil ? Data(chat.agent.utf8) : nil,
                    session: day == nil ? Data(chat.nativeSessionID.utf8) : nil,
                    lastSeq: chat.lastSeq, state: chat.state,
                    started: chat.hasTurnStartedMs ? chat.turnStartedMs : nil,
                    outcome: chat.hasLastTurn ? chat.lastTurn : nil, request: request)
            }
            self.rootID = root.chatID
            self.chatIDs = queue.compactMap { members[$0.chatID]?.request.chatID }
            self.members = members
            self.workspaceCreated = workspace.createdMs
            self.project = workspace.projectID
            self.branch = day == nil ? Data(workspace.branch.utf8) : nil
            self.interval = interval
            self.day = day
        }

        public func matches(root: BNChat, chats: [BNChat], workspace: BNWorkspace, now: Date, calendar: Calendar) -> Bool {
            guard let day else { return false }
            return now >= day.reference && now < day.bounds.end && calendar.timeZone == day.zone
                && Self(root: root, chats: chats, workspace: workspace, now: day.reference, calendar: calendar) == self
        }

        func contains(_ request: AgentTurnReport.Request, parent: String) -> Bool {
            guard let member = members[request.chatID] else { return false }
            return member.request == request && member.parent == parent
        }

        // A branch read may start at a child, but a fleet must contain complete families.
        func leadWorkspace(onDayOf first: Self) -> (id: String, project: String, created: UInt64)? {
            guard day != nil, day == first.day, interval == first.interval,
                  let root = members[rootID], root.parent.isEmpty,
                  members.count == chatIDs.count, BastionID.isValid(project) else { return nil }
            return (root.request.workspaceID, project, workspaceCreated)
        }

        var query: BNUsageQuery? {
            guard var query = members[rootID]?.request.query,
                  let index = query.filter.firstIndex(where: { $0.key == .chat }) else { return nil }
            if day == nil { query.fromMs = interval.lowerBound }
            query.filter[index].values = chatIDs
            return query
        }
    }

    struct Totals: Equatable, Sendable {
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

        func summary(today: Bool) -> String {
            let period = today ? "today" : "this period"
            guard count > 0 else { return "No turns reported \(period)." }
            let turns = count == 1 ? "1 reported turn \(period)" : "\(count) reported turns \(period)"
            let duration = LoadedToolCall.formatted(agentTime) ?? "not reported"
            let price = cost.map(WorkspaceSpend.reportedDollars) ?? "not reported"
            return "\(turns) · Agent time \(duration) · Cost \(price)\(tokens.suffix)"
        }
    }

    public let request: Request
    public let hostID: String
    private let individual: [String: Totals]
    private let branches: [String: Totals]
    var leadTotals: Totals? { branches[request.rootID] }

    init?(_ report: BNUsageReport, request: Request, hostID: String) {
        guard !report.cut, report.rows.count <= Limits.usageRowsMax, report.priceCoverage.isEmpty,
              report.dayCoverage.isEmpty, report.workspaceModels.isEmpty, ChatToolAccess.validID(hostID),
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
        (includingChildren ? branches : individual)[chatID]?.summary(today: request.today)
    }
}

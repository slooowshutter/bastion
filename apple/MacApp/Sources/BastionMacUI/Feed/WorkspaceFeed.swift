import BastionKit
import Foundation

/// A snapshot, not an audit log. A host keeps a chat's start and most recent activity.
struct WorkspaceFeed: Equatable {
    enum Layout: String, CaseIterable {
        case timeline = "Timeline", log = "Log", cards = "Cards", byChat = "By chat"
        case report = "Report", lanes = "Lanes"

        /// The Feed's saved identifiers stay independent of the picker labels.
        var preferenceID: String {
            switch self {
            case .timeline: "timeline"
            case .log: "log"
            case .cards: "cards"
            case .byChat: "by-chat"
            case .report: "report"
            case .lanes: "lanes"
            }
        }
    }

    enum Filter: String, CaseIterable {
        case all = "All", agents = "Agents", code = "Code", checks = "Checks"

        func includes(_ event: Event) -> Bool { self == .all || event.filter == self }
    }

    struct Event: Identifiable, Equatable {
        let id: String
        var ms: UInt64
        let filter: Filter
        let symbol: String
        let title: String
        var detail = ""
        var agent: DashboardAgent?
        var chatID: String?
        var pending = false
        var request: FeedWait?
        var turn: WorkspaceTurnReport.Record?
        var commit = false

        // A row's display words and identifier are never evidence of what happened.
        enum Fact: Equatable {
            case chatStart, answeredTest, ambiguous
            case observed(BNWorkspaceActivityKind)
            case commit(index: Int, sha: String)
        }
        var fact: Fact?

        var observed: Bool {
            if case .observed = fact { return true }
            return false
        }

        var date: Date? {
            guard commit || observed || ms >= DashboardState.knownFrom else { return nil }
            return Date(timeIntervalSince1970: Double(ms) / 1000)
        }
    }

    struct Day: Identifiable {
        let id: Date?
        let events: [Event]

        var label: String { id?.formatted(date: .abbreviated, time: .omitted) ?? "Time unknown" }

        var lanes: [Lane] {
            Dictionary(grouping: events, by: \.chatID).map { Lane(id: $0.key, events: $0.value) }
                .sorted { ($0.id ?? "") < ($1.id ?? "") }
        }

        func revealing(_ event: Event, under filter: Filter) -> Filter? {
            guard events.contains(event) else { return nil }
            return filter.includes(event) ? filter : .all
        }
    }

    struct Lane: Identifiable {
        let id: String?
        let events: [Event]
        var title: String { id == nil ? "Workspace" : events.first?.title ?? "New chat" }
        var status: DashboardAgent.Status? { events.first?.agent?.status }
        var caption: String { status.map { "\(title) · Now \($0.word)" } ?? title }

        /// A finite number of hit areas even for a burst of simultaneous test reports.
        func marks(from start: UInt64, to end: UInt64, columns: Int) -> [(column: Int, events: [Event])] {
            let last = max(0, columns - 1)
            var buckets: [Int: [Event]] = [:]
            for (index, event) in events.enumerated() {
                let position: Double
                if event.date == nil {
                    position = Double(index + 1) / Double(events.count + 1)
                } else if start < end {
                    position = Double(min(end, max(start, event.ms)) - start) / Double(end - start)
                } else {
                    position = 0.5
                }
                buckets[Int((Double(last) * position).rounded()), default: []].append(event)
            }
            return buckets.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        }
    }

    struct Group: Identifiable {
        let id: String?
        let title: String
        let status: DashboardAgent.Status?
        let waiting: [Event]
        let days: [Day]
    }

    let key: ReviewController.Key
    let name: String
    let context: String
    let progress: BNWorkspaceProgress?
    let createdMs: UInt64
    let branch: BranchHistory.Request?
    let recentRequest: RecentWorkspaceActivity.Request?
    var stage: String { progress.map(WorkspaceStages.line) ?? "" }
    // A replacement session can leave every visible word in the Feed unchanged.
    var chatTargets: [String: DashboardAgentTarget] = [:]
    var waiting: [Event] = []
    var history: [Event] = []

    init?(selection: WorkSelection?, hosts: [WorkHost], agents: [DashboardAgent]) {
        guard let selection, let host = hosts.first(where: { $0.chip.id == selection.hostID }),
              let space = host.work.workspaces.first(where: { $0.workspaceID == selection.workspace.workspaceID }),
              space.state == .ready, !host.work.isChiefWorkspace(space.workspaceID) else { return nil }
        let workspaceID = space.workspaceID
        key = ReviewController.Key(hostID: host.chip.id, workspaceID: workspaceID)
        name = WorkspaceHeader.title(space)
        let project = host.work.projects.first { $0.projectID == space.projectID }
        branch = project.flatMap { BranchHistory.Request(workspace: space, project: $0) }
        recentRequest = project.flatMap { RecentWorkspaceActivity.Request(workspace: space, project: $0) }
        context = [project?.name ?? "", host.chip.name, space.branch].filter { !$0.isEmpty }.joined(separator: " · ")
        progress = WorkspaceStages.progress(ofWorkspace: workspaceID, in: host.work)
        createdMs = space.createdMs
        history.append(Event(id: "created", ms: space.createdMs, filter: .code, symbol: "folder.badge.plus", title: "Workspace created"))

        let targets = Dictionary(agents.filter { $0.hostID == host.chip.id && $0.workspaceID == workspaceID }
            .map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let chatCounts = Dictionary(host.work.chats.map { ($0.chatID, 1) }, uniquingKeysWith: +)
        for chat in host.work.chats where chat.workspaceID == workspaceID {
            let agent = targets[chat.chatID]
            let title = chat.title.isEmpty ? "New chat" : chat.title
            let kind = AgentKinds.name(ofAgent: chat.agent, in: host.work.agents)
            let start = ["Chat started", kind, chat.activeMs > chat.createdMs ? "" : agent?.status.word ?? ""]
            history.append(Event(id: "start/" + chat.chatID, ms: chat.createdMs, filter: .agents,
                                 symbol: "bubble.left", title: title, detail: start.filter { !$0.isEmpty }.joined(separator: " · "),
                                 agent: agent, chatID: chat.chatID,
                                 fact: !chat.chatID.isEmpty && chatCounts[chat.chatID] == 1 ? .chatStart : .ambiguous))
            if let agent, agent.status.needsOwner {
                waiting.append(Event(id: "wait/" + chat.chatID, ms: agent.waitsSinceMs ?? 0, filter: .agents,
                                     symbol: "hand.raised", title: title, detail: agent.status.word, agent: agent, chatID: chat.chatID, pending: true))
            }
            if chat.activeMs > chat.createdMs {
                let detail = ["Latest activity", kind, agent?.status.word ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                history.append(Event(id: "activity/" + chat.chatID, ms: chat.activeMs, filter: .agents,
                                     symbol: "waveform.path", title: title, detail: detail, agent: agent, chatID: chat.chatID))
            }
        }

        if let progress {
            let changes = lineChanges
            if !changes.isEmpty || !stage.isEmpty {
                history.append(Event(id: "progress", ms: progress.updatedMs, filter: .code, symbol: "chevron.left.forwardslash.chevron.right",
                                     title: "Latest workspace update", detail: changes))
            }
            let testCounts = Dictionary(progress.tests.map { ($0.id, 1) }, uniquingKeysWith: +)
            for (index, test) in progress.tests.enumerated() {
                let title = test.title.isEmpty ? "Workspace test" : test.title
                var event = Event(id: "test/\(index)/\(test.id)", ms: test.answeredMs, filter: .checks, symbol: "checklist", title: title)
                if NeedsYouTest.isOpen(test) {
                    event.detail = "Ready to test"
                    event.pending = true
                    waiting.append(event)
                } else {
                    switch test.answer {
                    case .works: event.detail = "Works"
                    case .doesNotWork: event.detail = "Does not work"
                    case .later: event.detail = "Later"
                    default: continue
                    }
                    event.fact = !test.id.isEmpty && testCounts[test.id] == 1 ? .answeredTest : .ambiguous
                    history.append(event)
                }
            }
        }
        history.sort { $0.ms == $1.ms ? $0.id < $1.id : $0.ms > $1.ms }
    }

    var lineChanges: String {
        guard let progress else { return "" }
        var changes: [String] = []
        if progress.hasLinesAdded { changes.append("+\(progress.linesAdded)") }
        if progress.hasLinesRemoved { changes.append("−\(progress.linesRemoved)") }
        return changes.joined(separator: "  ")
    }

    func count(_ filter: Filter) -> Int {
        history.count(where: filter.includes) + waiting.count(where: filter.includes)
    }

    static func summary(_ events: [Event]) -> String {
        let count = Set(events.compactMap(\.chatID)).count
        return "\(count) \(count == 1 ? "chat" : "chats") · \(events.count) \(events.count == 1 ? "event" : "events")"
    }

    func ageLine(now: Date) -> String {
        var words: [String] = []
        let nowMs = WorkspaceStages.ms(now)
        if createdMs >= DashboardState.knownFrom, createdMs <= nowMs {
            words.append("Started \(NeedsYouWords.span(now.timeIntervalSince1970 - Double(createdMs) / 1000)) ago")
        }
        if let latest = history.first(where: { !$0.commit }), latest.ms > createdMs, latest.ms <= nowMs, let date = latest.date {
            words.append("Updated \(NeedsYouWords.span(now.timeIntervalSince(date))) ago")
        }
        return words.joined(separator: " · ")
    }

    func days(_ filter: Filter, calendar: Calendar = .current) -> [Day] {
        Self.days(history.filter(filter.includes), calendar: calendar)
    }

    func laneDays(calendar: Calendar = .current) -> [Day] {
        let events = (history + waiting).sorted {
            if $0.ms != $1.ms { return $0.ms > $1.ms }
            if $0.observed || $1.observed { return !$0.observed }
            return $0.id < $1.id
        }
        return Self.days(events, calendar: calendar)
    }

    private static func days(_ events: [Event], calendar: Calendar) -> [Day] {
        Dictionary(grouping: events) { $0.date.map { calendar.startOfDay(for: $0) } }
            .map { Day(id: $0.key, events: $0.value) }
            .sorted { ($0.id ?? .distantPast) > ($1.id ?? .distantPast) }
    }

    /// Keep chats with the same title distinct even when their rail dots have not arrived.
    func groups(_ filter: Filter, calendar: Calendar = .current) -> [Group] {
        let events = Dictionary(grouping: history.filter(filter.includes), by: \.chatID)
        let waits = Dictionary(grouping: waiting.filter(filter.includes), by: \.chatID)
        let ids = Set(events.keys).union(waits.keys).sorted { lhs, rhs in
            guard let lhs else { return rhs != nil }
            guard let rhs else { return false }
            let first = events[lhs]?.last?.ms ?? 0
            let second = events[rhs]?.last?.ms ?? 0
            return first == second ? lhs < rhs : first < second
        }
        return ids.map { id in
            let rows = events[id] ?? []
            return Group(id: id, title: id == nil ? "Workspace" : rows.first?.title ?? "New chat",
                         status: rows.first?.agent?.status, waiting: waits[id] ?? [], days: Self.days(rows, calendar: calendar))
        }
    }

    func contains(_ agent: DashboardAgent) -> Bool {
        agent.hostID == key.hostID && agent.workspaceID == key.workspaceID && history.contains { $0.agent?.id == agent.id }
    }
}

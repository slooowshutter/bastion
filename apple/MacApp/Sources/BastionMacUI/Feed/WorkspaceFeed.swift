import BastionKit
import Foundation

/// A snapshot, not an audit log. A host keeps a chat's start and most recent activity.
struct WorkspaceFeed: Equatable {
    enum Filter: String, CaseIterable {
        case all = "All", agents = "Agents", code = "Code", checks = "Checks"
    }

    struct Event: Identifiable, Equatable {
        let id: String
        let ms: UInt64
        let filter: Filter
        let symbol: String
        let title: String
        var detail = ""
        var agent: DashboardAgent?

        var date: Date? {
            guard ms >= DashboardState.knownFrom else { return nil }
            return Date(timeIntervalSince1970: Double(ms) / 1000)
        }
    }

    struct Day: Identifiable {
        let id: Date?
        let events: [Event]
    }

    let key: ReviewController.Key
    let name: String
    let context: String
    let stage: String
    var waiting: [Event] = []
    var history: [Event] = []

    init?(selection: WorkSelection?, hosts: [WorkHost], agents: [DashboardAgent]) {
        guard let selection, let host = hosts.first(where: { $0.chip.id == selection.hostID }),
              let space = host.work.workspaces.first(where: { $0.workspaceID == selection.workspace.workspaceID }),
              space.state == .ready, !host.work.isChiefWorkspace(space.workspaceID) else { return nil }
        let workspaceID = space.workspaceID
        key = ReviewController.Key(hostID: host.chip.id, workspaceID: workspaceID)
        name = WorkspaceHeader.title(space)
        context = [selection.project?.name ?? "", host.chip.name, space.branch].filter { !$0.isEmpty }.joined(separator: " · ")
        let progress = WorkspaceStages.progress(ofWorkspace: workspaceID, in: host.work)
        stage = progress.map(WorkspaceStages.line) ?? ""
        history.append(Event(id: "created", ms: space.createdMs, filter: .code, symbol: "folder.badge.plus", title: "Workspace created"))

        let targets = Dictionary(agents.filter { $0.hostID == host.chip.id && $0.workspaceID == workspaceID }
            .map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for chat in host.work.chats where chat.workspaceID == workspaceID {
            let agent = targets[chat.chatID]
            let title = chat.title.isEmpty ? "New chat" : chat.title
            let kind = AgentKinds.name(ofAgent: chat.agent, in: host.work.agents)
            history.append(Event(id: "start/" + chat.chatID, ms: chat.createdMs, filter: .agents,
                                 symbol: "bubble.left", title: title, detail: "Chat started · " + kind, agent: agent))
            if let agent, agent.status.needsOwner {
                waiting.append(Event(id: "wait/" + chat.chatID, ms: agent.waitsSinceMs ?? 0, filter: .agents,
                                     symbol: "hand.raised", title: title, detail: agent.status.word, agent: agent))
            }
            if chat.activeMs > chat.createdMs {
                let detail = ["Latest activity", kind, agent?.status.word ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                history.append(Event(id: "activity/" + chat.chatID, ms: chat.activeMs, filter: .agents,
                                     symbol: "waveform.path", title: title, detail: detail, agent: agent))
            }
        }

        if let progress {
            var changes: [String] = []
            if progress.hasLinesAdded { changes.append("+\(progress.linesAdded)") }
            if progress.hasLinesRemoved { changes.append("−\(progress.linesRemoved)") }
            if !changes.isEmpty || !stage.isEmpty {
                history.append(Event(id: "progress", ms: progress.updatedMs, filter: .code, symbol: "chevron.left.forwardslash.chevron.right",
                                     title: "Latest workspace update", detail: changes.joined(separator: "  ")))
            }
            for (index, test) in progress.tests.enumerated() {
                let title = test.title.isEmpty ? "Workspace test" : test.title
                var event = Event(id: "test/\(index)", ms: test.answeredMs, filter: .checks, symbol: "checklist", title: title)
                if NeedsYouTest.isOpen(test) {
                    event.detail = "Ready to test"
                    waiting.append(event)
                } else {
                    switch test.answer {
                    case .works: event.detail = "Works"
                    case .doesNotWork: event.detail = "Does not work"
                    case .later: event.detail = "Later"
                    default: continue
                    }
                    history.append(event)
                }
            }
        }
        history.sort { $0.ms == $1.ms ? $0.id < $1.id : $0.ms > $1.ms }
    }

    func days(_ filter: Filter, calendar: Calendar = .current) -> [Day] {
        let events = history.filter { filter == .all || $0.filter == filter }
        return Dictionary(grouping: events) { $0.date.map { calendar.startOfDay(for: $0) } }
            .map { Day(id: $0.key, events: $0.value) }
            .sorted { ($0.id ?? .distantPast) > ($1.id ?? .distantPast) }
    }

    func contains(_ agent: DashboardAgent) -> Bool {
        agent.hostID == key.hostID && agent.workspaceID == key.workspaceID && history.contains { $0.agent?.id == agent.id }
    }
}

import BastionKit
import SwiftUI

/// A pending input uses the running transcript style, but is not evidence that a tool started.
struct AgentsToolActivity: Equatable, Sendable {
    let status: ToolLineStatus
    let pending: Bool
    let duration: String?

    init(_ call: LoadedToolCall) {
        status = call.line.status
        pending = call.pending
        duration = call.duration
    }

    var running: Bool { status == .running && !pending }
    var failed: Bool { status == .failed || status == .declined }
    var word: String {
        if pending { return "Pending" }
        return running ? "Running" : status.label.capitalized
    }

    var label: String { duration.map { "\(word) · \($0)" } ?? word }
}

extension AgentsTool {
    var summary: String {
        if running > 0 { return running == 1 ? "Running" : "\(running) running" }
        if latest.status == .done, let duration = latest.duration { return "Last call \(duration)" }
        return latest.word
    }
}

/// Keep navigation inside the focused group. A menu or key must never follow an
/// old row to a new host or to a different branch of the team.
@MainActor
struct AgentsFamily {
    let members: [DashboardAgent]
    let front: DashboardAgent
    private let identities: [DashboardAgentTarget?]
    private let project: AgentsProject.ID?

    init(lead: DashboardAgent, front: DashboardAgent, model: DashboardModel, link: AgentsLink) {
        members = [lead] + lead.children
        self.front = front
        identities = members.map { model.destination(for: $0) }
        project = link.projectID
    }

    func neighbor(of focused: String?, key: KeyEquivalent, modifiers: EventModifiers, rtl: Bool) -> DashboardAgent? {
        guard modifiers.intersection([.command, .option, .shift, .control]).isEmpty, let focused,
              let index = members.firstIndex(where: { $0.id == focused }) else { return nil }
        switch key {
        case .home: return members.first
        case .end: return members.last
        case .leftArrow, .rightArrow, .upArrow, .downArrow:
            let previous = key == .upArrow || key == (rtl ? .rightArrow : .leftArrow)
            return members[(index + (previous ? members.count - 1 : 1)) % members.count]
        default: return nil
        }
    }

    func canSelect(_ member: DashboardAgent, model: DashboardModel, link: AgentsLink) -> Bool {
        guard model.page == .agents, link.arming.onScreen, !model.needsYou.windowHidden, !model.needsYou.cover.covered,
              let owner = model.owner, let dashboard = owner.dashboard, dashboard.isInFront || dashboard.isInHome,
              let chat = owner.chat, link.chat === chat, link.projectID == project, link.pinned == front.id,
              project == nil || project == member.project?.id, member.hostID == front.hostID,
              member.workspaceID == front.workspaceID, member.project?.id == front.project?.id,
              Set(members.map(\.id)).count == members.count,
              model.destination(for: member) != nil, model.destination(for: front) != nil else { return false }
        let current = model.read()
        let work = model.agentDestinations()
        let chats = DashboardAgentTarget.targets(chat.hosts(), chat: chat, fixture: model.isFixture)
        for state in [model.state, current] {
            guard let lead = AgentsData.lead(of: front.id, in: state) else { return false }
            let team = [lead] + lead.children
            guard team.map(\.id) == members.map(\.id), team.map({ model.destination(for: $0) }) == identities,
                  team.map({ work[$0.id] }) == identities, team.map({ chats[$0.id] }) == identities,
                  state.all.count(where: { $0.id == member.id }) == 1 else { return false }
        }
        return members.contains(where: { AgentsLink.shown($0) == AgentsLink.shown(member) })
    }
}

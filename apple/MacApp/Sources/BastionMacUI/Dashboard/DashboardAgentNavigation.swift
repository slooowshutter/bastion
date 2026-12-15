import AppKit
import BastionKit
import SwiftUI

/// A dashboard row can outlive its host connection, or a chat replaced under the same ID.
/// Keep the address and birth of each record, without retaining connections or transcripts.
struct DashboardAgentTarget: Equatable {
    let shown: ShownChat
    let project: AgentsProject.ID
    let controller: ObjectIdentifier
    let connection: ObjectIdentifier?
    let projectCreated: UInt64
    let workspaceCreated: UInt64
    let chatCreated: UInt64
    let kind: String
    let parent: String
    let session: String

    func matches(_ record: BNChat) -> Bool {
        record.chatID == shown.chatID && record.workspaceID == shown.workspaceID && record.createdMs == chatCreated
            && record.agent == kind && record.parentChatID == parent && record.nativeSessionID == session
    }

    /// Build once per snapshot. DashboardState has already folded duplicate chat IDs for display.
    @MainActor static func targets(_ hosts: [WorkHost], chat: ChatController, fixture: Bool) -> [String: Self] {
        var targets: [String: Self] = [:]
        let machines = Dictionary(grouping: hosts, by: \.chip.id)
        let chats = Dictionary(grouping: hosts.flatMap(\.work.chats), by: \.chatID)
        for host in hosts {
            let id = host.chip.id
            let link = chat.connection(id)
            guard !id.isEmpty, machines[id]?.count == 1, chat.isReady(id), link != nil || fixture else { continue }
            let projects = Dictionary(grouping: host.work.projects, by: \.projectID)
            let workspaces = Dictionary(grouping: host.work.workspaces, by: \.workspaceID)
            for record in host.work.chats {
                guard !record.chatID.isEmpty, chats[record.chatID]?.count == 1, !record.workspaceID.isEmpty,
                      let rows = workspaces[record.workspaceID], rows.count == 1, let row = rows.first,
                      row.state == .ready, row.archivedMs == 0, !row.projectID.isEmpty,
                      let matches = projects[row.projectID], matches.count == 1, let project = matches.first, !project.chief else { continue }
                targets[record.chatID] = Self(
                    shown: ShownChat(hostID: id, workspaceID: row.workspaceID, chatID: record.chatID),
                    project: .init(hostID: id, projectID: project.projectID), controller: ObjectIdentifier(chat),
                    connection: link.map(ObjectIdentifier.init), projectCreated: project.createdMs, workspaceCreated: row.createdMs,
                    chatCreated: record.createdMs, kind: record.agent, parent: record.parentChatID, session: record.nativeSessionID)
            }
        }
        return targets
    }
}

extension DashboardModel {
    /// Models used outside a dock window have no separate presentation to validate.
    var allowsDashboardAction: Bool { owner?.dashboard?.allowsPresentationAction ?? true }

    func agentDestinations() -> [String: DashboardAgentTarget] {
        guard let owner, owner.dashboard?.allowsPresentationAction != false, let chat = owner.chat else { return [:] }
        return DashboardAgentTarget.targets(owner.work?.hosts() ?? chat.hosts(), chat: chat, fixture: isFixture)
    }

    func destination(for agent: DashboardAgent) -> DashboardAgentTarget? {
        guard let target = agentTargets[agent.id], target.shown == AgentsLink.shown(agent),
              target.project == agent.project?.id, target.parent == (agent.parentID ?? "") else { return nil }
        return target
    }

    func currentAgent(_ agent: DashboardAgent, target: DashboardAgentTarget)
        -> (DashboardState, DashboardAgent, DashboardAgent, ChatController)?
    {
        guard !needsYou.windowHidden, !needsYou.cover.covered, let owner, let dashboard = owner.dashboard,
              dashboard.allowsPresentationAction, dashboard.isInFront || dashboard.isInHome, let chat = owner.chat,
              target == destination(for: agent), agentDestinations()[agent.id] == target,
              DashboardAgentTarget.targets(chat.hosts(), chat: chat, fixture: isFixture)[agent.id] == target,
              chat.movedReason(of: target.shown) == nil else { return nil }
        if let held = chat.heldState(ofChat: agent.id, onHost: agent.hostID), !target.matches(held.chat) { return nil }

        let current = read()
        guard let live = AgentsData.agent(agent.id, in: current), destination(for: live) == target,
              AgentsData.lead(of: agent.id, in: current)?.project?.id == target.project,
              let drawn = AgentsData.agent(agent.id, in: state), destination(for: drawn) == target,
              state.all.count(where: { $0.id == agent.id }) == 1, current.all.count(where: { $0.id == agent.id }) == 1 else { return nil }
        return (current, drawn, live, chat)
    }

    func openFailedChat(_ agent: DashboardAgent, from menu: NSMenu, observed: AtWorkFailure) {
        guard activeAtWorkMenu === menu else { return }
        activeAtWorkMenu = nil
        guard let (_, drawn, live, _) = currentAgent(agent, target: observed.target),
              [drawn, live].allSatisfy({ $0.status == .failed && $0.lastTurn == agent.lastTurn
                  && $0.name == agent.name && $0.task == agent.task && $0.model == agent.model }),
              AtWorkFailure(live, in: self) == observed else { return }
        openChat(live)
    }

    func openAgent(_ agent: DashboardAgent, target: DashboardAgentTarget?, from machine: DashboardMachinesSource? = nil,
                   atWork: NSMenu? = nil, inChat: Bool = false, activity: DashboardMachineActivity? = nil) {
        if let atWork {
            guard activeAtWorkMenu === atWork else { return }
            activeAtWorkMenu = nil
        }
        guard let target, let (current, drawn, live, chat) = currentAgent(agent, target: target) else { return }
        if atWork != nil {
            guard agent.status == .needsYou || agent.status == .running,
                  [drawn, live].allSatisfy({ $0.status == agent.status && $0.name == agent.name && $0.task == agent.task }) else { return }
        } else if let machine {
            let facts = machine.facts()
            let matches = facts.filter { $0.id == agent.hostID }
            let hosts = machine.hosts()
            guard page == .machines, artifacts == nil, DashboardMachinesSource.of(self) === machine,
                  DashboardAgentTarget.targets(hosts, chat: chat, fixture: isFixture)[agent.id] == target,
                  matches.count == 1, matches.first?.workspaces != nil else { return }
            if let activity {
                guard activity.includes(live, in: current, model: self, source: machine, facts: facts, hosts: hosts),
                      [drawn, live].allSatisfy({ $0.status == agent.status && $0.name == agent.name && $0.model == agent.model
                          && $0.task == agent.task }) else { return }
            } else {
                guard current.leads.first(where: { $0.hostID == agent.hostID && $0.workspaceID == agent.workspaceID })?.id == agent.id else { return }
            }
        } else {
            guard page == .overview, layout() == .classic, !showingProjects, shownLeads.contains(where: { $0.id == agent.id }) else { return }
        }
        if inChat {
            openChat(live)
            return
        }
        let link = AgentsLink.of(self)
        if link.projectID != nil { link.focus(target.project) }
        guard link.pin(live, in: current) else { return }
        link.runToReveal = target.shown
        page = .agents
    }
}

/// A dedicated button keeps the workspace's chat action and Agents navigation separate.
struct DashboardOpenAgent: View {
    @ObservedObject var model: DashboardModel
    let agent: DashboardAgent
    var machine: DashboardMachinesSource? = nil
    var activity: DashboardMachineActivity? = nil
    @State private var visible = false

    var body: some View {
        let target = model.destination(for: agent)
        let placement = model.owner?.dashboard?.placement
        let label = "Open \(agent.name) in Agents"
        let action = { [visit = model.overviewVisit] in
            guard machine != nil || model.acceptsOverviewAction(visit) else { return }
            if visible, placement == model.owner?.dashboard?.placement {
                model.openAgent(agent, target: target, from: machine, activity: activity)
            }
        }
        Button(action: action) {
            Image(systemName: "arrow.up.right.square")
                .font(model.look.ui(DashboardMetrics.nameFont))
                .foregroundStyle(model.look.accent)
                .frame(width: DashboardMetrics.tile, height: DashboardMetrics.tile)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { Button("Open in Agents", action: action) }
        .help(target == nil ? "This agent is unavailable." : label)
        .accessibilityLabel(label)
        .accessibilityIdentifier("dash-open-agent-\(machine == nil ? "timeline" : "machine")-\(agent.id)")
        .disabled(target == nil)
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }
}

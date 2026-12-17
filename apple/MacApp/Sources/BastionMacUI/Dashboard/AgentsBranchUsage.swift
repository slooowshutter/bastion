import BastionKit
import SwiftUI

/// A read belongs to the selected agent's visit. The tree and detail share its one snapshot.
struct AgentsBranchRead {
    let id = UUID()
    let target: AgentsTurnsTarget
    let generation: Int
    let request: AgentBranchReport.Request
    private let members: [String: DashboardAgentTarget]
    private let placement: UUID
    private let visit: UUID
    var report: AgentBranchReport?
    var failure: String?
    var pending: Bool { report == nil && failure == nil }

    @MainActor init?(_ agent: DashboardAgent, in model: DashboardModel, link: AgentsLink,
                     target: AgentsTurnsTarget, generation: Int) {
        guard !agent.isChief, let board = model.owner?.dashboard,
              target.request(agent, in: model, link: link) != nil,
              let work = model.registeredApp()?.hosts[agent.hostID]?.work,
              let space = work.workspaces.first(where: { $0.workspaceID == agent.workspaceID }),
              let root = work.chats.first(where: { $0.chatID == agent.id }) else { return nil }
        guard let request = AgentBranchReport.Request(root: root, chats: work.chats, workspace: space,
                                                       now: model.clock(), calendar: target.calendar) else { return nil }
        self.request = request
        let ids = Set(request.chatIDs)
        members = model.agentTargets.filter { ids.contains($0.key) }
        self.target = target
        self.generation = generation
        placement = board.placement
        visit = model.overviewVisit
        guard matches(in: model, link: link) else { return nil }
    }

    /// Safe during layout. Only the explicit click and its reply also hit-test the page.
    @MainActor func matches(in model: DashboardModel, link: AgentsLink) -> Bool {
        let identity = target.access.identity
        guard model.page == .agents, visit == model.overviewVisit,
              let board = model.owner?.dashboard, board.placement == placement, board.canOpenWindow,
              target.connected(in: model), let app = model.registeredApp(),
              let work = app.hosts[identity.shown.hostID]?.work,
              let space = work.workspaces.first(where: { $0.workspaceID == identity.shown.workspaceID }),
              let root = work.chats.first(where: { $0.chatID == request.rootID }),
              let agent = AgentsData.agent(root.chatID, in: model.state), !agent.isChief,
              AgentsTurnsTarget(agent, in: model, link: link) == target,
              target.access.displayedConnection(in: model, link: link) === target.mac.connection,
              members.count == request.chatIDs.count,
              request.matches(root: root, chats: work.chats, workspace: space, now: model.clock(), calendar: target.calendar)
        else { return false }

        let live = DashboardAgentTarget.targets(app.chat.hosts(), chat: app.chat, fixture: false)
        for record in work.chats {
            guard let shown = members[record.chatID] else { continue }
            guard model.agentTargets[record.chatID] == shown, live[record.chatID] == shown,
                  shown.project == identity.project, shown.connection == identity.connection,
                  Self.current(record, as: shown, in: app) else { return false }
        }
        return true
    }

    @MainActor static func current(_ record: BNChat, as target: DashboardAgentTarget, in app: AppModel) -> Bool {
        let hostID = target.shown.hostID
        guard target.matches(record), !app.chat.isBehind(ofChat: record.chatID, onHost: hostID) else { return false }
        guard let held = app.chat.heldState(ofChat: record.chatID, onHost: hostID) else { return true }
        return target.matches(held.chat) && held.lastSeq == record.lastSeq && held.sessionState == record.state
    }

    @MainActor func current(in model: DashboardModel, link: AgentsLink) async -> Bool {
        let generation = await target.mac.connection.chatActionGeneration
        return !Task.isCancelled && model.branchUsage?.id == id && generation == self.generation
            && matches(in: model, link: link) && target.access.current(in: model, link: link) === target.mac.connection
    }
}

struct AgentsBranchUsage: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var link: AgentsLink
    let agent: DashboardAgent
    let target: AgentsTurnsTarget
    let generation: Int
    @State private var active: UUID?

    var body: some View {
        let read = model.branchUsage.flatMap {
            $0.id == active && $0.target == target && $0.generation == generation && $0.matches(in: model, link: link) ? $0 : nil
        }
        VStack(alignment: .leading, spacing: DashboardAgentsMetrics.toolGap) {
            DashboardFlow(spacing: DashboardAgentsMetrics.toolGap) {
                DashboardSmallButton(title: read == nil ? "Check branch usage" : "Refresh branch usage", look: model.look) {
                    guard model.branchUsage?.pending != true,
                          let next = AgentsBranchRead(agent, in: model, link: link, target: target, generation: generation)
                    else { return }
                    link.pageMoved()
                    active = next.id
                    model.branchUsage = next
                    Task { await load(next) }
                }
                .disabled(read?.pending == true)
                .accessibilityIdentifier("dashboard.agents.branch.read")
                if read?.pending == true {
                    Text("Reading…")
                } else if read != nil {
                    DashboardSmallButton(title: "Hide", look: model.look) {
                        link.pageMoved()
                        clear()
                    }
                    .accessibilityLabel("Hide branch usage")
                }
                Text("Today · Reported usage only").fixedSize(horizontal: false, vertical: true)
            }
            if let report = read?.report {
                if let own = report.summary(for: agent.id, includingChildren: false) {
                    summary("This agent", own, "dashboard.agents.branch.self")
                }
                if report.request.chatIDs.count > 1, let branch = report.summary(for: agent.id, includingChildren: true) {
                    summary("Whole branch", branch, "dashboard.agents.branch.total")
                }
            } else if let failure = read?.failure {
                Text(verbatim: failure).foregroundStyle(model.look.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("dashboard.agents.branch.failure")
            }
        }
        .onChange(of: target) { clear() }
        .onChange(of: generation) { clear() }
        .onDisappear { clear() }
    }

    private func summary(_ label: String, _ amount: String, _ id: String) -> some View {
        Text(verbatim: "\(label) · \(amount)")
            .monospacedDigit().foregroundStyle(model.look.body)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(id)
    }

    private func clear() {
        if let active, model.branchUsage?.id == active { model.branchUsage = nil }
        active = nil
    }

    private func load(_ read: AgentsBranchRead) async {
        defer {
            if model.branchUsage?.id == read.id {
                if model.branchUsage?.pending == true { clear() }
                link.pageMoved()
            }
        }
        let mac = read.target.mac
        guard await read.current(in: model, link: link) else { return }
        do {
            let report = try await mac.connection.agentBranch(read.request, generation: read.generation, expectedHostID: mac.welcome)
            guard await read.current(in: model, link: link), report.request == read.request, report.hostID == mac.welcome else { return }
            model.branchUsage?.report = report
        } catch {
            guard await read.current(in: model, link: link) else { return }
            model.branchUsage?.failure = (error as? CommandError)?.code == .invalidArgument
                ? "This Mac does not support branch usage."
                : "This Mac could not provide a complete branch report."
        }
    }
}

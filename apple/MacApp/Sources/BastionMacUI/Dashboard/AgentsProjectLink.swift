import AppKit
import BastionKit
import SwiftUI

/// A project link belongs to the reviewed chat, even if the workspace behind Home is on another Mac.
@MainActor
struct AgentsProjectAction {
    private let model: DashboardModel
    private let link: AgentsLink
    private let keys: AgentsTreeKeys
    private let visit: UUID
    private let appID: ObjectIdentifier
    private let machine: LiveMachineTarget
    private let generation: Int
    private let epoch: UInt32
    private let summary: HomeProjectSummary

    init?(_ agent: DashboardAgent, in model: DashboardModel, link: AgentsLink) {
        let keys = AgentsTreeKeys(agent, in: model, link: link)
        guard model.page == .agents, !model.isFixture, !agent.isChief, let project = agent.project,
              let target = keys.target, !link.showsChief, link.isPinned(target.shown),
              target.projectCreated > 0, target.workspaceCreated > 0, target.chatCreated > 0,
              link.projectID == nil || link.projectID == project.id,
              let app = model.registeredApp(), model.owner?.work === app.work, link.chat === app.chat,
              let machine = LiveMachineTarget.resolve(agent.hostID, in: app), !machine.welcome.isEmpty,
              target.connection == ObjectIdentifier(machine.connection),
              let generation = app.dashboardGeneration(agent.hostID), let epoch = app.hosts[agent.hostID]?.state.epoch,
              Self.available(target, in: app),
              let work = NeedsYouWork.of(model),
              let summary = HomeProjectSummary.make(hosts: work.source.hosts(), machines: work.source.machines(), rows: [])
                .first(where: { $0.id == project.id }), !summary.unavailable,
              summary.createdMs == target.projectCreated, summary.project == project else { return nil }
        self.model = model
        self.link = link
        self.keys = keys
        visit = link.projectVisit
        appID = ObjectIdentifier(app)
        self.machine = machine
        self.generation = generation
        self.epoch = epoch
        self.summary = summary
    }

    private static func available(_ target: DashboardAgentTarget, in app: AppModel) -> Bool {
        let address = target.shown
        guard !app.chat.isBehind(ofChat: address.chatID, onHost: address.hostID),
              let state = app.hosts[address.hostID]?.work, !state.isChiefWorkspace(address.workspaceID),
              let space = state.workspaces.first(where: { $0.workspaceID == address.workspaceID }) else { return false }
        return space.projectID == target.project.projectID && space.createdMs == target.workspaceCreated
            && space.state == .ready && space.archivedMs == 0 && space.moveID.isEmpty
            && space.movedMs == 0 && space.movedToHostID.isEmpty
    }

    @discardableResult
    func open(visible: Bool) -> Bool {
        withCurrentProject(visible: visible) { owner in
            link.disappeared()
            owner.showProjectInHome(summary.id)
        }
    }

    @discardableResult
    func withCurrentProject(visible: Bool, _ action: (DockWindowController) -> Void) -> Bool {
        guard visible, let target = keys.target, link.projectVisit == visit, link.isPinned(target.shown),
              let owner = model.owner, let dashboard = owner.dashboard, dashboard.canOpenWindow,
              owner.root.chiefHost == nil, (dashboard.presentationWindow?.firstResponder as? NSTextView)?.isFieldEditor != true,
              let app = model.registeredApp(), ObjectIdentifier(app) == appID, app.work === owner.work, app.chat === link.chat,
              app.dashboardGeneration(target.shown.hostID) == generation, app.hosts[target.shown.hostID]?.state.epoch == epoch,
              LiveMachineTarget.resolve(target.shown.hostID, in: app) == machine,
              Self.available(target, in: app),
              let work = NeedsYouWork.of(model), summary.current(in: work) else { return false }
        if let panel = owner.workShell?.view.list as? WorkPanelView,
           panel.sidebar.workspacePress != nil || panel.sidebar.ownerForm != nil ||
           panel.sidebar.renamer.field != nil || panel.list.renamer.field != nil { return false }

        // Recheck the exact Agents visit, placement, cover and live records at activation.
        return keys.press(visible: visible) { _ in action(owner) }
    }

    struct ToolVisit: Equatable {
        let access: AgentsAccessTarget
        let project: AgentsProject
        let organization: String
        let visit: UUID
        let placement: UUID
        let layout: PageLayout
        let machine: LiveMachineTarget
        let generation: Int
        let epoch: UInt32
    }

    /// The page cover watcher is safe while drawing. Activation repeats the actual
    /// hit test in withCurrentProject, before changing the local disclosure.
    func toolReport(_ agent: DashboardAgent, work: WorkController) -> (visit: ToolVisit, rows: [DashboardHub.Server])? {
        guard !model.isFixture, agent.status != .needsYou, !agent.isChief, !link.showsChief, link.projectVisit == visit,
              model.titleProject == nil, !model.needsYou.cover.covered,
              let board = model.owner?.dashboard, board.canOpenWindow, board.allowsPresentationAction,
              board.presentationWindow != nil, !board.view.isHiddenOrHasHiddenAncestor,
              let app = model.registeredApp(), app.work === work, ObjectIdentifier(app) == appID,
              let host = app.hosts[agent.hostID], host.state.epoch == epoch, app.dashboardGeneration(agent.hostID) == generation,
              LiveMachineTarget.resolve(agent.hostID, in: app) == machine,
              let access = AgentsAccessTarget(agent, in: model, link: link), access.identity == keys.target,
              Self.available(access.identity, in: app), access.displayedConnection(in: model, link: link) === machine.connection,
              app.chat.sampleState(agent.id) == nil,
              let record = host.work.chats.first(where: { $0.chatID == agent.id }), access.identity.matches(record),
              record.pendingApprovals == 0, record.state != .requiresAction else { return nil }
        if let held = app.chat.heldState(ofChat: agent.id, onHost: agent.hostID) {
            guard held.approvals.isEmpty, held.chat.pendingApprovals == 0, held.sessionState != .requiresAction else { return nil }
        }
        guard let rows = DashboardHub.projectServers(host.tools.servers),
              rows.allSatisfy({ !ToolCallText.sensitive($0.name) && $0.name != agent.hostID && $0.name != machine.welcome })
        else { return nil }
        let source = ToolVisit(access: access, project: summary.project, organization: summary.organizationID,
                               visit: visit, placement: board.placement, layout: model.layout(), machine: machine,
                               generation: generation, epoch: epoch)
        return (source, rows)
    }
}

struct AgentsProjectLink: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var link: AgentsLink
    let agent: DashboardAgent
    let project: AgentsProject
    let callout: Bool
    let viewport: CGRect
    @State private var mounted = false
    @State private var inView = false

    var body: some View {
        let label = HStack(spacing: 5) {
            project.mark
            Text(verbatim: project.name).lineLimit(1).truncationMode(.middle)
        }
        .font(model.look.ui(DashboardMetrics.smallFont))
        Group {
            if let action = AgentsProjectAction(agent, in: model, link: link) {
                Button { action.open(visible: mounted && inView) } label: {
                    label.foregroundStyle(model.look.accent).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open \(project.title) in Projects")
                .accessibilityLabel("Open project \(project.name) on \(project.machine) in Home")
                .onGeometryChange(for: Bool.self) { [viewport] proxy in
                    let rect = proxy.frame(in: .named(AgentsID.scroll))
                    return !rect.isEmpty && viewport.contains(rect)
                } action: { inView = $0 }
                .onAppear { mounted = true }
                .onDisappear { mounted = false }
            } else {
                label.foregroundStyle(model.look.body)
                    .help(callout ? project.name : project.title)
                    .accessibilityElement(children: .combine)
            }
        }
        .accessibilityIdentifier("\(AgentsID.monitor).project")
    }
}

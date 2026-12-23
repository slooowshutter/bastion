import AppKit
import BastionKit
import Combine
import SwiftUI

extension AgentFleetReport {
    func cardSummary(for id: String, branch: Bool) -> String? {
        guard let own = summary(for: id, includingChildren: false) else { return nil }
        guard branch else { return own }
        guard let total = summary(for: id, includingChildren: true) else { return nil }
        return "\(total)\nThis agent · \(own)"
    }
}

/// A project can span several leads. Either all visible families on a Mac
/// verify together, including folded children, or that Mac has no subtotal.
struct AgentsFleetTarget: Equatable {
    struct Machine: Equatable {
        let mac: LiveMachineTarget
        let epoch: UInt32
        let generation: Int
        let request: AgentFleetReport.Request
        let members: [String: DashboardAgentTarget]
        let branches: [String: Data]

        @MainActor init?(id: String, leads: [DashboardAgent], in model: DashboardModel, app: AppModel,
                         live: [String: DashboardAgentTarget], now: Date, previous: Machine?) {
            guard let mac = LiveMachineTarget.resolve(id, in: app), !mac.welcome.isEmpty,
                  !mac.welcome.contains(where: \.isWhitespace),
                  let host = app.hosts[id], let epoch = host.state.epoch, let generation = app.dashboardGeneration(id)
            else { return nil }
            let work = host.work
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = model.timeZone
            var requests: [AgentBranchReport.Request] = []
            var members: [String: DashboardAgentTarget] = [:]
            var branches: [String: Data] = [:]
            let records = Dictionary(grouping: work.chats, by: \.chatID)
            let spaces = Dictionary(grouping: work.workspaces, by: \.workspaceID)
            let children = Dictionary(grouping: work.chats, by: \.parentChatID)
            for (index, lead) in leads.enumerated() {
                guard lead.parentID == nil, let project = lead.project, project.createdMs > 0,
                      project.id.hostID == id, BastionID.isValid(project.id.projectID),
                      let space = spaces[lead.workspaceID]?.first, spaces[lead.workspaceID]?.count == 1,
                      let root = records[lead.id]?.first, root.parentChatID.isEmpty else { return nil }
                // Index all children once, including any omitted by the Dashboard. A
                // missing or extra chat must fail the comparison with the drawn family.
                let family = [lead] + lead.children
                let chats = [root] + family.flatMap { children[$0.id] ?? [] }
                let request: AgentBranchReport.Request
                if let previous {
                    guard previous.request.branches.indices.contains(index) else { return nil }
                    let original = previous.request.branches[index]
                    guard original.matches(root: root, chats: chats, workspace: space, now: now, calendar: calendar)
                    else { return nil }
                    request = original
                } else {
                    guard let branch = AgentBranchReport.Request(root: root, chats: chats, workspace: space, now: now, calendar: calendar)
                    else { return nil }
                    request = branch
                }
                guard request.chatIDs.count == family.count, Set(request.chatIDs) == Set(family.map(\.id)) else { return nil }
                for agent in family {
                    guard !agent.isChief, agent.hostID == id, agent.workspaceID == lead.workspaceID,
                          let target = model.destination(for: agent), target.project == project.id,
                          target.projectCreated == project.createdMs, target.connection == ObjectIdentifier(mac.connection),
                          live[agent.id] == target, members[agent.id] == nil, records[agent.id]?.count == 1,
                          let chat = records[agent.id]?.first,
                          target.session.utf8.elementsEqual(chat.nativeSessionID.utf8), target.kind.utf8.elementsEqual(chat.agent.utf8),
                          app.chat.sampleState(agent.id) == nil, app.chat.movedReason(of: target.shown) == nil,
                          !app.chat.follows.failed.contains(agent.chatKey), AgentsBranchRead.current(chat, as: target, in: app)
                    else { return nil }
                    members[agent.id] = target
                }
                branches[space.workspaceID] = Data(space.branch.utf8)
                requests.append(request)
            }
            guard let request = AgentFleetReport.Request(branches: requests) else { return nil }
            self.mac = mac
            self.epoch = epoch
            self.generation = generation
            self.request = request
            self.members = members
            self.branches = branches
        }
    }

    let machines: [String: Machine]
    let labels: [String: String]
    let ids: [String]
    private let project: AgentsProject.ID?
    private let selection: String?
    private let accessVisit: UUID
    private let projectVisit: UUID
    private let placement: UUID
    private let visit: UUID
    private let source: ObjectIdentifier
    private let registration: Int
    private let forward: Int
    private let layout: PageLayout

    @MainActor init?(in model: DashboardModel, link: AgentsLink, matching previous: Self? = nil) {
        guard !model.isFixture, model.page == .agents, !model.showingProjects, model.artifacts == nil,
              model.activeAtWorkMenu == nil, model.titleProject == nil, !model.needsYou.windowHidden,
              !model.needsYou.cover.covered, link.accessCover?.covered == false, link.arming.onScreen,
              let owner = model.owner, !owner.root.hasSheet, !owner.palette.isOpen, !owner.chief.isOn,
              let board = owner.dashboard, board.model === model, board.isInHome || board.isInFront,
              board.canOpenWindow, board.allowsPresentationAction, !board.view.isHiddenOrHasHiddenAncestor,
              let window = board.presentationWindow, window.attachedSheet == nil, board.view.window === window,
              let app = model.registeredApp(), !app.stopping, owner.work === app.work, owner.chat === app.chat, link.chat === app.chat
        else { return nil }
        let leads = Self.visible(model.state, project: link.projectID)
        guard !leads.isEmpty else { return nil }
        let live = DashboardAgentTarget.targets(app.chat.hosts(), chat: app.chat, fixture: false)
        let grouped = Dictionary(grouping: leads, by: \.hostID)
        let now = model.clock()
        var labels: [String: String] = [:]
        var ids: [String] = []
        var machines: [String: Machine] = [:]
        for lead in leads where labels[lead.hostID] == nil {
            let id = lead.hostID
            labels[id] = lead.project?.machine ?? "Unavailable Mac"
            ids.append(id)
            machines[id] = Machine(id: id, leads: grouped[id] ?? [], in: model, app: app, live: live,
                                   now: now, previous: previous?.machines[id])
        }
        self.ids = ids
        self.labels = labels
        self.machines = machines
        project = link.projectID
        selection = link.pinned
        accessVisit = link.accessVisit
        projectVisit = link.projectVisit
        placement = board.placement
        visit = model.overviewVisit
        source = ObjectIdentifier(app)
        registration = model.appGeneration
        forward = model.forward
        layout = model.layout()
        if let previous, previous != self { return nil }
    }

    private static func visible(_ state: DashboardState, project: AgentsProject.ID?) -> [DashboardAgent] {
        AgentsChief.ordinary(state).leads.filter { project == nil || $0.project?.id == project }
    }

    /// Only an action or a reply may hit-test the page. SwiftUI can be laying it out.
    @MainActor func current(in model: DashboardModel, link: AgentsLink) -> Bool {
        guard let board = model.owner?.dashboard, !PageCover.isCovered(board.view),
              Self(in: model, link: link, matching: self) != nil,
              Self.visible(model.state, project: project) == Self.visible(model.read(), project: project) else { return false }
        let current = model.agentDestinations()
        return machines.values.allSatisfy { $0.members.allSatisfy { current[$0.key] == $0.value } }
    }
}

@MainActor @Observable
final class AgentsFleetUsage {
    private(set) var target: AgentsFleetTarget?
    private(set) var reports: [String: AgentFleetReport] = [:]
    private(set) var failures: [String: String] = [:]
    private(set) var revision = UUID()
    private var tasks: [Task<Void, Never>] = []

    func clear() {
        revision = UUID()
        for task in tasks { task.cancel() }
        tasks = []
        target = nil
        reports = [:]
        failures = [:]
    }

    func check(_ shown: AgentsFleetTarget, revision: UUID, in model: DashboardModel, link: AgentsLink) {
        guard self.revision == revision, target == nil, !shown.machines.isEmpty, shown.current(in: model, link: link),
              let read = AgentsFleetTarget(in: model, link: link) else { return }
        // Keep one upper bound for all hosts, taken on the click, not when the list appeared.
        self.revision = UUID()
        target = read
        link.pageMoved()
        for (id, machine) in read.machines {
            tasks.append(Task { [weak self, weak model, weak link, ticket = self.revision] in
                let mac = machine.mac
                let generation = await mac.connection.chatActionGeneration
                guard let self, let model, let link, ticket == self.revision else { return }
                guard read.current(in: model, link: link) else { return self.clear() }
                guard let generation else {
                    self.failures[id] = "Reconnect to check usage."
                    return
                }
                let result: Result<AgentFleetReport, Error>
                do {
                    result = .success(try await mac.connection.agentFleet(machine.request, generation: generation, expectedHostID: mac.welcome))
                } catch {
                    result = .failure(error)
                }
                let latest = await mac.connection.chatActionGeneration
                guard ticket == self.revision else { return }
                guard latest == generation, read.current(in: model, link: link) else { return self.clear() }
                link.pageMoved()
                switch result {
                case .success(let report) where report.request == machine.request && report.hostID.utf8.elementsEqual(mac.welcome.utf8):
                    self.reports[id] = report
                case .failure(let error as CommandError) where error.code == .invalidArgument:
                    self.failures[id] = "This Mac does not support the usage report."
                default:
                    self.failures[id] = "This Mac could not verify a complete usage report."
                }
            })
        }
    }
}

struct AgentsFleetControls: View {
    let model: DashboardModel
    let link: AgentsLink
    let usage: AgentsFleetUsage
    let shown: AgentsFleetTarget?
    let updates: ObservableObjectPublisher
    @State private var visible = false

    var body: some View {
        let reading = usage.target != nil
        let ticket = usage.revision
        VStack(alignment: .leading, spacing: DashboardAgentsMetrics.toolGap) {
            if let shown {
                DashboardFlow(spacing: DashboardAgentsMetrics.toolGap) {
                    DashboardSmallButton(title: reading ? "Hide usage" : "Check today’s usage", look: model.look) {
                        guard visible, ticket == usage.revision else { return }
                        if reading {
                            usage.clear()
                            link.pageMoved()
                        } else {
                            usage.check(shown, revision: ticket, in: model, link: link)
                        }
                    }
                    .disabled(!visible || shown.machines.isEmpty)
                    .focusable()
                    .accessibilityIdentifier("dashboard.agents.fleet.read")
                    Text("Reported turns for the families shown, including folded agents. Excludes Chief.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(shown.ids, id: \.self) { id in
                    let unavailable = shown.machines[id] == nil
                    if reading || unavailable {
                        let detail = unavailable ? "Usage unavailable for this list."
                            : usage.reports[id]?.summary ?? usage.failures[id] ?? "Reading…"
                        Text(verbatim: "\(shown.labels[id] ?? "Mac") · \(detail)")
                            .monospacedDigit()
                            .foregroundStyle(unavailable || usage.failures[id] != nil ? model.look.amber : model.look.body)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("dashboard.agents.fleet." + id)
                    }
                }
            }
        }
        .font(model.look.ui(DashboardMetrics.bodyFont))
        .foregroundStyle(model.look.muted)
        .onAppear {
            visible = true
            if shown == nil { link.objectWillChange.send() }
        }
        .onDisappear {
            visible = false
            usage.clear()
        }
        .onChange(of: reading && shown == nil) {
            if usage.target != nil, shown == nil { usage.clear() }
        }
        .onReceive(updates) {
            if let target = usage.target, AgentsFleetTarget(in: model, link: link, matching: target) == nil { usage.clear() }
        }
        .onReceive(model.$agentTargets) { targets in
            if let target = usage.target, target.machines.values.contains(where: { machine in
                machine.members.contains { targets[$0.key] != $0.value }
            }) { usage.clear() }
        }
    }
}

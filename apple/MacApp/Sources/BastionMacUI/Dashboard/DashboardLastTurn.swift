import AppKit
import BastionKit

/// A passive summary alone cannot authorize an acknowledgement.
struct DashboardLastTurn: Equatable, Sendable {
    let outcome: BNChatTurnOutcome
    let unopened: Bool
    let setAside: Bool
    let eligibleFailure: BNChat?
    fileprivate let target: DashboardAgentTarget
    fileprivate let sequence: UInt64
    private let visit: UUID?

    @MainActor private init?(_ record: BNChat, target: DashboardAgentTarget, chat: ChatController) {
        let shown = target.shown
        guard let outcome = record.recordedTurnOutcome, target.matches(record),
              let connection = chat.connection(shown.hostID), ObjectIdentifier(connection) == target.connection,
              !chat.isBehind(ofChat: shown.chatID, onHost: shown.hostID) else { return nil }
        let key = ChatKey(hostID: shown.hostID, chatID: shown.chatID)
        let held: ChatState?
        if let sample = chat.sampleState(shown.chatID) {
            held = sample
            visit = nil
        } else if let slot = chat.slots[shown.chatID] {
            guard slot.chat == shown, let model = slot.model, model.holdsCurrentTranscript(on: connection),
                  chat.follows.chats[key] == nil else { return nil }
            held = model.state
            visit = slot.approvalVisit
        } else if let watch = chat.follows.chats[key] {
            guard watch.chat == shown, watch.connection === connection,
                  watch.model.holdsCurrentTranscript(on: connection) else { return nil }
            held = watch.model.state
            visit = watch.approvalVisit
        } else {
            held = nil
            visit = nil
        }
        if let held {
            // A reset can carry the final host record before the session has
            // replayed the turn, and the session can also lead the host stream.
            guard target.matches(held.chat), held.lastSeq == record.lastSeq, held.chat.lastSeq <= record.lastSeq,
                  held.sessionState == record.state, held.approvals.isEmpty, held.queue.isEmpty,
                  held.retry == nil, held.startSteps == nil, held.chat.pendingApprovals == 0, held.chat.queued == 0,
                  !held.chat.hasRetry, !held.chat.hasTurnStartedMs,
                  !held.chat.hasLastTurn || held.chat.lastTurn == outcome,
                  let row = held.entries.last(where: { if case .turn = $0.body { true } else { false } }),
                  case .turn(let turn) = row.body, let end = turn.completed, end.status == outcome.status,
                  end.hasDurationMs == outcome.hasDurationMs, end.durationMs == outcome.durationMs else { return nil }
        }
        self.outcome = outcome
        // Never attach an old transcript to a different decision from the host.
        let agrees = held.map { $0.chat == record } ?? true
        setAside = agrees && record.failureIsSetAside
        eligibleFailure = agrees && record.canSetFailureAside ? record : nil
        unopened = held == nil
        self.target = target
        sequence = record.lastSeq
    }

    @MainActor static func read(_ hosts: [WorkHost], chat: ChatController) -> [String: Self] {
        guard hosts.contains(where: { $0.work.chats.contains(where: \.hasLastTurn) }) else { return [:] }
        let targets = DashboardAgentTarget.targets(hosts, chat: chat, fixture: false)
        let current = chat.hosts()
        let live = DashboardAgentTarget.targets(current, chat: chat, fixture: false)
        let machines = Dictionary(grouping: current, by: \.chip.id)
        var reports: [String: Self] = [:]
        for host in hosts {
            guard let connected = machines[host.chip.id]?.first,
                  connected.work.chats == host.work.chats, connected.work.workspaces == host.work.workspaces else { continue }
            let spaces = Dictionary(grouping: host.work.workspaces, by: \.workspaceID)
            for record in host.work.chats where record.hasLastTurn {
                guard let target = targets[record.chatID], live[record.chatID] == target,
                      target.shown.hostID == host.chip.id,
                      let space = spaces[record.workspaceID]?.first, space.createdMs > 0,
                      record.createdMs >= space.createdMs,
                      space.moveID.isEmpty, space.movedMs == 0, space.movedToHostID.isEmpty else { continue }
                reports[record.chatID] = Self(record, target: target, chat: chat)
            }
        }
        return reports
    }

    /// The detail is pinned to one chat. The tree checks the same recorded
    /// turn against a single live snapshot for all its unfolded rows.
    @MainActor static func stopped(
        _ agents: [DashboardAgent], in model: DashboardModel, link: AgentsLink
    ) -> Set<String> {
        guard model.page == .agents, link.arming.onScreen, link.accessCover?.covered == false,
              let chat = link.chat else { return [] }
        return verifiedStops(agents, in: model, chat: chat, project: link.projectID)
    }

    /// The Overview has its own visibility and filters, independent of the Agents tree.
    @MainActor static func stoppedOnOverview(in model: DashboardModel, visit: UUID) -> Set<String> {
        guard model.page == .overview, model.layout() == .classic, !model.showingProjects,
              model.overviewVisit == visit, !model.needsYou.windowHidden, !model.needsYou.cover.covered,
              model.activeAtWorkMenu == nil, let owner = model.owner, let chat = owner.chat,
              let board = owner.dashboard, board.canOpenWindow, board.allowsPresentationAction,
              !board.view.isHiddenOrHasHiddenAncestor else { return [] }
        let children = model.openLead.map { model.subAgents(of: $0) } ?? []
        return verifiedStops(model.shownLeads + children, in: model, chat: chat, project: nil)
    }

    @MainActor private static func verifiedStops(
        _ agents: [DashboardAgent], in model: DashboardModel, chat: ChatController, project: AgentsProject.ID?
    ) -> Set<String> {
        guard let owner = model.owner, let board = owner.dashboard, board.model === model, board.belongs(to: owner),
              board.presentationWindow != nil, board.isInHome || board.isInFront,
              owner.chat === chat, let work = owner.work,
              let app = model.registeredApp(), app.chat === chat, app.work === work else { return [] }
        let candidates = agents.filter {
            ($0.status == .idle || $0.status == .done) && $0.lastTurn?.outcome.status == .interrupted
        }
        guard !candidates.isEmpty else { return [] }
        let drawn = Dictionary(grouping: model.state.all, by: \.id)
        let reports = read(work.hosts(), chat: chat)
        let hosts = Set(candidates.map(\.hostID)).filter { LiveMachineTarget.resolve($0, in: app) != nil }
        return Set(candidates.compactMap { agent in
            guard hosts.contains(agent.hostID), project == nil || project == agent.project?.id,
                  let rows = drawn[agent.id], rows.count == 1, rows.first == agent,
                  let turn = agent.lastTurn, model.destination(for: agent) == turn.target,
                  reports[agent.id] == turn else { return nil }
            return agent.id
        })
    }

    @MainActor func line(for agent: DashboardAgent, in model: DashboardModel, link: AgentsLink) -> String? {
        guard model.page == .agents, link.arming.onScreen, link.isPinned(target.shown),
              let chat = link.chat, model.owner?.chat === chat, model.destination(for: agent) == target,
              AgentsData.agent(agent.id, in: model.state)?.lastTurn == self,
              let hosts = model.owner?.work?.hosts(), Self.read(hosts, chat: chat)[agent.id] == self else { return nil }
        guard let line = outcome.outcomeLine else { return nil }
        return setAside ? "\(line) · Set aside" : line
    }

    // Display only. A progress update must not change a failure or retry identity.
    struct WorkspaceSource {
        let branch: String
        let generation: Int
        let epoch: UInt32
    }

    @MainActor func workspaceCounts(
        for agent: DashboardAgent, in model: DashboardModel, link: AgentsLink, work: WorkController, source: WorkspaceSource
    ) -> (added: UInt64, removed: UInt64)? {
        guard outcome.status == .completed, agent.status == .done || agent.status == .idle,
              !model.isFixture, !agent.isChief, !link.showsChief, model.titleProject == nil,
              !model.needsYou.cover.covered, !model.needsYou.windowHidden,
              let board = model.owner?.dashboard, board.allowsPresentationAction, board.presentationWindow != nil,
              !board.view.isHiddenOrHasHiddenAncestor, board.isInHome || board.isInFront,
              let app = model.registeredApp(), app.work === work, model.owner?.work === work,
              link.chat === app.chat, app.chat.sampleState(agent.id) == nil,
              let machine = LiveMachineTarget.resolve(agent.hostID, in: app),
              let host = app.hosts[agent.hostID], host.state.epoch == source.epoch,
              app.dashboardGeneration(agent.hostID) == source.generation,
              let access = AgentsAccessTarget(agent, in: model, link: link), access.identity == target,
              access.displayedConnection(in: model, link: link) === machine.connection,
              line(for: agent, in: model, link: link) != nil else { return nil }
        let state = host.work
        let id = agent.workspaceID
        guard !state.isChiefWorkspace(id),
              let space = state.workspaces.first(where: { $0.workspaceID.utf8.elementsEqual(id.utf8) }),
              !space.hasError, space.createdMs == target.workspaceCreated, space.createdMs > 0,
              !source.branch.isEmpty, source.branch.utf8.elementsEqual(space.branch.utf8),
              !agent.taskIsCode || agent.task.utf8.elementsEqual(space.branch.utf8),
              let project = state.projects.first(where: { $0.projectID.utf8.elementsEqual(space.projectID.utf8) }),
              project.kind == .git, !project.chief, project.createdMs == target.projectCreated,
              let progress = WorkspaceStages.progress(ofWorkspace: id, in: state),
              progress.workspaceID.utf8.elementsEqual(id.utf8), progress.updatedMs >= space.createdMs,
              progress.updatedMs >= outcome.completedMs, progress.updatedMs <= app.chat.hostNowMs(agent.hostID),
              progress.hasLinesAdded, progress.hasLinesRemoved else { return nil }
        return (UInt64(progress.linesAdded), UInt64(progress.linesRemoved))
    }
}

extension DashboardModel {
    /// A failed start or an older host's local error dot is not a recorded failure.
    var atWorkFailures: [DashboardAgent] {
        state.all.filter { agent in
            guard agent.status == .failed, let last = agent.lastTurn, last.outcome.status == .failed else { return false }
            return destination(for: agent) == last.target
        }
    }
}

/// A menu may stay open through a reconnect or a second failure in the same chat.
struct AtWorkFailure: Equatable {
    let target: DashboardAgentTarget
    let record: BNChat
    let machine: LiveMachineTarget
    private let epoch: UInt32
    private let generation: Int
    private let placement: UUID
    private let visit: UUID
    private let page: DashboardPageFocus
    private let layout: PageLayout
    private let home: Bool

    @MainActor init?(_ agent: DashboardAgent, in model: DashboardModel, duringDraw: Bool = false) {
        guard agent.status == .failed, let last = agent.lastTurn, last.outcome.status == .failed,
              model.destination(for: agent) == last.target,
              let owner = model.owner, let board = owner.dashboard, board.presentationWindow != nil,
              board.canOpenWindow, board.allowsPresentationAction, board.isInHome || board.isInFront,
              !model.needsYou.windowHidden, !model.needsYou.cover.covered,
              duringDraw || !PageCover.isCovered(board.view),
              let app = model.registeredApp(), app.chat === owner.chat, app.work === owner.work,
              let machine = LiveMachineTarget.resolve(agent.hostID, in: app),
              !machine.welcome.isEmpty, !machine.welcome.contains(where: \.isWhitespace),
              app.hosts.values.count(where: { $0.welcomeHostID == machine.welcome }) == 1,
              ObjectIdentifier(machine.connection) == last.target.connection,
              let generation = app.dashboardGeneration(agent.hostID),
              let host = app.hosts[agent.hostID], let epoch = host.state.epoch,
              let record = host.work.chats.first(where: { $0.chatID == agent.id }),
              last.target.matches(record), record.lastSeq == last.sequence,
              record.recordedTurnOutcome == last.outcome else { return nil }
        target = last.target
        self.record = record
        self.machine = machine
        self.epoch = epoch
        self.generation = generation
        placement = board.placement
        visit = model.overviewVisit
        page = .selected(in: model)
        layout = model.layout()
        home = board.isInHome
    }
}

extension DashboardState {
    @MainActor mutating func applyLastTurns(hosts: [WorkHost], chat: ChatController) {
        let turns = DashboardLastTurn.read(hosts, chat: chat)
        guard !turns.isEmpty else { return }
        func project(_ agent: DashboardAgent) -> DashboardAgent {
            var agent = agent
            agent.children = agent.children.map(project)
            guard agent.status != .running, agent.status != .needsYou, let turn = turns[agent.id],
                  turn.target.shown == AgentsLink.shown(agent), turn.target.parent == (agent.parentID ?? ""),
                  turn.target.project == agent.project?.id,
                  agent.status != .failed || turn.outcome.status == .failed else { return agent }
            agent.lastTurn = turn
            if turn.setAside {
                agent.status = .done
                agent.ask = ""
            } else if turn.outcome.status == .failed {
                agent.status = .failed
                agent.ask = "The last turn failed"
            }
            return agent
        }
        leads = leads.map(project)
    }
}

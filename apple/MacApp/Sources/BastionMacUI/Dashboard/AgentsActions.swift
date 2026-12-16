import BastionKit
import SwiftUI

extension DashboardAgent {
    var chatKey: ChatKey { ChatKey(hostID: hostID, chatID: id) }
}

/// The host checks this exact chat against the running turn or failed start while holding its lock.
struct AgentsAction: Equatable {
    let target: DashboardAgentTarget
    // Git distinguishes canonically equivalent spellings of a branch name.
    let branch: Data
    var host: String { target.shown.hostID }
    var project: String { target.project.projectID }
    let filter: AgentsProject.ID?
    let projectVisit: UUID
    let connection: ObjectIdentifier
    let expected: BNChat
    let failure: Failure?
    var inbox: Inbox?

    struct Inbox: Equatable {
        let visit: UUID
        let placement: UUID
        let home: Bool
        let prompt: ChatQueuedPrompt
    }

    struct Failure: Equatable {
        let promptID: String
        let noticeID: String
        let notice: BNNotice
    }

    var key: ChatKey { ChatKey(hostID: host, chatID: expected.chatID) }
    var title: String { failure == nil ? "Stop current turn" : "Try again" }

    /// The Dashboard may still be showing an older contribution from Work.
    @MainActor fileprivate func represented(in model: DashboardModel, by link: AgentsLink) -> Bool {
        guard let owner = model.owner else { return model.agentTargets.isEmpty }
        guard let chat = owner.chat, chat === link.chat, model.agentTargets[expected.chatID] == target else { return false }
        let hosts = owner.work?.hosts() ?? chat.hosts()
        guard DashboardAgentTarget.targets(hosts, chat: chat, fixture: false)[expected.chatID] == target,
              let source = hosts.first(where: { $0.chip.id == host }),
              let space = source.work.workspaces.first(where: { $0.workspaceID == expected.workspaceID }) else { return false }
        return branch.elementsEqual(space.branch.utf8)
    }

    var request: BNCheckedChatAction {
        var request = BNCheckedChatAction()
        request.expected = expected
        if failure == nil {
            request.interrupt.chatID = expected.chatID
            request.interrupt.cancelQueued = false
        } else {
            request.retry.chatID = expected.chatID
        }
        return request
    }
}

struct AgentsCall {
    /// The same connection can welcome another host session without replacing its object.
    struct Visit: Equatable {
        let selection: UUID
        let forward: Int
        let app: Int
        let welcome: Int?
        let epoch: UInt32?

        @MainActor init(_ action: AgentsAction, link: AgentsLink, in model: DashboardModel) {
            selection = link.accessVisit
            forward = model.forward
            app = model.appGeneration
            let owner = model.registeredApp().flatMap { $0.chat === link.chat ? $0 : nil }
            welcome = owner?.dashboardGeneration(action.host)
            epoch = owner?.hosts[action.host]?.state.epoch
        }
    }

    let id = UUID()
    let action: AgentsAction
    let generation: Int
    let visit: Visit
    var waiting = true
    var error: String?
    /// Only a definite preflight refusal can renew the button without a newer chat snapshot.
    var recheck: UUID?

    var status: String {
        if let error { return error }
        if waiting { return "Sending…" }
        return action.failure == nil
            ? "Stop requested. Waiting for the chat to update…"
            : "Retry requested. Waiting for the chat to update…"
    }

    /// Host errors can include the command or its output. Only display the reason code's meaning.
    static func explanation(_ error: any Error) -> String {
        switch (error as? CommandError)?.code {
        case .invalidArgument, .unspecified, .badFrame:
            "Update Bastion on the host to control agents here."
        case .failedPrecondition, .notFound, .staleEpoch:
            "The chat changed. Open its log to check the current turn."
        case nil:
            "No confirmation from the host. Check the chat before trying again."
        default:
            "The host could not confirm the action. Check the chat or update Bastion on the host."
        }
    }
}

extension AgentsLink {
    func action(for agent: DashboardAgent) -> AgentsAction? {
        let shown = Self.shown(agent)
        guard let chat, agent.parentID == nil, !agent.isChief else { return nil }
        let hosts = chat.hosts()
        // Resolve uniqueness in the original host list, before the dashboard folds duplicate chats.
        guard let target = DashboardAgentTarget.targets(hosts, chat: chat, fixture: false)[agent.id],
              target.shown == shown, target.parent.isEmpty, target.project == agent.project?.id,
              let connection = target.connection,
              let work = hosts.first(where: { $0.chip.id == agent.hostID })?.work, !work.isChiefWorkspace(agent.workspaceID),
              let workspace = work.workspaces.first(where: { $0.workspaceID == agent.workspaceID }),
              workspace.moveID.isEmpty, workspace.movedMs == 0, workspace.movedToHostID.isEmpty,
              chat.movedReason(of: shown) == nil, !agent.taskIsCode || agent.task.utf8.elementsEqual(workspace.branch.utf8),
              var record = work.chats.first(where: { $0.chatID == agent.id }), target.matches(record),
              record.lastSeq > 0, record.pendingApprovals == 0,
              !chat.isBehind(ofChat: agent.id, onHost: agent.hostID) else { return nil }

        let held = chat.heldState(ofChat: agent.id, onHost: agent.hostID)
        if let held {
            guard target.matches(held.chat), held.chat.account.utf8.elementsEqual(record.account.utf8),
                  held.sessionState == record.state, held.approvals.isEmpty,
                  held.lastSeq >= record.lastSeq else { return nil }
        }

        let failure: AgentsAction.Failure?
        switch record.state {
        case .running where agent.status == .running:
            // A running chat's published sequence identifies the turn even when its pane is closed.
            failure = nil
        case .exited where agent.status != .running && agent.status != .needsYou:
            guard let held, let start = retryableStart(held, record: record, shown: shown, chat: chat) else { return nil }
            // A notice can follow the last published update. The host requires the exact sequence for Retry.
            record.lastSeq = held.lastSeq
            failure = start
        default: return nil
        }
        return AgentsAction(target: target, branch: Data(workspace.branch.utf8), filter: projectID, projectVisit: projectVisit,
                            connection: connection, expected: record, failure: failure)
    }

    private func retryableStart(_ state: ChatState, record: BNChat, shown: ShownChat, chat: ChatController) -> AgentsAction.Failure? {
        guard state.startSteps == nil, state.retry == nil, !record.hasRetry,
              state.queue.count == Int(record.queued), let head = state.queue.first,
              !head.id.isEmpty, head.state == .accepted else { return nil }
        for entry in state.entries.reversed() {
            switch entry.body {
            case .turn, .item: return nil
            case .notice(let notice) where notice.level == .error:
                guard notice.action == "retry", !entry.id.isEmpty, entry.turnID.isEmpty else { return nil }
                let context = chat.noticeContext(of: shown, record: record, state: state)
                let buttons = NoticeActions.buttons(action: notice.action, subject: notice.subject, text: notice.text, context: context)
                guard buttons.contains(where: { $0.action == .retry }) else { return nil }
                return .init(promptID: head.id, noticeID: entry.id, notice: notice)
            default: continue
            }
        }
        return nil
    }

    func inboxRetry(for agent: DashboardAgent, in model: DashboardModel) -> AgentsAction? {
        guard model.page == .overview, model.layout() == .classic, !model.showingProjects,
              model.filter.matches(.failed), !model.isFixture, !agent.isChief,
              let chat, let held = chat.heldState(ofChat: agent.id, onHost: agent.hostID),
              held.sessionState == .exited, let prompt = held.queue.first,
              let target = model.destination(for: agent), target.matches(held.chat), model.allowsDashboardAction,
              let owner = model.owner, let board = owner.dashboard, owner.chat === chat,
              let app = model.registeredApp(), app.chat === chat, app.work === owner.work,
              let mac = LiveMachineTarget.resolve(agent.hostID, in: app), !mac.welcome.isEmpty,
              app.dashboardGeneration(agent.hostID) != nil,
              var action = self.action(for: agent), action.failure?.promptID == prompt.id,
              action.connection == ObjectIdentifier(mac.connection), action.target == target,
              action.represented(in: model, by: self)
        else { return nil }
        action.inbox = .init(visit: model.overviewVisit, placement: board.placement,
                             home: board.isInHome, prompt: prompt)
        return action
    }

    func call(for action: AgentsAction) -> AgentsCall? {
        guard let call = turnCalls[action.key], call.action == action else { return nil }
        return call
    }

    /// A hidden receipt must never make an unconfirmed command safe to resend.
    func blocks(_ action: AgentsAction) -> Bool {
        guard let call = turnCalls[action.key] else { return false }
        return call.waiting || (call.recheck == nil && call.action.request == action.request)
    }

    func feedback(for action: AgentsAction, generation: Int?, in model: DashboardModel) -> AgentsCall? {
        guard let call = call(for: action), generation == call.generation,
              call.visit == AgentsCall.Visit(action, link: self, in: model),
              model.allowsDashboardAction, action.represented(in: model, by: self),
              let agent = model.state.leads.first(where: { $0.chatKey == action.key })
        else { return nil }
        if action.inbox != nil { return inboxRetry(for: agent, in: model) == action ? call : nil }
        return arming.onScreen && model.page == .agents && self.action(for: agent) == action ? call : nil
    }

    private func stillShowing(_ action: AgentsAction, in model: DashboardModel) -> Bool {
        if action.inbox != nil {
            guard self === AgentsLink.of(model), model.allowsDashboardAction, model.inboxStarts[action.key] == action,
                  let board = model.owner?.dashboard, board.presentationWindow != nil, board.canOpenWindow,
                  !board.view.isHiddenOrHasHiddenAncestor, !PageCover.isCovered(board.view),
                  let agent = model.state.leads.first(where: { $0.chatKey == action.key }),
                  let (_, drawn, live, _) = model.currentAgent(agent, target: action.target), drawn == live
            else { return false }
            return inboxRetry(for: live, in: model) == action
        }
        guard arming.onScreen, model.page == .agents, model.allowsDashboardAction,
              accessCover?.covered != true, action.represented(in: model, by: self),
              let agent = front(in: visible(in: model.state)) else { return false }
        return self.action(for: agent) == action
    }

    @discardableResult
    func perform(_ action: AgentsAction, generation: Int, in model: DashboardModel) -> Bool {
        guard !blocks(action), stillShowing(action, in: model), let chat,
              let connection = chat.connection(action.host), ObjectIdentifier(connection) == action.connection else { return false }
        turnCalls = turnCalls.filter { key, call in
            call.waiting || model.state.leads.contains { $0.hostID == key.hostID && $0.id == key.chatID }
        }
        let visit = AgentsCall.Visit(action, link: self, in: model)
        let operation = AgentsCall(action: action, generation: generation, visit: visit)
        turnCalls[action.key] = operation
        let request = action.request
        let call = chat.enqueue(on: connection, ofHost: action.host, checking: { [weak self, weak model] in
            guard let self, let model else { return false }
            return visit == AgentsCall.Visit(action, link: self, in: model) && self.stillShowing(action, in: model)
        }) { connection in
            guard connection.chatActionGeneration == generation else { throw ChatController.Unsent() }
            try await connection.checkedChatAction(request, generation: generation)
        }
        Task { [weak self] in
            var result = operation
            result.waiting = false
            do { try await call.value }
            catch is ChatController.Unsent {
                result.recheck = UUID()
                result.error = "The chat or connection changed. Nothing was sent. Check the chat before trying again."
            }
            catch { result.error = AgentsCall.explanation(error) }
            guard let self, self.turnCalls[action.key]?.id == operation.id else { return }
            self.turnCalls[action.key] = result
        }
        return true
    }
}

struct AgentsActionButton: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var link: AgentsLink
    let action: AgentsAction
    private struct Target: Equatable {
        let action: AgentsAction
        let visit: AgentsCall.Visit
        let recheck: UUID?
    }

    @State private var displayed: (target: Target, generation: Int)?

    var body: some View {
        if action.represented(in: model, by: link) { button }
    }

    private var button: some View {
        let visit = AgentsCall.Visit(action, link: link, in: model)
        let target = Target(action: action, visit: visit, recheck: link.call(for: action)?.recheck)
        let generation = displayed?.target == target ? displayed?.generation : nil
        let enabled = generation != nil && !link.blocks(action)
        return VStack(alignment: .leading, spacing: 6) {
            DashboardSmallButton(title: action.title, look: model.look) {
                guard let displayed, displayed.target == target,
                      visit == AgentsCall.Visit(action, link: link, in: model) else { return }
                link.perform(action, generation: displayed.generation, in: model)
            }
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.5)
            .accessibilityIdentifier(action.inbox == nil
                ? (action.failure == nil ? "dashboard.agents.stop" : "dashboard.agents.retry")
                : "dashboard.needs.\(action.host).\(action.expected.chatID).retry")
            .help(action.failure == nil ? "Stop this turn and keep queued messages" : "Retry the first queued message")
            if let call = link.feedback(for: action, generation: generation, in: model) {
                Text(call.status)
                    .font(model.look.ui(12.5)).foregroundStyle(call.error == nil ? model.look.muted : model.look.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("dashboard.agents.actionStatus")
            }
        }
        .task(id: target) {
            displayed = nil
            guard let connection = link.chat?.connection(action.host), ObjectIdentifier(connection) == action.connection,
                  let generation = await connection.chatActionGeneration, !Task.isCancelled else { return }
            displayed = (target, generation)
        }
    }
}

import AppKit
import BastionKit
import Combine

/// One visit to the composer for a particular project, connection and organization.
@MainActor
final class HomeWorkspaceStart: ObservableObject {
    struct Option: Equatable, Identifiable {
        let model: NewChatModel
        let agent: BNAgent
        let effort: String
        var id: String { model.id }
        var label: String { "\(model.agentName) · \(model.name)" + (effort.isEmpty ? "" : " · \(effort)") }
    }

    struct Review: Identifiable {
        let id = UUID()
        let option: Option
        let text: String
        let generation: Int
    }

    enum Phase {
        case editing, creating, setup, chat, waiting, sending, sent, stopped
    }

    let settings: ChatSettings
    let choice: HomeProjectChoice
    private let scope: ProjectPreferenceScope
    private let model: DashboardModel
    private let controller: WorkController
    private let selected: @MainActor () -> Bool
    private let sidebarVisit: Int?
    private let workspaceCreated: UInt64?
    private let placement: UUID
    private let visit: UUID
    private let registration: Int
    private let layout: PageLayout
    private weak var app: AppModel?
    private var task: Task<Void, Never>?
    private var dismissed = false
    @Published private var generation: Int?

    @Published private(set) var phase = Phase.editing
    @Published private(set) var draft = ""
    @Published private(set) var option: Option?
    @Published private(set) var review: Review?
    @Published private(set) var issue: String?

    init?(_ item: HomeProjectSummary, controller: WorkController, model: DashboardModel,
          selected: @escaping @MainActor () -> Bool) {
        let ref = ProjectSettingsRef(hostID: item.id.hostID, projectID: item.id.projectID)
        guard !item.unavailable, !item.ambiguous, !model.isFixture, let owner = model.owner,
              let board = owner.dashboard, let app = model.registeredApp(), app.work === controller,
              let choice = controller.homeProject(item.project, in: model), choice.canCreate,
              let scope = ProjectPreferenceScope(ref, app: app),
              choice.addition?.machine == scope.machine, choice.addition?.organization == scope.organization,
              choice.repository.createdMs == item.createdMs, choice.repository.organizationID == item.organizationID,
              choice.repository.originURL.utf8.elementsEqual(item.origin), choice.repository.unknownFields.data.isEmpty,
              scope.organization.unknownFields.data.isEmpty, !choice.repository.chief,
              BastionID.isValid(scope.machine.welcome),
              [item.project.name, item.project.machine, scope.organization.name].allSatisfy(Self.safe)
        else { return nil }
        self.app = app
        self.controller = controller
        self.model = model
        self.choice = choice
        self.scope = scope
        self.selected = selected
        settings = app.chat.chatSettings
        sidebarVisit = (owner.workShell?.view.list as? WorkPanelView)?.sidebar.workspaceVisit
        workspaceCreated = controller.selected?.workspace.createdMs
        placement = board.placement
        visit = model.overviewVisit
        registration = model.appGeneration
        layout = model.layout()
        guard current() else { return nil }
    }

    nonisolated private static func safe(_ label: String) -> Bool {
        NeedsYouTestReceipt.safe(label) && !label.unicodeScalars.contains { $0.properties.isBidiControl }
    }

    var organization: String { scope.organization.name }
    var busy: Bool { phase != .editing && phase != .sent && phase != .stopped }
    var oversized: Bool { draft.utf8.count > Limits.promptTextMaxBytes }

    /// Passive checks may run during SwiftUI layout. Hit testing is reserved for live actions.
    var sameTarget: Bool {
        guard !dismissed, let app, model.registeredApp() === app, app.work === controller, app.chat.chatSettings === settings,
              let owner = model.owner, owner.chat === app.chat, let board = owner.dashboard,
              board.placement == placement, board.isInHome || board.isInFront, model.layout() == layout,
              model.appGeneration == registration, model.overviewVisit == visit, model.artifacts == nil,
              (owner.workShell?.view.list as? WorkPanelView)?.sidebar.workspaceVisit == sidebarVisit,
              controller.selected?.workspace.createdMs == workspaceCreated, selected(),
              let fresh = controller.homeProject(choice.project, in: model), fresh == choice,
              fresh.repository.originURL.utf8.elementsEqual(choice.repository.originURL.utf8),
              fresh.repository.settings.setupCommand.utf8.elementsEqual(choice.repository.settings.setupCommand.utf8),
              fresh.repository.settings.baseBranch.utf8.elementsEqual(choice.repository.settings.baseBranch.utf8),
              let live = ProjectPreferenceScope(scope.ref, app: app), live == scope,
              live.organization.accounts.elementsEqual(scope.organization.accounts, by: {
                  $0.name.utf8.elementsEqual($1.name.utf8) && $0.accountID.utf8.elementsEqual($1.accountID.utf8)
              }),
              app.hosts.values.count(where: { $0.welcomeHostID == scope.machine.welcome }) == 1
        else { return false }
        return true
    }

    private func current() -> Bool {
        guard sameTarget, let app, app.appIsActive(), !model.needsYou.windowHidden, !model.needsYou.cover.covered,
              !ProjectsSource.of(app).hasPendingEdits, let board = model.owner?.dashboard else { return false }
        return !PageCover.isCovered(board.view, in: board.view.visibleRect)
    }

    var options: [Option] {
        guard sameTarget, let app, let catalog = ProjectChatDefaults(scope.ref, app: app),
              let host = app.hosts[scope.ref.hostID] else { return [] }
        let entries = Dictionary(grouping: host.work.agents, by: \.agentID)
        let ids = Dictionary(grouping: catalog.models, by: \.id)
        let saved = catalog.choice
        let statuses = app.chat.part5.statuses[scope.ref.hostID]
        return catalog.models.compactMap { model in
            guard ids[model.id]?.count == 1, let agent = entries[model.agent]?.first,
                  AgentKinds.of(agent) != nil, agent.unknownFields.data.isEmpty,
                  Self.safe(model.name), Self.safe(model.agentName) else { return nil }
            if let status = statuses?[model.agent], !status.found || status.login == .loggedOut || status.agentID != model.agent {
                return nil
            }
            let effort = catalog.selected == model ? saved?.effort ?? "" : ""
            return Option(model: model, agent: agent, effort: effort)
        }
    }

    func prepare() async {
        guard current(), phase == .editing, generation == nil else { return }
        let ready = await scope.machine.connection.chatActionGeneration
        guard !Task.isCancelled, current(), let ready, let app, let catalog = ProjectChatDefaults(scope.ref, app: app) else {
            issue = "Check the Mac connection, then reopen the composer."
            return
        }
        generation = ready
        let initial = options
        if option == nil {
            if let project = catalog.selected {
                option = initial.first { $0.model == project }
            } else if !catalog.unavailable {
                option = initial.first { $0.model.agent == settings.newChatAgent && $0.model.model == settings.newChatModel }
            }
        }
        if initial.isEmpty { catalog.refresh(in: app) }
    }

    func refresh() {
        guard phase == .editing, review == nil, current(), let app else { return }
        ProjectChatDefaults(scope.ref, app: app)?.refresh(in: app)
    }

    private func available(_ shown: Option) -> Bool {
        options.contains { live in
            live == shown && live.id.utf8.elementsEqual(shown.id.utf8)
                && live.agent.command.elementsEqual(shown.agent.command) { $0.utf8.elementsEqual($1.utf8) }
        }
    }

    func choose(_ shown: Option) {
        guard phase == .editing, review == nil, current(), available(shown) else { return }
        option = shown
    }

    func edit(_ text: String) {
        guard phase == .editing, review == nil, sameTarget else { return }
        draft = text
    }

    var canReview: Bool {
        phase == .editing && generation != nil && review == nil && !oversized && !draft.allSatisfy(\.isWhitespace)
            && option.map { available($0) } == true
    }

    func showReview() {
        guard canReview, let option, let generation, current() else { return }
        issue = nil
        review = Review(option: option, text: draft, generation: generation)
    }

    func back(_ shown: Review) {
        guard phase == .editing, review?.id == shown.id else { return }
        review = nil
    }

    private func matches(_ shown: Review) -> Bool {
        review?.id == shown.id && shown.text.utf8.elementsEqual(draft.utf8) && option == shown.option
            && generation == shown.generation && current() && available(shown.option)
    }

    func confirm(_ shown: Review) {
        guard phase == .editing, matches(shown), controller.creatingFromHome == nil else { return }
        phase = .creating
        task = controller.startHomeMessage(choice.project.id) { [self] in
            defer { task = nil }
            do {
                try await run(shown)
            } catch {
                guard phase != .stopped else { return }
                if let failure = error as? CommandFailure { stop(failure.message) }
                else if let refusal = error as? CommandError { stop("The Mac refused this step (\(refusal.code)). \(interrupted)") }
                else { stop(interrupted) }
            }
        }
        if task == nil { stop("Another workspace action is in progress. Nothing was sent.") }
    }

    private var interrupted: String {
        switch phase {
        case .creating: "Creation was not confirmed. Check the workspace list before creating another. No message was sent."
        case .sending: "Delivery was not confirmed. Check the new chat before sending again."
        default: "The workspace was created. Check it on the Mac. No message was sent."
        }
    }

    private func stop(_ reason: String) {
        issue = reason
        review = nil
        phase = .stopped
        controller.notice(reason)
    }

    func interrupt() {
        if busy {
            task?.cancel()
            stop(interrupted)
        } else {
            review = nil
        }
    }

    func dismiss() {
        dismissed = true
        interrupt()
        draft = ""
    }

    /// Host events and command replies can arrive in either order. Wait for a
    /// fresh publication without a timer, and never outlive this presentation.
    private func wait<T>(_ check: () throws -> T?) async throws -> T {
        while true {
            try Task.checkCancellation()
            if let value = try check() { return value }
            let signal = AsyncStream<Void>.makeStream()
            let change = controller.objectWillChange.merge(with: model.objectWillChange, settings.objectWillChange)
                .sink { signal.continuation.finish() }
            defer { change.cancel() }
            for await _ in signal.stream {}
        }
    }

    private func workspace(_ expected: BNWorkspace, in work: WorkState) throws -> BNWorkspace? {
        let rows = work.workspaces.filter { $0.workspaceID == expected.workspaceID }
        guard let row = rows.first else { return nil }
        guard rows.count == 1, !work.isChiefWorkspace(row.workspaceID), row.unknownFields.data.isEmpty,
              row.projectID == scope.ref.projectID, row.createdMs == expected.createdMs, row.groupID.isEmpty,
              row.movedMs == 0, row.movedToHostID.isEmpty, row.moveID.isEmpty, row.cameFromHostID.isEmpty,
              row.archivedMs == 0, row.chiefThreadID.isEmpty,
              expected.name.isEmpty || row.name.utf8.elementsEqual(expected.name.utf8),
              expected.branch.isEmpty || row.branch.utf8.elementsEqual(expected.branch.utf8),
              !controller.hosts().contains(where: { host in
                  host.chip.id != scope.ref.hostID && host.work.workspaces.contains { $0.workspaceID == row.workspaceID }
              }) else { throw CommandFailure(message: interrupted) }
        switch row.state {
        case .creating: return row
        case .ready where !row.name.isEmpty && !row.branch.isEmpty: return row
        case .failed: throw CommandFailure(message: "Setup failed. Check the workspace on the Mac. No message was sent.")
        default: throw CommandFailure(message: interrupted)
        }
    }

    /// Automatic account selection stays with the host. Only accept the
    /// returned login if it belonged to the reviewed organization and agent.
    private func accepts(_ alias: String, for agent: BNAgent) -> Bool {
        if agent.kind == .codex && agent.hasModelProvider {
            return alias.utf8.elementsEqual("provider:\(agent.modelProvider.provider)".utf8)
        }
        let accounts = scope.organization.accounts.filter { $0.agent == AgentKinds.id(agent.kind) }
        if accounts.isEmpty || agent.kind == .acp { return alias == AgentChoices.account(forNewChat: agent, accounts: []) }
        return !alias.isEmpty && accounts.count(where: { $0.name == alias }) == 1
            && accounts.contains { $0.name.utf8.elementsEqual(alias.utf8) }
    }

    private func run(_ shown: Review) async throws {
        let target = scope.ref
        let link = scope.machine.connection
        func currentWork() throws -> WorkState {
            try Task.checkCancellation()
            guard matches(shown), let work = app?.hosts[target.hostID]?.work else { throw CommandFailure(message: interrupted) }
            return work
        }
        func request(_ body: BNCommand.OneOf_Body) async throws -> BNCommandResult.OneOf_Result? {
            let result = try await link.runWorkspaceStart(body, generation: shown.generation)
            try Task.checkCancellation()
            if case .error(let refusal) = result.result { throw CommandError(code: refusal.code, message: refusal.message) }
            return result.result
        }

        guard await link.chatActionGeneration == shown.generation, matches(shown), !Task.isCancelled else {
            throw CommandFailure(message: "The Mac or project changed. No workspace was requested.")
        }
        let create = BNCreateWorkspace.with { $0.projectID = target.projectID }
        let known = Set(controller.hosts().flatMap { $0.work.chats.map(\.chatID) })
        let made = try await controller.requestWorkspace(create, on: link, generation: shown.generation,
                                                         machine: choice.project.machine, project: choice.project.name).get()
        try Task.checkCancellation()
        guard BastionID.isValid(made.workspaceID), made.createdMs > 0, made.unknownFields.data.isEmpty else {
            throw CommandFailure(message: interrupted)
        }
        phase = .setup
        var observed: BNWorkspace?
        let ready: BNWorkspace = try await wait {
            guard let row = try workspace(observed ?? made, in: currentWork()) else {
                if observed != nil { throw CommandFailure(message: interrupted) }
                return nil
            }
            observed = row
            return row.state == .ready ? row : nil
        }

        let option = shown.option
        let chat = BNCreateChat.with {
            $0.workspaceID = made.workspaceID
            $0.agent = option.model.agent
            $0.model = option.model.model
            $0.effort = option.effort
        }
        phase = .chat
        let state = try currentWork()
        guard try workspace(ready, in: state)?.state == .ready,
              !state.chats.contains(where: { $0.workspaceID == ready.workspaceID }),
              case .chat(let first) = try await request(.createChat(chat)),
              first.workspaceID == ready.workspaceID, BastionID.isValid(first.chatID), !known.contains(first.chatID),
              first.createdMs > 0, first.unknownFields.data.isEmpty, first.agent.utf8.elementsEqual(chat.agent.utf8),
              first.model.utf8.elementsEqual(chat.model.utf8), first.effort.utf8.elementsEqual(chat.effort.utf8),
              accepts(first.account, for: option.agent), first.parentChatID.isEmpty, first.nativeSessionID.isEmpty,
              first.state == .idle || first.state == .exited, first.lastSeq == 0, first.title.isEmpty,
              first.queued == 0, first.pendingApprovals == 0, !first.hasLastTurn, !first.hasRetry
        else { throw CommandFailure(message: interrupted) }

        phase = .waiting
        func listed(afterSend: Bool = false) throws -> BNChat? {
            let work = try currentWork()
            guard try workspace(ready, in: work)?.state == .ready else { throw CommandFailure(message: interrupted) }
            let rows = work.chats.filter { $0.workspaceID == ready.workspaceID || $0.chatID == first.chatID }
            guard let listed = rows.first else { return nil }
            guard rows.count == 1, listed.chatID == first.chatID, listed.workspaceID == first.workspaceID,
                  listed.createdMs == first.createdMs, listed.agent.utf8.elementsEqual(first.agent.utf8),
                  listed.account.utf8.elementsEqual(first.account.utf8), listed.model.utf8.elementsEqual(first.model.utf8),
                  listed.effort.utf8.elementsEqual(first.effort.utf8), listed.parentChatID.isEmpty,
                  afterSend || listed == first, !controller.hosts().contains(where: { host in
                      host.chip.id != target.hostID && host.work.chats.contains { $0.chatID == first.chatID }
                  }) else { throw CommandFailure(message: interrupted) }
            return listed
        }
        _ = try await wait { try listed() }
        let send = BNSendPrompt.with {
            $0.chatID = first.chatID
            $0.promptID = BastionID.make()
            $0.blocks = [.with { $0.text = shown.text }]
        }
        guard try listed() != nil else { throw CommandFailure(message: interrupted) }
        phase = .sending
        guard case .prompt(let receipt) = try await request(.sendPrompt(send)),
              receipt.promptID == send.promptID, receipt.unknownFields.data.isEmpty,
              receipt.state == .accepted || receipt.state == .delivered else { throw CommandFailure(message: interrupted) }

        guard await link.chatActionGeneration == shown.generation, try listed(afterSend: true) != nil else {
            throw CommandFailure(message: interrupted)
        }
        phase = .sent
        review = nil
        draft = ""
        let agent = DashboardAgent(id: first.chatID, hostID: target.hostID, workspaceID: ready.workspaceID,
                                   name: "", model: first.model, task: "", status: .idle)
        DashboardController.openChat(agent, in: model.owner)
        if app?.chat.shown != ShownChat(hostID: target.hostID, workspaceID: ready.workspaceID, chatID: first.chatID) {
            controller.notice("The Mac accepted your message. Open the new chat from the workspace list.")
        }
    }
}

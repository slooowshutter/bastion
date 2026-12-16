import AppKit
import OSLog
import BastionKit

private let modelsLogger = Logger(subsystem: "bastion", category: "chat.models")
private let agentsLogger = Logger(subsystem: "bastion", category: "chat.agents")

// Card A42 (lead). The wiring of part 5 in the window: the views of cards
// A37 to A41 joined to the connection and the stores. The agent menu of
// "+" and the agent of a new chat (18.1), the pickers by capability and
// `list_models` (18.2, section 11), the answers of the approval cards
// (18.3, section 9), the agents sheet (18.4), the login terminal (18.5),
// the buttons of a blocked chat (18.6, 5.10, 5.7 rule 8) and the restore
// that needs the owner (section 16 rule 5). CONTRACTS-5.md section 18.
// Card A948: the agents of a host are the Settings window's Agents page, no
// more a sheet over the window; this file keeps what that page shows of
// them ("Installed") and runs what it asks.

/// What the chat controller keeps for part 5.
struct AgentWiring {
    /// The last answer of `check_agent` of each agent, by host and agent.
    var statuses: [String: [String: BNAgentStatus]] = [:]
    /// The agent that "+" takes in a workspace: the one it used last.
    var lastAgent: [String: String] = [:]
    /// What the model picker knows of `list_models`, by chat, with the
    /// model that the chat had when it was asked: the efforts depend on it.
    var modelLists: [String: (state: ModelPickerState, model: String)] = [:]
    /// The last list of each agent on each host, from a chat's list or the
    /// entry's own (`list_models { agent_id }`): names without a request.
    var agentLists = ModelLists()
    // The shared list names models across reconnects. Project defaults also need its live source.
    var projectLists: [String: [String: ProjectModelSource]] = [:]
    var projectListVisit: [String: UUID] = [:]
    /// The entries whose own list is on its way, as "<host>/<agent>".
    var askingAgents: Set<String> = []
    /// The entries whose own list a shown chat asked for on the connection
    /// of now, as "<host>/<agent>": once each, until the host connects again.
    var listsAsked: Set<String> = []
    /// The chats whose next choice in a picker is followed by `retry_chat`:
    /// "Choose a model" of a blocked chat.
    var retryAfterPick: Set<String> = []
    /// The notices whose buttons are hidden, by chat ("Keep it").
    var kept: [String: Set<String>] = [:]
    /// The terminals of `open_agent_login`, by terminal ID.
    var logins: [String: AgentTerminal] = [:]
    /// The agent menu that was opened last, with its host.
    var menu: (menu: NSMenu, hostID: String)?
    /// The sheet of part 5 over the window.
    var sheet: AgentSheet?
    /// Card A948. The host whose agents the Agents page shows. `nil`: none
    /// was chosen; the page takes the host of the window.
    var agentsHost: String?
    /// The form of an entry, open in the Agents page, with its host.
    var agentForm: (hostID: String, model: AgentEditModel)?
    /// Why the host refused the last command of a row of the Agents page,
    /// by host, then by `agent_id`.
    var agentErrors: [String: [String: String]] = [:]
    /// Card A948b. A command typed in a row and sent, by host, then by
    /// `agent_id`, until the registry shows it: the form of the entry opens
    /// with it, not with the command of before. Card A948c: a command that
    /// was refused (by its checks or by the host) stays too, until its text
    /// is put back: "Edit…" opens with what the row shows.
    var sentCommands: [String: [String: String]] = [:]
    /// Card A948c. Grows each time the form of an entry opens or closes: the
    /// answer of a save closes its own form, never a newer one.
    var agentFormNumber = 0
    /// Opens the Settings window at Agents. The app sets it; with none, the
    /// page shows the host the next time it is opened.
    var openAgentsPage: (@MainActor (_ hostID: String) -> Void)?
    /// The Agents pages read their rows again: each page adds its own.
    var agentsPageChanged: [@MainActor () -> Void] = []
}

/// A terminal that `open_agent_login` opened.
struct AgentTerminal {
    var hostID: String
    var agentID: String
    var account: String
    /// The line above the terminal (18.5). `nil`: none, the terminal of an
    /// install (the host typed nothing).
    var line: String?
    /// The blocked chat that goes on when the tab closes.
    var chatID: String?
    /// The tab of a login: `retry_chat` when it closes. Else, a terminal to
    /// install the agent: `retry_chat` only when `check_agent` finds it.
    var isLogin: Bool
    /// The host listed the terminal once: from then on, a list without it
    /// means that the tab closed.
    var listed = false
}

/// The sheets of part 5. Card A948: the agents of a host and the form of
/// an entry are in the Settings window's Agents page.
enum AgentSheet {
    /// The confirmation of "Start anyway" of a chat.
    case projectConfig(chat: ShownChat, kind: BNAgentKind, model: ProjectConfigModel)
    /// A restore that needs the owner.
    case checkpoint(chat: ShownChat, model: CheckpointCheckModel)
}

extension ChatController {
    /// The menu of new chats opens: each Claude Code and Codex entry whose
    /// list did not come yet, and none of whose chats has one or asks for
    /// one, is asked for it (an ACP entry lists its models only inside a
    /// chat; an entry with a model provider has them in the registry).
    ///
    /// A Codex entry with a chat of the account a new chat would get asks
    /// that chat's own list again instead, as before 25 Nov 2026: an older
    /// engine has no entry lists, and the menu keeps Codex's models there.
    func askFreshModels(inWorkspace workspaceID: String, onHost hostID: String) {
        let chats = work(ofHost: hostID)?.chats ?? []
        for agent in agents(onHost: hostID) where agent.kind == .claude || (agent.kind == .codex && !agent.hasModelProvider) {
            if agent.kind == .codex {
                let account = newChatAccount(agent.agentID, workspaceID: workspaceID, onHost: hostID)
                if let chat = chats.first(where: { $0.agent == agent.agentID && $0.account == account }) {
                    switch part5.modelLists[chat.chatID]?.state {
                    case .loading?, .loaded?: break
                    default: askModels(ShownChat(hostID: hostID, workspaceID: chat.workspaceID, chatID: chat.chatID), model: chat.model)
                    }
                    continue
                }
            }
            guard !part5.agentLists.isFresh(host: hostID, agent: agent.agentID) else { continue }
            askAgentModels(agent, onHost: hostID)
        }
    }

    /// A chat is on the screen: when its host has no list of its agent from
    /// this connection, the entry's own list is asked, once for each
    /// connection, so the chat names its model ("Opus 5.5" for `opus`)
    /// before any menu opens. A chat
    /// whose own list came, or is asked, names it; an ACP entry lists its models
    /// only inside a chat, and a model provider's are in the registry.
    func askAgentModelsEarly(for record: BNChat, of chat: ShownChat) {
        let entry = agentEntry(record.agent, onHost: chat.hostID)
        guard entry.kind == .claude || (entry.kind == .codex && !entry.hasModelProvider),
            !part5.agentLists.isFresh(host: chat.hostID, agent: entry.agentID), connection(chat.hostID) != nil
        else { return }
        // The chat's own list names its model, or is on its way.
        switch part5.modelLists[chat.chatID]?.state {
        case .loaded?, .loading?: return
        default: break
        }
        guard part5.listsAsked.insert("\(chat.hostID)/\(entry.agentID)").inserted else { return }
        askAgentModels(entry, onHost: chat.hostID)
    }

    /// The host connected again: its lists still name the models, with no
    /// blink, until a shown chat's new request replaces them.
    public func reconnected(_ hostID: String) {
        invalidateProjectModels(hostID)
        part5.agentLists.markStale(host: hostID)
        part5.listsAsked = part5.listsAsked.filter { !$0.hasPrefix("\(hostID)/") }
    }

    /// `list_models { agent_id }`: the list of an entry before any chat of it.
    /// A refusal leaves the menus with "Default" alone; it is logged, never a
    /// toast: nothing waits on it.
    func askAgentModels(_ agent: BNAgent, onHost hostID: String) {
        let key = "\(hostID)/\(agent.agentID)"
        guard let connection = connection(hostID), part5.askingAgents.insert(key).inserted else { return }
        let source = ProjectModelSource(self, hostID, agent: agent)
        let list = enqueue(on: connection, ofHost: hostID) { try await $0.listModels(agentID: agent.agentID) }
        Task {
            defer { self.part5.askingAgents.remove(key) }
            do {
                let result = try await list.value
                self.rememberModels(result, host: hostID, agent: agent.agentID, source: source)
            } catch {
                if Task.isCancelled || error is CancellationError { return }
                guard let fallback = ModelChoices.entryList(after: error, kind: agent.kind) else {
                    modelsLogger.error("list_models of \(agent.agentID, privacy: .public): \(Self.text(of: error), privacy: .public)")
                    return
                }
                self.rememberModels(fallback, host: hostID, agent: agent.agentID, source: nil)
            }
            self.render()
        }
    }

    /// Fresh-chat choices use lists from the same host and account as the new
    /// chat, else the entry's own list.
    func freshModelChoices(inWorkspace workspaceID: String, onHost hostID: String) -> [NewChatModel] {
        let registry = agents(onHost: hostID)
        let chats = work(ofHost: hostID)?.chats ?? []
        var lists: [String: BNModelList] = [:]
        for agent in registry {
            let account = newChatAccount(agent.agentID, workspaceID: workspaceID, onHost: hostID)
            for chat in chats where chat.agent == agent.agentID && chat.account == account {
                if case .loaded(let list)? = part5.modelLists[chat.chatID]?.state {
                    lists[agent.agentID] = list
                    break
                }
            }
            if lists[agent.agentID] == nil { lists[agent.agentID] = part5.agentLists.list(host: hostID, agent: agent.agentID) }
        }
        return NewChatModel.choices(agents: registry, lists: lists)
    }

    // MARK: - The default model of Settings

    /// The first machine that is connected: the Settings default of a new
    /// chat names no machine, so it offers that one's lists.
    private func firstConnectedHost() -> WorkHost? {
        currentHosts().first { isReady($0.chip.id) }
    }

    /// Settings > Chat offers the lists of the first connected machine, or
    /// "Connect a machine to choose" with none.
    func syncModelCatalog() {
        chatSettings.wantsModels = { [weak self] in self?.askSettingsModels() }
        guard let host = firstConnectedHost() else {
            chatSettings.setModelCatalog(nil)
            return
        }
        let hostID = host.chip.id
        let registry = host.work.agents
        var lists: [String: BNModelList] = [:]
        for agent in registry { lists[agent.agentID] = part5.agentLists.list(host: hostID, agent: agent.agentID) }
        let claude = registry.first { $0.kind == .claude }.flatMap { lists[$0.agentID] }
        chatSettings.setModelCatalog(NewChatModel.choices(agents: registry, lists: lists), efforts: claude?.efforts ?? [])
    }

    /// The Model row of Settings shows: Claude Code's entry of the first
    /// connected machine is asked for its list, once.
    private func askSettingsModels() {
        guard let host = firstConnectedHost() else { return }
        for agent in host.work.agents where agent.kind == .claude {
            if !part5.agentLists.isFresh(host: host.chip.id, agent: agent.agentID) { askAgentModels(agent, onHost: host.chip.id) }
        }
    }

    // MARK: - The registry

    /// The registry of agents of a host. Empty for a host of an older part.
    func agents(onHost hostID: String) -> [BNAgent] {
        work(ofHost: hostID)?.agents ?? []
    }

    private func hostName(_ hostID: String) -> String {
        chip(ofHost: hostID)?.name ?? ""
    }

    /// The entry of an agent. With none (a chat of an agent that was
    /// removed), an entry with only its ID.
    func agentEntry(_ agentID: String, onHost hostID: String) -> BNAgent {
        let id = AgentKinds.orClaude(agentID)
        if let entry = agents(onHost: hostID).first(where: { $0.agentID == id }) { return entry }
        var entry = BNAgent()
        entry.agentID = id
        if id == AgentKinds.claude.builtInID { entry.kind = .claude }
        return entry
    }

    /// The accounts of the organization of a workspace.
    func accounts(ofWorkspace workspaceID: String?, onHost hostID: String) -> [BNAgentAccount] {
        guard let work = work(ofHost: hostID),
            let workspace = work.workspaces.first(where: { $0.workspaceID == workspaceID }),
            let project = work.projects.first(where: { $0.projectID == workspace.projectID }),
            let organization = work.organizations.first(where: { $0.organizationID == project.organizationID })
        else { return [] }
        return organization.accounts
    }

    /// The account that a new chat of an agent would get in a workspace
    /// (CONTRACTS-5.md 13.1 and 18.1).
    private func newChatAccount(_ agentID: String, workspaceID: String?, onHost hostID: String) -> String {
        AgentChoices.account(forNewChat: agentEntry(agentID, onHost: hostID), accounts: accounts(ofWorkspace: workspaceID, onHost: hostID))
    }

    /// The fixture mode gives the answers of `check_agent` of its samples.
    func setAgentStatuses(_ statuses: [String: BNAgentStatus], ofHost hostID: String) {
        part5.statuses[hostID] = statuses
    }

    /// The fixture mode gives the model list of a sample chat.
    func setModelList(_ list: BNModelList, ofChat chatID: String, model: String) {
        part5.modelLists[chatID] = (.loaded(list), model)
    }

    /// The fixture mode gives the list of an agent entry of a host, as
    /// `list_models { agent_id }` would.
    func setModelList(_ list: BNModelList, ofAgent agentID: String, onHost hostID: String) {
        let source = ProjectModelSource(self, hostID, agent: agentEntry(agentID, onHost: hostID))
        rememberModels(list, host: hostID, agent: agentID, source: source)
    }

    // MARK: - The agent of a new chat (18.1)

    private static func agentKey(_ workspaceID: String) -> String { "bastion.chat.agent.\(workspaceID)" }

    /// The agent that "+" takes in a workspace: the one that it used last.
    func rememberedAgent(_ workspaceID: String) -> String? {
        if let known = part5.lastAgent[workspaceID] { return known }
        let stored = defaults?.string(forKey: Self.agentKey(workspaceID))
        if let stored { part5.lastAgent[workspaceID] = stored }
        return stored
    }

    func rememberAgent(_ agentID: String, inWorkspace workspaceID: String) {
        part5.lastAgent[workspaceID] = agentID
        defaults?.set(agentID, forKey: Self.agentKey(workspaceID))
    }

    /// The `agent` of `create_chat` for "+": empty for a host with no
    /// registry (it knows only Claude Code).
    func agentForNewChat(inWorkspace workspaceID: String, onHost hostID: String, chosen: String?) -> String {
        let agents = agents(onHost: hostID)
        guard !agents.isEmpty else { return "" }
        return chosen ?? AgentChoices.agentForNewChat(remembered: rememberedAgent(workspaceID), agents: agents)
    }

    /// The arrow after "+": the menu of the agents, with what blocks each.
    /// `check_agent` is asked for each, and the open menu changes as the
    /// answers come.
    func openAgentMenu() {
        guard let selection = selection(), let anchor = header.tabs.agentMenuAnchor else { return }
        let hostID = selection.hostID
        let workspaceID = selection.workspace.workspaceID
        let menu = AgentMenu.make(lines: menuLines(onHost: hostID)) { [weak self] action in
            self?.send(action, hostID: hostID, workspaceID: workspaceID)
        }
        part5.menu = (menu, hostID)
        checkAgents(onHost: hostID, workspaceID: workspaceID)
        popUpMenu(menu, anchor)
    }

    private func menuLines(onHost hostID: String) -> [AgentMenuLine] {
        let lines = AgentChoices.lines(agents: agents(onHost: hostID), statuses: part5.statuses[hostID] ?? [:], hostName: hostName(hostID))
        // Card A945: in a workspace that moves or moved, "+" makes no chat
        // (CONTRACTS-8.md 7.12): each agent is off, with the reason.
        guard let selection = selection(), selection.hostID == hostID,
            let moved = movedReason(ofWorkspace: selection.workspace.workspaceID, onHost: hostID)
        else { return lines }
        return lines.map { line in
            var off = line
            off.isBlocked = true
            off.note = moved
            off.buttons = []
            return off
        }
    }

    func send(_ action: AgentMenuAction, hostID: String, workspaceID: String) {
        switch action {
        case .newChat(let agentID):
            Task { await self.newChat(inWorkspace: workspaceID, onHost: hostID, agent: agentID) }
        case .line(let agentID, let line):
            run(line, agentID: agentID, workspaceID: workspaceID, onHost: hostID)
        case .manageAgents:
            openAgentsSheet(onHost: hostID)
        }
    }

    /// A button under a blocked line of the menu or of a row of the Agents
    /// page (`onPage`: a refusal shows on that row).
    private func run(_ line: AgentLineAction, agentID: String, workspaceID: String?, onHost hostID: String, onPage: Bool = false) {
        let account = newChatAccount(agentID, workspaceID: workspaceID, onHost: hostID)
        switch line {
        case .copyInstall(let command):
            copy(command)
        case .openTerminal:
            openAgentTerminal(agentID, account: account, onHost: hostID, chatID: nil, isLogin: false, onPage: onPage)
        case .checkAgain:
            checkAgent(agentID, account: account, onHost: hostID, byOwner: true) { _ in }
        case .logIn:
            openAgentTerminal(agentID, account: account, onHost: hostID, chatID: nil, isLogin: true, onPage: onPage)
        }
    }

    /// The install command on the pasteboard. The app never runs it.
    private func copy(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    // MARK: - `check_agent`

    /// Asks `check_agent` for every agent of a host, with the account that
    /// a new chat in the workspace would get.
    private func checkAgents(onHost hostID: String, workspaceID: String?) {
        for agent in agents(onHost: hostID) {
            let account = newChatAccount(agent.agentID, workspaceID: workspaceID, onHost: hostID)
            checkAgent(agent.agentID, account: account, onHost: hostID) { _ in }
        }
    }

    /// One `check_agent`. Its answer is kept and shown in the menu and the
    /// sheet; `then` gets it. An error is logged: the line keeps its last
    /// state, which is never a dead end. `byOwner`: "Check again" was
    /// clicked, and its failure is told to the owner too; a check of the
    /// app's own stays in the log.
    private func checkAgent(
        _ agentID: String, account: String, onHost hostID: String, byOwner: Bool = false, then: @escaping @MainActor (BNAgentStatus) -> Void
    ) {
        let name = AgentKinds.name(ofAgent: agentID, in: agents(onHost: hostID))
        guard let connection = connection(hostID) else {
            agentsLogger.error("check_agent \(agentID, privacy: .public): no connection to this host")
            if byOwner { notice("\(name) was not checked: no connection to this host") }
            return
        }
        let check = enqueue(on: connection, ofHost: hostID) { try await $0.checkAgent(agentID, account: account) }
        Task {
            do {
                let status = try await check.value
                self.part5.statuses[hostID, default: [:]][agentID] = status
                self.agentStatusChanged(onHost: hostID)
                then(status)
            } catch {
                // The line keeps its last state: a log, and a toast only for the owner's click.
                agentsLogger.error("check_agent \(agentID, privacy: .public): \(Self.text(of: error), privacy: .public)")
                if byOwner, !(error is CancellationError) { self.notice("\(name) was not checked: \(Self.text(of: error))") }
            }
        }
    }

    private func agentStatusChanged(onHost hostID: String) {
        if let open = part5.menu, open.hostID == hostID {
            AgentMenu.update(open.menu, lines: menuLines(onHost: hostID))
        }
        if part5.agentsHost == hostID { agentsPageChanged() }
    }

    // MARK: - The agents of a host: the Agents page (18.4, card A948)

    /// The agents of a host, from the menu of the app, "Manage agents…" of
    /// the menu of "+" and of a blocked chat, and "MCP servers…" of a
    /// host's menu: the Settings window opens at Agents with this host, and
    /// `check_agent` asks again for each of its agents.
    public func openAgentsSheet(onHost hostID: String) {
        showAgents(onHost: hostID)
        part5.openAgentsPage?(hostID)
    }

    /// The Agents page shows the agents of `hostID`: `check_agent` for each,
    /// with the account that a new chat in the selected workspace would get.
    /// A form of another host closes.
    func showAgents(onHost hostID: String) {
        if part5.agentForm.map({ $0.hostID != hostID }) == true {
            part5.agentForm = nil
            part5.agentFormNumber += 1
        }
        part5.agentsHost = hostID
        checkAgents(onHost: hostID, workspaceID: selectedWorkspace(onHost: hostID))
        agentsPageChanged()
    }

    /// What "Installed" of the Agents page shows for a host: its rows, the
    /// reason of the last refusal of each, and the form that is open.
    func agentsSection(onHost hostID: String) -> AgentsSheetModel {
        var model = AgentsSheetModel()
        model.hostName = hostName(hostID)
        let chats = work(ofHost: hostID)?.chats ?? []
        model.rows = AgentRegistry.rows(agents: agents(onHost: hostID), statuses: part5.statuses[hostID] ?? [:], chats: chats, hostName: model.hostName)
        model.versions = (part5.statuses[hostID] ?? [:]).compactMapValues { $0.found ? $0.version : nil }
        model.rowErrors = part5.agentErrors[hostID] ?? [:]
        if let form = part5.agentForm, form.hostID == hostID { model.form = form.model }
        forgetShownCommands(onHost: hostID)
        return model
    }

    /// Card A948c. A command of a row that the registry shows now is no longer kept for its form.
    private func forgetShownCommands(onHost hostID: String) {
        guard let sent = part5.sentCommands[hostID], !sent.isEmpty else { return }
        let agents = agents(onHost: hostID)
        for (agentID, command) in sent where agents.first(where: { $0.agentID == agentID })?.command == Self.parts(command) {
            part5.sentCommands[hostID]?[agentID] = nil
        }
    }

    /// The workspace of the window, when it is on this host.
    private func selectedWorkspace(onHost hostID: String) -> String? {
        selection().flatMap { $0.hostID == hostID ? $0.workspace.workspaceID : nil }
    }

    private func agentsPageChanged() {
        for changed in part5.agentsPageChanged { changed() }
    }

    /// The reason of the last refusal of a row; nil clears it.
    private func setRowError(_ text: String?, agentID: String, onHost hostID: String) {
        part5.agentErrors[hostID, default: [:]][agentID] = text
        agentsPageChanged()
    }

    /// A pick on the "Installed" rows of the Agents page.
    func send(_ action: AgentsSheetAction) {
        guard let hostID = part5.agentsHost else { return }
        switch action {
        case .add:
            // Card A948c: an open form is never replaced; it is saved or cancelled first.
            guard part5.agentForm?.hostID != hostID else { return }
            part5.agentForm = (hostID, AgentEditModel())
            part5.agentFormNumber += 1
        case .edit(let agentID):
            guard part5.agentForm?.hostID != hostID else { return }
            guard let agent = agents(onHost: hostID).first(where: { $0.agentID == agentID }), !agent.builtIn else { return }
            var model = AgentEditModel()
            model.draft = AgentDraft(agent: agent)
            // A command typed in the row that the registry does not show yet (card A948b).
            if let sent = part5.sentCommands[hostID]?[agentID] {
                if Self.parts(sent) == agent.command {
                    part5.sentCommands[hostID]?[agentID] = nil
                } else {
                    model.draft.command = sent
                }
            }
            part5.agentForm = (hostID, model)
            part5.agentFormNumber += 1
        case .remove(let agentID):
            removeAgent(agentID, onHost: hostID)
        case .setCommand(let rowHost, let agentID, let command):
            // A row of a host that the page no longer shows: its text is dropped, nothing is sent (card A948b).
            guard rowHost == hostID else { return }
            setCommand(command, ofAgent: agentID, onHost: hostID)
        case .line(let agentID, let line):
            part5.agentErrors[hostID]?[agentID] = nil
            run(line, agentID: agentID, workspaceID: selectedWorkspace(onHost: hostID), onHost: hostID, onPage: true)
        }
        agentsPageChanged()
    }

    private func removeAgent(_ agentID: String, onHost hostID: String) {
        guard let connection = connection(hostID) else {
            setRowError("no connection to this host", agentID: agentID, onHost: hostID)
            return
        }
        let remove = enqueue(on: connection, ofHost: hostID) { try await $0.removeAgent(agentID) }
        Task {
            var error: String?
            do {
                try await remove.value
            } catch let failure {
                error = Self.text(of: failure)
            }
            // The host lists the change; the row only says why it refused.
            self.setRowError(error, agentID: agentID, onHost: hostID)
        }
    }

    /// The command of an entry, typed in its row: the same checks and the
    /// same `upsert_agent` as "Save" of its form, with only the command
    /// changed. A built-in entry is never edited (18.4). The first problem,
    /// or the host's refusal, shows on the row.
    private func setCommand(_ command: String, ofAgent agentID: String, onHost hostID: String) {
        guard let agent = agents(onHost: hostID).first(where: { $0.agentID == agentID }), !agent.builtIn else { return }
        var draft = AgentDraft(agent: agent)
        // The text put back as it is: nothing to send, and the row's error goes.
        guard Self.parts(command) != agent.command else {
            part5.agentErrors[hostID]?[agentID] = nil
            part5.sentCommands[hostID]?[agentID] = nil
            return
        }
        // Card A948c: kept for the entry's form, refused or not.
        part5.sentCommands[hostID, default: [:]][agentID] = command
        draft.command = command
        if let problem = draft.problems.first {
            part5.agentErrors[hostID, default: [:]][agentID] = problem
            return
        }
        part5.agentErrors[hostID]?[agentID] = nil
        guard let connection = connection(hostID) else {
            part5.agentErrors[hostID, default: [:]][agentID] = "no connection to this host"
            return
        }
        let entry = draft.agent(existing: agents(onHost: hostID))
        let upsert = enqueue(on: connection, ofHost: hostID) { _ = try await $0.upsertAgent(entry) }
        Task {
            do {
                try await upsert.value
                self.setRowError(nil, agentID: agentID, onHost: hostID)
            } catch {
                // Not saved: its form opens with the row's text, which the row still shows (card A948c).
                self.setRowError(Self.text(of: error), agentID: agentID, onHost: hostID)
            }
        }
    }

    /// The parts of a command, split by white space, as `AgentDraft` splits them.
    private static func parts(_ command: String) -> [String] {
        command.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// A change of the form of an entry in the Agents page.
    func send(_ action: AgentEditAction) {
        guard let open = part5.agentForm else { return }
        let hostID = open.hostID
        var model = open.model
        switch action {
        case .changed(let draft):
            model.draft = draft
            part5.agentForm = (hostID, model)
        case .save(let draft):
            guard !model.isSaving, draft.problems.isEmpty else { return }
            guard let connection = connection(hostID) else {
                model.error = "no connection to this host"
                part5.agentForm = (hostID, model)
                break
            }
            model.draft = draft
            model.isSaving = true
            model.error = ""
            part5.agentForm = (hostID, model)
            let entry = draft.agent(existing: agents(onHost: hostID))
            let upsert = enqueue(on: connection, ofHost: hostID) { _ = try await $0.upsertAgent(entry) }
            // Card A948c: the answer is for this form only.
            let number = part5.agentFormNumber
            Task {
                do {
                    try await upsert.value
                    guard self.part5.agentForm?.hostID == hostID, self.part5.agentFormNumber == number else { return }
                    self.part5.agentForm = nil
                    self.part5.agentFormNumber += 1
                } catch {
                    guard var current = self.part5.agentForm, current.hostID == hostID, self.part5.agentFormNumber == number else { return }
                    current.model.isSaving = false
                    current.model.error = Self.text(of: error)
                    self.part5.agentForm = current
                }
                self.agentsPageChanged()
            }
        case .logIn:
            let agentID = model.draft.agentID
            guard !agentID.isEmpty else { return }
            openAgentTerminal(
                agentID, account: newChatAccount(agentID, workspaceID: selectedWorkspace(onHost: hostID), onHost: hostID), onHost: hostID,
                chatID: nil, isLogin: true, onPage: true)
        case .cancel:
            guard !model.isSaving else { return }
            part5.agentForm = nil
            part5.agentFormNumber += 1
        }
        agentsPageChanged()
    }

    // MARK: - The login terminal (18.5)

    /// `open_agent_login`, then the terminal shows with its line. From the
    /// Agents page (`onPage`), its form closes and the window comes in front
    /// of Settings: the owner looks at the terminal now.
    private func openAgentTerminal(_ agentID: String, account: String, onHost hostID: String, chatID: String?, isLogin: Bool, onPage: Bool = false) {
        guard let connection = connection(hostID) else {
            agentCommandFailed("no connection to this host", agentID: agentID, onHost: hostID, onPage: onPage)
            return
        }
        let open = enqueue(on: connection, ofHost: hostID) { try await $0.openAgentLogin(agentID, account: account) }
        Task {
            do {
                let terminal = try await open.value
                let line =
                    isLogin
                    ? NoticeActions.loginLine(agent: self.agentEntry(agentID, onHost: hostID), status: self.part5.statuses[hostID]?[agentID]) : nil
                self.part5.logins[terminal.terminalID] = AgentTerminal(
                    hostID: hostID, agentID: agentID, account: account, line: line, chatID: chatID, isLogin: isLogin)
                if onPage {
                    if self.part5.agentForm?.hostID == hostID { self.part5.agentForm = nil }
                    self.agentsPageChanged()
                    if let window = self.shell.window, window.isVisible || window.isMiniaturized { window.makeKeyAndOrderFront(nil) }
                }
                self.showTerminal(hostID, terminal.terminalID)
            } catch {
                self.agentCommandFailed(Self.text(of: error), agentID: agentID, onHost: hostID, onPage: onPage)
            }
        }
    }

    /// The reason of a refusal: from the Agents page, in the form of the
    /// entry when it is open, else on its row; else above the composer.
    private func agentCommandFailed(_ text: String, agentID: String, onHost hostID: String, onPage: Bool) {
        guard onPage else {
            showNotice(text)
            return
        }
        if var form = part5.agentForm, form.hostID == hostID, form.model.draft.agentID == agentID {
            form.model.error = text
            part5.agentForm = form
            agentsPageChanged()
        } else {
            setRowError(text, agentID: agentID, onHost: hostID)
        }
    }

    /// The line above a terminal of `open_agent_login`. `nil` for every
    /// other terminal, and for a terminal to install an agent.
    public func loginLine(ofTerminal terminalID: String) -> String? {
        part5.logins[terminalID]?.line
    }

    /// True for a terminal of `open_agent_login`: it belongs to no
    /// workspace, and shows in the tabs of every one while it is open.
    public func isAgentTerminal(_ terminalID: String) -> Bool {
        part5.logins[terminalID] != nil
    }

    /// The terminals that a host lists now. A terminal of `open_agent_login`
    /// that was listed and is not any more was closed: `check_agent` again,
    /// and a blocked chat goes on (`retry_chat`).
    public func terminalsListed(_ terminalIDs: Set<String>, onHost hostID: String) {
        for (terminalID, terminal) in part5.logins where terminal.hostID == hostID {
            if terminalIDs.contains(terminalID) {
                part5.logins[terminalID]?.listed = true
                continue
            }
            guard terminal.listed else { continue }
            part5.logins[terminalID] = nil
            if terminal.isLogin { invalidateProjectModels(hostID) }
            checkAgent(terminal.agentID, account: terminal.account, onHost: hostID) { [weak self] status in
                guard let self, let chatID = terminal.chatID, terminal.isLogin || status.found else { return }
                self.retry(chatID, onHost: hostID)
            }
        }
    }

    // MARK: - The model picker (18.2, section 11)

    /// The agent of a chat lists its models: Claude Code always (the host
    /// holds its list, 25 Nov 2026), any other with `model_list`.
    func listsModels(_ record: BNChat, onHost hostID: String) -> Bool {
        agentEntry(record.agent, onHost: hostID).kind == .claude || ChatCapabilities(record.capabilities).hasModelList
    }

    /// What the model picker of a chat shows. A list of another model of the
    /// chat is asked again: its efforts are of that one. A chat with no list
    /// of its own yet shows the last list of its agent on the host; an agent
    /// that lists no models offers "Default" alone.
    func modelList(of chat: ShownChat, record: BNChat) -> ModelPickerState? {
        guard listsModels(record, onHost: chat.hostID) else {
            return .loaded(borrowed(part5.agentLists.list(host: chat.hostID, agent: record.agent), by: record, onHost: chat.hostID) ?? ModelChoices.defaultOnly)
        }
        guard let known = part5.modelLists[chat.chatID] else {
            return borrowed(part5.agentLists.list(host: chat.hostID, agent: record.agent), by: record, onHost: chat.hostID).map { .loaded($0) }
        }
        if known.model != record.model, known.state != .loading {
            askModels(chat, model: record.model)
            return part5.modelLists[chat.chatID]?.state
        }
        return known.state
    }

    /// The entry's own list as a chat with no list of its own shows it: its
    /// models name the chat's model, but its efforts are of the entry's
    /// default model, so a chat of any agent but Claude Code (whose efforts
    /// are the same for each model) borrows none: the owner never picks an
    /// effort that the chat's model lacks.
    private func borrowed(_ list: BNModelList?, by record: BNChat, onHost hostID: String) -> BNModelList? {
        guard var list, agentEntry(record.agent, onHost: hostID).kind != .claude else { return list }
        list.efforts = []
        return list
    }

    /// `list_models`: the picker waits with a spinner, then shows the
    /// models, or the error with "Try again". Claude Code on an older engine
    /// has no list: "Default" alone, with no error.
    func askModels(_ chat: ShownChat, model: String) {
        part5.modelLists[chat.chatID] = (.loading, model)
        let agent = agentEntry(record(of: chat)?.agent ?? state(in: chat).chat.agent, onHost: chat.hostID)
        guard let connection = connection(chat.hostID) else {
            // The last list of the agent stays shown; with none, the reason.
            let last = part5.agentLists.list(host: chat.hostID, agent: agent.agentID)
            var record = BNChat()
            record.agent = agent.agentID
            part5.modelLists[chat.chatID] = (borrowed(last, by: record, onHost: chat.hostID).map { .loaded($0) } ?? .failed("no connection to this host"), model)
            return
        }
        let source = ProjectModelSource(self, chat.hostID, agent: agent, chatID: chat.chatID)
        let list = enqueue(on: connection, ofHost: chat.hostID) { try await $0.listModels(chat.chatID) }
        Task {
            let state: ModelPickerState
            do {
                let models = try await list.value
                self.rememberModels(models, host: chat.hostID, agent: agent.agentID, source: source?.model == model ? source : nil)
                state = .loaded(models)
            } catch {
                if let fallback = ModelChoices.list(after: error, kind: agent.kind) {
                    state = .loaded(fallback)
                } else {
                    state = .failed(Self.text(of: error))
                    if self.shown != chat, !(error is CancellationError) { self.notice("The model list did not load: \(Self.text(of: error))") }
                }
            }
            // A newer question of the same chat wins.
            guard self.part5.modelLists[chat.chatID]?.model == model, self.part5.modelLists[chat.chatID]?.state == .loading else { return }
            self.part5.modelLists[chat.chatID] = (state, model)
            self.render()
        }
    }

    /// A choice of the model or the effort picker: `update_chat`, and after
    /// "Choose a model" of a blocked chat, `retry_chat` (18.6).
    func pick(model: String? = nil, effort: String? = nil, in chat: ShownChat) {
        let retries = part5.retryAfterPick.remove(chat.chatID) != nil
        let what = model == nil ? "The effort was not changed" : "The model was not changed"
        guard let connection = connection(chat.hostID) else {
            fail(what, "no connection to this host", in: chat)
            return
        }
        let rejected = model.map { dataModelPick($0, in: chat) }
        let update = enqueue(on: connection, ofHost: chat.hostID) { _ = try await $0.updateChat(chat.chatID, model: model, effort: effort) }
        Task {
            do {
                try await update.value
            } catch {
                rejected?()
                self.fail(what, error, in: chat)
                return
            }
            if retries { self.retry(chat.chatID, onHost: chat.hostID) }
        }
    }

    // MARK: - Approvals (18.3, section 9)

    /// A button of an approval card of part 5, of the chat in front.
    func answer(_ requestID: String, with answer: ApprovalAnswer) {
        guard let shown else { return }
        self.answer(requestID, with: answer, in: shown)
    }

    /// A button of an approval card of part 5, of a chat on the screen.
    func answer(_ requestID: String, with answer: ApprovalAnswer, in chat: ShownChat) {
        switch answer {
        case .decision(let decision):
            self.answer(requestID, decision: decision, in: chat)
        case .choice(let id, let kind):
            command("The answer was not sent", onHost: chat.hostID, in: chat) {
                try await $0.answerApproval(requestID, in: chat.chatID, decision: kind, choiceID: id)
            }
        }
    }

    // MARK: - A blocked chat (18.6)

    /// What the buttons under a notice need to know of the chat.
    func noticeContext(of chat: ShownChat, record: BNChat, state: ChatState) -> NoticeContext {
        let entry = agentEntry(record.agent, onHost: chat.hostID)
        let lives = state.sessionState != .exited && state.sessionState != .unspecified
        return NoticeContext(
            agentID: entry.agentID, agentName: entry.name.isEmpty ? entry.agentID : entry.name, hostName: hostName(chat.hostID), processLives: lives)
    }

    private static func keptKey(_ chatID: String) -> String { "bastion.chat.kept.\(chatID)" }

    /// The notices of a chat whose buttons the owner hid.
    func keptNotices(of chatID: String) -> Set<String> {
        if let known = part5.kept[chatID] { return known }
        let stored = Set(defaults?.stringArray(forKey: Self.keptKey(chatID)) ?? [])
        part5.kept[chatID] = stored
        return stored
    }

    private func keep(_ rowID: String, of chatID: String) {
        var kept = keptNotices(of: chatID)
        kept.insert(rowID)
        part5.kept[chatID] = kept
        defaults?.set(kept.sorted(), forKey: Self.keptKey(chatID))
    }

    /// A button under a notice of the chat in front.
    func run(_ action: NoticeButtonAction, rowID: String) {
        guard let shown else { return }
        run(action, rowID: rowID, in: shown)
    }

    /// A button under a notice of a chat on the screen.
    func run(_ action: NoticeButtonAction, rowID: String, in chat: ShownChat) {
        // Card A945b: a button that sends for a workspace that moves or
        // moved is off there, and sends nothing (CONTRACTS-8.md 7.12).
        guard !action.sendsForTheWorkspace || movedReason(of: chat) == nil else { return }
        let record = record(of: chat) ?? state(in: chat).chat
        let agentID = AgentKinds.orClaude(record.agent)
        let account = record.account
        switch action {
        case .copyInstall(let command):
            copy(command)
        case .openAgentTerminal:
            openAgentTerminal(agentID, account: account, onHost: chat.hostID, chatID: chat.chatID, isLogin: false)
        case .checkAgain:
            checkAgent(agentID, account: account, onHost: chat.hostID, byOwner: true) { [weak self] status in
                if status.found { self?.retry(chat.chatID, onHost: chat.hostID) }
            }
        case .logIn:
            openAgentTerminal(agentID, account: account, onHost: chat.hostID, chatID: chat.chatID, isLogin: true)
        case .startNewSession:
            confirmNewSession { [weak self] confirmed in
                guard confirmed, let self else { return }
                self.commandThenRetry(chat) { _ = try await $0.updateChat(chat.chatID, newSession: true) }
            }
        case .chooseModel:
            part5.retryAfterPick.insert(chat.chatID)
            openModelPicker(of: chat)
        case .manageAgents:
            openAgentsSheet(onHost: chat.hostID)
        case .openFile(let path):
            openFile(path)
        case .showFolder(let path):
            showFolder(path)
        case .openTerminalThere:
            openTerminalThere(chat.hostID, chat.workspaceID)
        case .startAnyway:
            startAnyway(chat, agentID: agentID)
        case .removeNestedRepo(let path):
            guard let connection = connection(chat.hostID) else {
                showNotice("no connection to this host", in: chat)
                return
            }
            let remove = enqueue(on: connection, ofHost: chat.hostID) { try await $0.removeNestedRepo(workspaceID: chat.workspaceID, path: path) }
            Task {
                do {
                    try await remove.value
                    self.keep(rowID, of: chat.chatID)
                    self.renderPane(of: chat)
                } catch {
                    self.showNotice(Self.text(of: error), in: chat)
                }
            }
        case .keepNestedRepo:
            keep(rowID, of: chat.chatID)
            renderPane(of: chat)
        case .retry:
            retry(chat.chatID, onHost: chat.hostID)
        case .stopThenRetry:
            commandThenRetry(chat) { try await $0.stopChat(chat.chatID) }
        }
    }

    /// `retry_chat` of a chat. A refusal shows above the composer.
    func retry(_ chatID: String, onHost hostID: String) {
        // Card A945b: not for a chat of a workspace that moves or moved.
        if let workspaceID = workspaceID(ofChat: chatID, onHost: hostID), movedReason(ofWorkspace: workspaceID, onHost: hostID) != nil { return }
        guard let connection = connection(hostID) else {
            showNotice("no connection to this host")
            return
        }
        let retry = enqueue(on: connection, ofHost: hostID) { try await $0.retryChat(chatID) }
        Task {
            do {
                try await retry.value
            } catch {
                self.showNotice(Self.text(of: error))
            }
        }
    }

    /// The workspace of a chat: from its pane, else from the list of its host.
    private func workspaceID(ofChat chatID: String, onHost hostID: String) -> String? {
        slots[chatID]?.chat.workspaceID ?? work(ofHost: hostID)?.chats.first { $0.chatID == chatID }?.workspaceID
    }

    /// A command, then `retry_chat` when the host took it. The retry takes
    /// its place in the queue once the command is answered: it needs it.
    private func commandThenRetry(_ chat: ShownChat, _ first: @escaping @Sendable (isolated Connection) async throws -> Void) {
        guard movedReason(of: chat) == nil else { return }
        guard let connection = connection(chat.hostID) else {
            showNotice("no connection to this host", in: chat)
            return
        }
        let command = enqueue(on: connection, ofHost: chat.hostID, first)
        Task {
            do {
                try await command.value
                try await self.enqueue(on: connection, ofHost: chat.hostID) { try await $0.retryChat(chat.chatID) }.value
            } catch {
                self.showNotice(Self.text(of: error), in: chat)
            }
        }
    }

    /// "Choose a model": the model picker of the composer of `chat` opens.
    private func openModelPicker(of chat: ShownChat) {
        guard let pane = slots[chat.chatID]?.pane, let pill = Self.view(in: pane.composer, ComposerID.model), let menu = pill.menu else { return }
        popUpMenu(menu, pill)
    }

    private static func view(in root: NSView, _ id: String) -> NSView? {
        if root.identifier?.rawValue == id { return root }
        for child in root.subviews {
            if let hit = view(in: child, id) { return hit }
        }
        return nil
    }

    // MARK: - "Start anyway" (5.10 rules 4 and 5)

    private func startAnyway(_ chat: ShownChat, agentID: String) {
        let entry = agentEntry(agentID, onHost: chat.hostID)
        var model = ProjectConfigModel()
        model.agentName = entry.name.isEmpty ? entry.agentID : entry.name
        let kind = entry.kind == .unspecified ? BNAgentKind.claude : entry.kind
        part5.sheet = .projectConfig(chat: chat, kind: kind, model: model)
        renderSheet()
        readProjectConfig(chat, kind: kind)
    }

    /// `read_project_config`: the confirmation shows the files.
    private func readProjectConfig(_ chat: ShownChat, kind: BNAgentKind) {
        guard let connection = connection(chat.hostID) else {
            changeProjectConfig(of: chat) { $0.error = "no connection to this host" }
            return
        }
        let read = enqueue(on: connection, ofHost: chat.hostID) { try await $0.readProjectConfig(workspaceID: chat.workspaceID, kind: kind) }
        Task {
            do {
                let config = try await read.value
                self.changeProjectConfig(of: chat) { $0.config = config }
            } catch {
                self.changeProjectConfig(of: chat) { $0.error = Self.text(of: error) }
            }
        }
    }

    private func changeProjectConfig(of chat: ShownChat, _ change: (inout ProjectConfigModel) -> Void) {
        guard case .projectConfig(let open, let kind, var model)? = part5.sheet, open == chat else { return }
        change(&model)
        part5.sheet = .projectConfig(chat: chat, kind: kind, model: model)
        renderSheet()
    }

    func send(_ action: ProjectConfigAction) {
        guard case .projectConfig(let chat, let kind, var model)? = part5.sheet else { return }
        switch action {
        case .cancel:
            part5.sheet = nil
            renderSheet()
        case .allow(let digest):
            guard !model.isAllowing else { return }
            guard let connection = connection(chat.hostID) else {
                changeProjectConfig(of: chat) { $0.error = "no connection to this host" }
                return
            }
            model.isAllowing = true
            model.error = ""
            part5.sheet = .projectConfig(chat: chat, kind: kind, model: model)
            renderSheet()
            let allow = enqueue(on: connection, ofHost: chat.hostID) {
                try await $0.allowProjectConfig(workspaceID: chat.workspaceID, kind: kind, digest: digest)
            }
            Task {
                do {
                    try await allow.value
                } catch {
                    // The files changed since they were shown: the owner
                    // sees them again before he allows them.
                    let changed = (error as? CommandError)?.code == .failedPrecondition
                    self.changeProjectConfig(of: chat) {
                        $0.isAllowing = false
                        $0.error = Self.text(of: error)
                        if changed { $0.config = nil }
                    }
                    if changed { self.readProjectConfig(chat, kind: kind) }
                    return
                }
                if case .projectConfig(let open, _, _)? = self.part5.sheet, open == chat {
                    self.part5.sheet = nil
                    self.renderSheet()
                }
                self.retry(chat.chatID, onHost: chat.hostID)
            }
        }
    }

    // MARK: - A restore that needs the owner (section 16 rule 5)

    /// `restore_checkpoint` with a check. The result `check_needed`, and a
    /// checkpoint that is gone or damaged, show the question.
    func restore(_ chat: ShownChat, n: UInt32, check: BNCheckpointCheck) {
        // Card A945b: no restore in a workspace that moves or moved (CONTRACTS-8.md 7.12).
        guard movedReason(of: chat) == nil else { return }
        guard let connection = connection(chat.hostID) else {
            fail("The files were not restored", "no connection to this host", in: chat)
            return
        }
        let restore = enqueue(on: connection, ofHost: chat.hostID) {
            try await $0.restoreCheckpoint(workspaceID: chat.workspaceID, n: n, chatID: chat.chatID, check: check)
        }
        Task {
            do {
                switch try await restore.value {
                case .restored:
                    if case .checkpoint(let open, _)? = self.part5.sheet, open == chat {
                        self.part5.sheet = nil
                        self.renderSheet()
                    }
                case .checkNeeded(let needed):
                    self.showCheckpoint(.checkNeeded(n: needed.n, estimatedMs: needed.estimatedMs), of: chat)
                }
            } catch let error as CommandError where error.code == .failedPrecondition && NoticeActions.checkpointProblem(fromMessage: error.message) != nil {
                if let problem = NoticeActions.checkpointProblem(fromMessage: error.message) { self.showCheckpoint(problem, of: chat) }
            } catch {
                if case .checkpoint(let open, var model)? = self.part5.sheet, open == chat {
                    model.isWorking = false
                    model.error = Self.text(of: error)
                    self.part5.sheet = .checkpoint(chat: chat, model: model)
                    self.renderSheet()
                } else {
                    self.fail("The files were not restored", error, in: chat)
                }
            }
        }
    }

    private func showCheckpoint(_ problem: CheckpointProblem, of chat: ShownChat) {
        part5.sheet = .checkpoint(chat: chat, model: CheckpointCheckModel(problem: problem))
        renderSheet()
    }

    func send(_ action: CheckpointCheckAction) {
        guard case .checkpoint(let chat, var model)? = part5.sheet else { return }
        switch action {
        case .checkThenRestore(let n):
            guard !model.isWorking else { return }
            model.isWorking = true
            model.error = ""
            part5.sheet = .checkpoint(chat: chat, model: model)
            restore(chat, n: n, check: .full)
        case .askNoCheck:
            model.isConfirmingNoCheck = true
            part5.sheet = .checkpoint(chat: chat, model: model)
        case .restoreNoCheck(let n):
            guard !model.isWorking else { return }
            model.isWorking = true
            model.error = ""
            part5.sheet = .checkpoint(chat: chat, model: model)
            restore(chat, n: n, check: BNCheckpointCheck.none)
        case .chooseAnother:
            // The checkpoints of the workspace are the messages of the
            // owner, each with "Restore to here": the list shows the one
            // before the checkpoint that cannot be restored.
            part5.sheet = nil
            renderSheet()
            if let pane = slots[chat.chatID]?.pane {
                pane.applyOffScreen()
                pane.list.showRestorePoint(near: model.n)
            }
            return
        case .cancel:
            part5.sheet = nil
        }
        renderSheet()
    }

    // MARK: - The sheets

    /// Draws the sheet of part 5 that is open. False: none is.
    func renderAgentSheet() -> Bool {
        guard let sheet = part5.sheet else { return false }
        switch sheet {
        case .projectConfig(_, _, let model):
            if let view = overlay?.content as? ProjectConfigSheet {
                if view.model != model { view.model = model }
                return true
            }
            let view = ProjectConfigSheet(model: model)
            view.onAction = { [weak self] action in self?.send(action) }
            present(view, size: ProjectConfigSheet.size) { [weak self] in self?.send(ProjectConfigAction.cancel) }
        case .checkpoint(_, let model):
            if let view = overlay?.content as? CheckpointCheckSheet {
                if view.model != model { view.model = model }
                return true
            }
            let view = CheckpointCheckSheet(model: model)
            view.onAction = { [weak self] action in self?.send(action) }
            present(view, size: CheckpointCheckSheet.size) { [weak self] in self?.send(CheckpointCheckAction.cancel) }
        }
        return true
    }

    private func present(_ view: NSView, size: NSSize, onCancel: @escaping @MainActor () -> Void) {
        let holder = SheetOverlay(content: view, size: size)
        holder.onCancel = onCancel
        overlay = holder
        shell.setSheet(holder)
        shell.window?.makeFirstResponder(holder)
    }
}

/// A terminal of `open_agent_login` with its line above it (18.5): the
/// line `LoginTerminalBar`, `Theme.Chat.loginBarHeight` high, and the
/// terminal under it.
@MainActor
final class LoginTerminalView: FlippedView {
    let bar: LoginTerminalBar
    let terminal: NSView

    init(terminal: NSView, line: String) {
        bar = LoginTerminalBar(text: line)
        self.terminal = terminal
        super.init(frame: .zero)
        addSubview(bar)
        addSubview(terminal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("LoginTerminalView is made in code")
    }

    override func layout() {
        super.layout()
        let barHeight = min(Theme.Chat.loginBarHeight, bounds.height)
        bar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: barHeight)
        terminal.frame = NSRect(x: 0, y: barHeight, width: bounds.width, height: max(0, bounds.height - barHeight))
    }
}

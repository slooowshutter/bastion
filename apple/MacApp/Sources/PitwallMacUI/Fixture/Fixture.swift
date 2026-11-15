import AppKit
import PitwallKit

/// The sample data of the fixture mode: the app with no engine, for
/// screenshots and for a look by a person (ARCHITECTURE.md section 10,
/// "Agents verify their own UI work").
public enum Fixture {
    /// The model of `Resources/Fixtures/fixture.json`.
    public static func shellModel() throws -> ShellModel {
        let url = try resource("fixture", "json")
        return try JSONDecoder().decode(ShellModel.self, from: Data(contentsOf: url))
    }

    /// The bytes of a terminal recording and its size in cells.
    public static func recording(_ name: String) throws -> (bytes: Data, cols: Int, rows: Int) {
        struct Meta: Decodable {
            var cols: Int
            var rows: Int
        }
        let meta = try JSONDecoder().decode(Meta.self, from: Data(contentsOf: resource(name, "json")))
        return (try Data(contentsOf: resource(name, "bin")), meta.cols, meta.rows)
    }

    public struct Missing: Error, CustomStringConvertible {
        public var name: String
        public var description: String { "no fixture file \(name)" }
    }

    static func resource(_ name: String, _ ext: String) throws -> URL {
        guard let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures") else {
            throw Missing(name: "\(name).\(ext)")
        }
        return url
    }
}

// Card A16. The sample data of part 2: two organizations, three projects and
// five workspaces in different states, on the host "home" of `fixture.json`.

extension Fixture {
    /// What `--panel` can open over the window.
    public enum Panel: String, CaseIterable, Sendable {
        /// The full list of workspaces.
        case list
        /// The sheet "Add a project".
        case add
        /// The settings of a project.
        case project
        /// The settings of an organization.
        case organization
    }

    /// The host of `fixture.json` that has the sample projects.
    public static let workHostID = "home"
    /// The sample workspace that the window shows first.
    public static let workspaceID = "w-caracas"

    /// The sample projects and workspaces.
    public static func workState() -> WorkState {
        var state = WorkState()
        state.gitLogins = [login("l1", "Personal", account: "marc-dev"), login("l2", "Fitfight", account: "fitfight-team")]
        state.organizations = [
            organization("o1", "Personal", login: "l1", created: 1),
            organization("o2", "Fitfight", login: "l2", created: 2),
        ]
        state.projects = [
            project("p-fitfight", "fitfight", organization: "o2", kind: .git),
            project("p-ide", "ide", organization: "o1", kind: .git),
            project("p-notes", "notes", organization: "o1", kind: .folder),
        ]
        state.workspaces = [
            workspace("w-caracas", project: "p-fitfight", name: "caracas", branch: "marc/caracas", state: .ready, port: 41010, created: 1),
            workspace("w-lisbon", project: "p-fitfight", name: "lisbon", branch: "marc/lisbon", state: .creating, step: .copy, created: 2),
            workspace(
                "w-osaka", project: "p-fitfight", name: "osaka", branch: "marc/osaka", state: .failed, step: .shared,
                error: "git tracks data/cache", created: 3),
            workspace("w-nairobi", project: "p-ide", name: "nairobi", branch: "nairobi", state: .ready, port: 41020, created: 4),
            workspace("w-notes", project: "p-notes", name: "notes", branch: "", state: .ready, created: 5),
        ]
        return state
    }

    /// The window of the fixture mode: the shell of `fixture.json` with the
    /// sample workspaces in its rail, and with `panel` open over it.
    @MainActor
    public static func window(drawer: DrawerKind? = nil, panel: Panel? = nil) throws -> FixtureWindow {
        var model = try shellModel()
        model.drawer = drawer
        let window = FixtureWindow(model: model, state: workState())
        window.work.railClick(workspaceID)
        if let panel {
            window.open(panel)
        }
        return window
    }

    /// The window of design 15 (`design/reference/v15-chat.png`): the
    /// workspace "Standings tie-break" with its three chats, the reference
    /// chat in the middle, and the two terminals of the design in the
    /// Terminal drawer. Card A23. `defaults`: where the window keeps the
    /// selected chat, the seen positions and the drafts. `nil`: in memory.
    /// `nested` (card F2A, the flag `--nested` of the program): the chat
    /// on the screen also has an engine question and the row of a nested
    /// run, and its nested chat has a tab (`addNestedSample`). `agents`
    /// (card A42): the workspace also holds the Codex chat and the OpenCode
    /// chat of part 5 (`addAgentSamples`), and the window shows the Codex
    /// chat, the one that was active last.
    @MainActor
    public static func chatWindow(
        drawer: DrawerKind? = nil, panel: Panel? = nil, defaults: UserDefaults? = nil, nested: Bool = false, agents: Bool = false
    ) throws -> FixtureWindow {
        var model = try shellModel()
        model.tabs = [
            TerminalTab(id: "t-tests", title: "tests", hostID: "home", status: .live),
            TerminalTab(id: "t-zsh", title: "zsh", hostID: "this", status: .live),
        ]
        model.selectedTabID = "t-tests"
        model.drawer = drawer
        var work = chatWorkState()
        var chats = chatStates()
        if nested { addNestedSample(&work, &chats) }
        if agents { addAgentSamples(&work, &chats) }
        let window = FixtureWindow(model: model, state: work, chats: chats, defaults: defaults)
        // Part 5 (card A42): what the host would answer to `check_agent`, and
        // the models of the Codex chat. There is no host to ask.
        window.chat.setAgentStatuses(AgentSamples.statuses, ofHost: workHostID)
        if agents { window.chat.setModelList(AgentSamples.models, ofChat: AgentSamples.codexChat.chatID, model: AgentSamples.codexChat.model) }
        window.work.railClick(chatWorkspaceID)
        if let panel {
            window.open(panel)
        }
        return window
    }

    private static func login(_ id: String, _ name: String, account: String) -> PWGitLogin {
        var login = PWGitLogin()
        login.gitLoginID = id
        login.name = name
        login.account = account
        login.state = .loggedIn
        return login
    }

    private static func organization(_ id: String, _ name: String, login: String, created: UInt64) -> PWOrganization {
        var organization = PWOrganization()
        organization.organizationID = id
        organization.name = name
        organization.gitLoginID = login
        organization.createdMs = created
        if id == "o2" {
            organization.gitName = "Marc"
            organization.gitEmail = "marc@fitfight.example"
            organization.accounts = [("claude", "Claude Max 1"), ("claude", "Claude Max 2"), ("codex", "Codex Pro")].enumerated().map { index, pair in
                var account = PWAgentAccount()
                account.accountID = "a\(index + 1)"
                account.agent = pair.0
                account.name = pair.1
                return account
            }
        }
        return organization
    }

    private static func project(_ id: String, _ name: String, organization: String, kind: PWProjectKind) -> PWProject {
        var project = PWProject()
        project.projectID = id
        project.name = name
        project.folderName = name
        project.organizationID = organization
        project.kind = kind
        project.settings.baseBranch = "main"
        project.settings.copyList = [".env*"]
        if id == "p-fitfight" {
            project.settings.copyList = [".env*", "config/local.json"]
            project.settings.sharedFolders = ["data/cache"]
            project.settings.setupCommand = "npm install"
            project.settings.rebuildable = ["dist"]
            project.settingsSource = .file
            project.setupApproved = true
            project.branchPrefix = "marc/"
            // A GitHub origin: the branch can have a pull request (part 6).
            project.originURL = "https://github.com/fitfight/fitfight.git"
        } else {
            project.settingsSource = .engine
        }
        return project
    }

    private static func workspace(
        _ id: String, project: String, name: String, branch: String, state: PWWorkspaceState, step: PWWorkspaceStep = .setup,
        error: String = "", port: UInt32 = 0, created: UInt64
    ) -> PWWorkspace {
        var workspace = PWWorkspace()
        workspace.workspaceID = id
        workspace.projectID = project
        workspace.name = name
        workspace.branch = branch
        workspace.state = state
        workspace.step = step
        if !error.isEmpty {
            workspace.error.message = error
        }
        workspace.portBase = port
        workspace.createdMs = created
        return workspace
    }

    /// The sheet "Add a project" as the host "home" would fill it.
    fileprivate static func addProjectModel(_ state: WorkState) -> AddProjectModel {
        var model = AddProjectModel()
        model.organizations = state.organizations
        model.organizationID = "o2"
        model.logins = state.gitLogins
        model.loginID = "l2"
        var list = PWFolderList()
        list.crumbs = ["Users", "marc", "Code"]
        list.folderToken = "code"
        list.parentToken = "home"
        list.entries = [
            ("fitfight", true, true), ("ide", true, true), ("notes", false, true), ("pitwall-site", true, false), ("scratch", false, false),
        ].map { name, isGit, isProject in
            var entry = PWFolderEntry()
            entry.folderToken = "folder-\(name)"
            entry.name = name
            entry.isGit = isGit
            entry.isProject = isProject
            return entry
        }
        model.picker.show(list)
        model.picker.selectedToken = "folder-pitwall-site"
        return model
    }
}

/// The shell of the fixture mode with the controller of part 2 behind it.
/// No host: a command of a sheet answers "no connection to this host".
@MainActor
public final class FixtureWindow {
    public let shell: FocusShellView
    public let work: WorkController
    private var model: ShellModel
    /// The chats of the selected workspace (card A23). Nothing is kept
    /// after the program ends, and nothing is read from the settings.
    public let chat: ChatController
    /// The review of the selected workspace (card A35), from sample data.
    public let review: ReviewController
    /// The archive of a workspace and the archived group (card A35, round 3).
    public let archive: ArchiveController
    private let state: WorkState
    private var terminals: [String: SwiftTermSurface] = [:]
    private var shownTerminalID: String?

    /// `chats`: the sample state of a chat, by its ID.
    init(model: ShellModel, state: WorkState, chats: [String: ChatState] = [:], defaults: UserDefaults? = nil) {
        self.model = model
        self.state = state
        shell = FocusShellView(model: model)
        work = WorkController(shell: shell)
        chat = ChatController(shell: shell, defaults: defaults)
        review = ReviewController(shell: shell)
        archive = ArchiveController(shell: shell)
        let hosts = model.hosts.map { chip in
            WorkHost(chip: chip, work: chip.id == Fixture.workHostID ? state : WorkState())
        }
        work.hosts = { hosts }
        work.changed = { [weak self] in self?.refresh() }
        work.notice = { text in NSLog("Pitwall: %@", text) }
        work.chatSheetIsOpen = { [weak self] in
            (self?.chat.hasSheet ?? false) || (self?.review.hasSheet ?? false) || (self?.archive.hasSheet ?? false)
        }
        work.archivedRows = { [weak self] hostID in self?.archive.rows(ofHost: hostID) ?? [] }
        work.archivedAction = { [weak self] action, hostID in self?.archive.send(action, onHost: hostID) }
        work.retryArchive = { [weak self] workspaceID, hostID in self?.archive.resend(workspaceID, onHost: hostID) }
        archive.selection = { [weak self] in self?.work.selected }
        archive.hosts = { [weak self] in self?.work.hosts() ?? [] }
        archive.changed = { [weak self] in self?.refresh() }
        archive.notice = { [weak self] text in
            NSLog("Pitwall: %@", text)
            self?.chat.showNotice(text)
        }
        archive.otherSheetIsOpen = { [weak self] in self?.work.sheet != nil || self?.chat.hasSheet == true || self?.review.hasSheet == true }
        archive.showWorkspace = { [weak self] workspaceID, hostID in self?.work.show(workspaceID: workspaceID, onHost: hostID) }
        // The dates of the archived rows, on every Mac: 12 Nov 2026, UTC.
        archive.now = { Date(timeIntervalSince1970: 1_794_493_380) }
        archive.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        archive.locale = Locale(identifier: "en_US_POSIX")
        chat.selection = { [weak self] in self?.work.selected }
        chat.hosts = { hosts }
        chat.changed = { [weak self] in self?.refresh() }
        chat.notice = { text in NSLog("Pitwall: %@", text) }
        chat.otherSheetIsOpen = { [weak self] in self?.work.sheet != nil || self?.review.hasSheet == true || self?.review.hasPeek == true }
        chat.turnEdited = { [weak self] hostID, workspaceID in self?.review.turnEdited(hostID: hostID, workspaceID: workspaceID) }
        chat.sampleState = { chats[$0] }
        // The reference chat was written at 2:21 PM of 12 Nov 2026, UTC.
        chat.now = { Date(timeIntervalSince1970: 1_794_493_380) }
        review.selection = { [weak self] in self?.work.selected }
        review.hosts = { hosts }
        review.changed = { [weak self] in self?.refresh() }
        review.notice = { [weak self] text in
            NSLog("Pitwall: %@", text)
            self?.chat.showNotice(text)
        }
        review.chatTitles = { [weak self] in
            guard let self, let selected = self.work.selected else { return [] }
            return self.chat.chats(ofWorkspace: selected.workspace.workspaceID, onHost: selected.hostID)
                .sorted { ($0.createdMs, $0.chatID) > ($1.createdMs, $1.chatID) }.map(\.title)
        }
        review.sendPrompt = { [weak self] text, selection in
            _ = await self?.chat.sendPrompt(text, inWorkspace: selection.workspace.workspaceID, onHost: selection.hostID)
        }
        review.retryWorkspace = { [weak self] workspaceID in self?.work.send(WorkspaceBarAction.retry(workspaceID: workspaceID)) }
        review.openOrganizationSettings = { [weak self] organizationID in
            self?.work.send(WorkspaceListAction.organizationSettings(organizationID: organizationID))
        }
        review.showWorkspaces = { [weak self] in
            guard let self, !self.work.isListOpen else { return }
            self.work.toggleList()
        }
        review.openDrawer = { [weak self] kind in
            self?.model.drawer = kind
            self?.refresh()
        }
        review.otherSheetIsOpen = { [weak self] in self?.work.sheet != nil || self?.chat.hasSheet == true }
        // Card A42: the buttons of part 5 that open the editor, the Files
        // drawer or a terminal. The fixture has no terminal to open.
        chat.openFile = { [weak self] path in self?.review.openEditor(path) }
        chat.showFolder = { [weak self] path in self?.review.showFolder(path) }
        chat.openTerminalThere = { _, workspaceID in NSLog("Pitwall: no terminal in the fixture mode (%@)", workspaceID) }
        // Card A408: the Tools drawer of the sample chat, from the files of part 4.
        review.tools = { [weak self] in self?.chat.showsChat == true ? self?.toolsModel : nil }
        review.toolsAction = { [weak self] action in self?.changeTool(action) }
        // Only the window of design 15 has the sample of its review.
        if chats[Fixture.chatIDs[0]] != nil { review.sample = Fixture.reviewSample() }
        // The times of the reference picture, on every Mac.
        chat.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        chat.locale = Locale(identifier: "en_US_POSIX")
        shell.onAction = { [weak self] action in self?.handle(action) }
        refresh()
    }

    /// The commands of the chat go to this connection, and the chat on the
    /// screen is watched there. For a test with a host that it scripts.
    /// `review`: the review asks this host too, in place of its sample
    /// (the files, the diff, and the `git:` stream of the workspace on the
    /// screen), and the events of the chats are read (card A35).
    public func connect(_ connection: Connection, review joinsReview: Bool = false) {
        chat.connection = { _ in connection }
        if joinsReview {
            archive.connection = { _ in connection }
            work.connection = { _ in connection }
            review.forget()
            review.sample = nil
            review.connection = { _ in connection }
            gitReader?.cancel()
            gitReader = Task { [weak self] in
                for await event in connection.gitEvents {
                    self?.review.receive(event, from: Fixture.workHostID)
                }
            }
            chatReader?.cancel()
            chatReader = Task { [weak self] in
                for await event in connection.chatEvents {
                    self?.chat.receive(event, from: Fixture.workHostID)
                }
            }
        }
        refresh()
    }

    private var gitReader: Task<Void, Never>?
    private var chatReader: Task<Void, Never>?

    /// The Tools drawer of the sample chat. `nil` when a file of part 4 is
    /// not read (the log says why).
    private lazy var toolsModel: ToolsDrawerModel? = {
        do {
            return ToolsDrawerModel(tools: try Fixture.chatTools(), agentName: "Claude Code", servers: try Fixture.mcpServers())
        } catch {
            NSLog("Pitwall: the sample tools were not read: %@", "\(error)")
            return nil
        }
    }()

    /// A change in the sample Tools drawer: no host, so the row changes here.
    private func changeTool(_ action: ToolsDrawerAction) {
        guard case .set(let key, let state) = action, var model = toolsModel,
            let index = model.tools.tools.firstIndex(where: { $0.key == key })
        else { return }
        model.tools.tools[index].state = state == .inherit ? .on : state
        model.changedKeys.insert(key)
        toolsModel = model
        refresh()
    }

    /// Opens the list, or the list with one sheet over it: a sheet is
    /// always opened from the list.
    public func open(_ panel: Fixture.Panel) {
        if !work.isListOpen {
            work.toggleList()
        }
        switch panel {
        case .list:
            break
        case .add:
            work.open(.addProject(Fixture.addProjectModel(state)), onHost: Fixture.workHostID)
        case .project:
            work.send(WorkspaceListAction.projectSettings(projectID: "p-fitfight"))
        case .organization:
            work.send(WorkspaceListAction.organizationSettings(organizationID: "o2"))
        }
    }

    private func handle(_ action: ShellAction) {
        switch action {
        case .selectTab(let id): model.selectedTabID = id
        case .toggleDrawer(let kind): model.drawer = model.drawer == kind ? nil : kind
        case .closeDrawer: model.drawer = nil
        case .selectRailItem(let id): work.railClick(id)
        case .railButton: work.toggleList()
        case .addTab, .search: break
        }
        refresh()
    }

    private func refresh() {
        chat.follow()
        review.follow()
        let decorated = review.decorate(chat.decorate(work.decorate(model), railHostID: work.currentHostID))
        if shell.model != decorated {
            shell.model = decorated
        }
        work.render()
        chat.render()
        review.render()
        archive.render()
        shell.unreadCount = NextUnread.count(rail: chat.railDots())
        showTerminal()
    }

    /// With a chat in the middle, the Terminal drawer shows the sample
    /// terminal of the selected tab.
    private func showTerminal() {
        let id = chat.showsChat && shell.model.drawer == .terminal ? shell.model.selectedTabID : nil
        guard id != shownTerminalID else { return }
        shownTerminalID = id
        guard let id, let lines = Fixture.terminalLines[id] else {
            shell.setTerminalView(nil)
            return
        }
        if let known = terminals[id] {
            shell.setTerminalView(known)
            return
        }
        let surface = SwiftTermSurface(frame: NSRect(origin: .zero, size: Theme.Metric.referenceSize))
        terminals[id] = surface
        shell.setTerminalView(surface)
        // The text wraps at the width of the drawer: the view takes its
        // size first.
        if shell.frame.isEmpty {
            shell.frame = NSRect(origin: .zero, size: Theme.Metric.referenceSize)
        }
        shell.layoutSubtreeIfNeeded()
        surface.fit()
        surface.feed(Data(lines.utf8))
    }
}

// Card A23. The sample data of design 15: eleven workspaces whose agents are
// in every state, the three chats of "Standings tie-break", and the two
// terminals of the Terminal drawer (`design/explorer/app/test/ide/shared/data.ts`).

extension Fixture {
    /// The workspace of the reference chat (`ChatSamples.reference()`).
    public static let chatWorkspaceID = "ws-standings"
    /// The three chats of that workspace, in the order of their tabs.
    public static let chatIDs = ["chat-tie-rule", "chat-review", "chat-badge"]

    /// The projects and workspaces of design 15, with the chats of each
    /// workspace. The rail shows three groups, of 6, 2 and 3 workspaces.
    public static func chatWorkState() -> WorkState {
        var state = WorkState()
        state.gitLogins = [login("l1", "Personal", account: "marc-dev"), login("l2", "Fitfight", account: "fitfight-team")]
        state.organizations = [
            organization("o2", "Fitfight", login: "l2", created: 1),
            organization("o1", "Personal", login: "l1", created: 2),
            organization("o3", "Amman", login: "l1", created: 3),
        ]
        state.projects = [
            project("p-fitfight", "fitfight", organization: "o2", kind: .git),
            project("p-pitlane", "pitlane", organization: "o2", kind: .git),
            project("p-ide", "ide", organization: "o1", kind: .git),
            project("p-voice", "voice-agent", organization: "o3", kind: .git),
        ]
        // Name, branch, project, and the state of the agent of its one chat.
        let rows: [(String, String, String, String, AgentDot)] = [
            (chatWorkspaceID, "Standings tie-break", "bern/standings-tie-break", "p-fitfight", .needsYou),
            ("ws-ide-rebuild", "Conductor IDE rebuild", "bern/conductor-ide-rebuild", "p-fitfight", .working),
            ("ws-voice-calls", "Voice agent call architecture", "bern/voice-agent-call-architecture", "p-fitfight", .unread),
            ("ws-strava", "Strava TOS workaround", "bern/strava-tos", "p-fitfight", .working),
            ("ws-f1", "F1 realtime dashboard", "bern/f1-realtime", "p-pitlane", .idle),
            ("ws-scaleway", "Scaleway auto scaling database", "bern/scaleway-autoscale", "p-pitlane", .error),
            ("ws-admin", "Admin charts", "bern/admin-charts", "p-ide", .idle),
            ("ws-images", "Group image sizes", "bern/group-image-sizes", "p-ide", .unread),
            ("ws-glossary", "Police Nationale glossary", "amman-v2/glossary", "p-voice", .idle),
            ("ws-cap", "50+ people challenge", "bern/remove-member-cap", "p-voice", .idle),
            ("ws-blend", "Blend replacement", "bern/blend-replacement", "p-voice", .idle),
        ]
        for (index, row) in rows.enumerated() {
            // The list shows the newest first, so the first row is the newest.
            state.workspaces.append(
                workspace(
                    row.0, project: row.3, name: row.1, branch: row.2, state: .ready, port: UInt32(41010 + 10 * index),
                    created: UInt64(rows.count - index)))
            guard row.0 != chatWorkspaceID else { continue }
            state.chats.append(chat("chat-\(row.0)", workspace: row.0, title: row.1, created: 1, agent: row.4))
        }
        // Two archived workspaces, for the group "Archived" of the list
        // (design 15, lines 218 to 250).
        for (id, name, days) in [("ws-onboarding", "Onboarding copy", UInt64(3)), ("ws-push-tokens", "Push token cleanup", 40)] {
            var archived = workspace(id, project: "p-fitfight", name: name, branch: "bern/\(id.dropFirst(3))", state: .archived, created: 0)
            archived.archivedMs = 1_794_493_380_000 - days * 86_400_000
            state.workspaces.append(archived)
        }
        // Part 5: the registry of agents of the host (card A42): the agent
        // chip of each chat, and the menu of the arrow after "+".
        state.agents = AgentSamples.agents
        let reference = ChatSamples.reference()
        var first = reference.chat
        first.lastSeq = reference.lastSeq
        first.pendingApprovals = UInt32(reference.approvals.count)
        state.chats.append(first)
        state.chats.append(chat(chatIDs[1], workspace: chatWorkspaceID, title: "Review before merge", created: first.createdMs + 1, agent: .working))
        state.chats.append(chat(chatIDs[2], workspace: chatWorkspaceID, title: "Tie badge copy", created: first.createdMs + 2, agent: .idle))
        return state
    }

    /// The sample state of the chats that the fixture can show or whose
    /// last turn failed.
    public static func chatStates() -> [String: ChatState] {
        var states = [chatIDs[0]: ChatSamples.reference()]
        states[chatIDs[1]] = review()
        var badge = ChatState()
        badge.chat = chat(chatIDs[2], workspace: chatWorkspaceID, title: "Tie badge copy", created: 3, agent: .idle)
        states[chatIDs[2]] = badge
        // The last turn of this chat failed: its workspace has the error dot.
        var failed = ChatState()
        failed.chat = chat("chat-ws-scaleway", workspace: "ws-scaleway", title: "Scaleway auto scaling database", created: 1, agent: .idle)
        var turn = ChatTurn()
        var completed = PWTurnCompleted()
        completed.status = .failed
        turn.completed = completed
        failed.entries = [ChatEntry(id: "turn-t1", turnID: "t1", tsMs: 1, body: .turn(turn))]
        states["chat-ws-scaleway"] = failed
        return states
    }

    /// The nested chat of `addNestedSample`.
    public static let nestedChatID = "chat-nested"
    /// The engine question of `addNestedSample`.
    public static let engineRequestID = "hub-notion-1"

    /// Card F2A (CONTRACTS-4.md 11.5, 11.6): in turn `t2` of "Tie-break
    /// rule", the agent called `run_agent`, which made the nested chat
    /// "Check the tie-break tests" (its `nested_run` event), and then waits
    /// on an engine question for the tool `search` of the server `notion`.
    /// Both come after the last row of the chat, so the window shows them
    /// with the end of the chat. The nested chat is a chat of the
    /// workspace: its tab sits right after its parent.
    static func addNestedSample(_ work: inout WorkState, _ chats: inout [String: ChatState]) {
        guard var parent = chats[chatIDs[0]], let index = work.chats.firstIndex(where: { $0.chatID == chatIDs[0] }) else { return }
        let last = parent.entries.map(\.tsMs).max() ?? parent.chat.activeMs
        var seq = parent.lastSeq
        func stored(_ body: PWAgentEvent.OneOf_Body, after ms: UInt64) {
            seq += 1
            var event = PWAgentEvent()
            event.seq = seq
            event.tsMs = last + ms
            event.turnID = "t2"
            event.body = body
            ChatStore.apply(&parent, event)
        }

        var child = chat(nestedChatID, workspace: chatWorkspaceID, title: "Check the tie-break tests", created: last + 2_000, agent: .idle)
        child.parentChatID = chatIDs[0]
        child.model = "sonnet"
        work.chats.append(child)
        var childState = ChatState()
        childState.chat = child
        chats[nestedChatID] = childState

        var run = PWNestedRun()
        run.chatID = child.chatID
        run.agent = child.agent
        run.model = child.model
        run.title = child.title
        stored(.nestedRun(run), after: 2_000)

        var question = PWApprovalRequested()
        question.requestID = engineRequestID
        question.toolName = "mcp__pitwall__notion__search"
        question.title = "notion: search"
        question.description_p = "Search the pages and databases of the workspace."
        question.inputJson = #"{"query":"tie-break rule"}"#
        question.options = [.allowOnce, .allowAlways, .deny]
        question.server = "notion"
        stored(.approvalRequested(question), after: 4_000)
        chats[chatIDs[0]] = parent

        // The question is the newest event of the parent: it stays the
        // chat that the window shows first.
        work.chats[index].activeMs = last + 4_000
        work.chats[index].lastSeq = parent.lastSeq
        work.chats[index].pendingApprovals = UInt32(parent.approvals.count)
    }

    /// Card A42 (CONTRACTS-5.md 18): the Codex chat and the OpenCode chat of
    /// `AgentSamples`, each waiting for an approval, join the workspace of
    /// the reference chat. Their records and states are the samples
    /// themselves, with no second copy.
    static func addAgentSamples(_ work: inout WorkState, _ chats: inout [String: ChatState]) {
        work.chats.append(AgentSamples.codexChat)
        work.chats.append(AgentSamples.openCodeChat)
        chats[AgentSamples.codexChat.chatID] = AgentSamples.codexState()
        chats[AgentSamples.openCodeChat.chatID] = AgentSamples.openCodeState()
    }

    /// "Review before merge": the agent reads the change of the branch.
    private static func review() -> ChatState {
        var state = ChatState()
        var reset = PWSessionReset()
        reset.chat = chat(chatIDs[1], workspace: chatWorkspaceID, title: "Review before merge", created: 2, agent: .idle)
        ChatStore.reset(&state, reset)
        // 12 Nov 2026, 2:23 PM in UTC.
        let start: UInt64 = 1_794_493_380_000
        var seq: UInt64 = 0
        func stored(_ body: PWAgentEvent.OneOf_Body, item: String = "", after ms: UInt64 = 0) {
            seq += 1
            var event = PWAgentEvent()
            event.seq = seq
            event.tsMs = start + ms
            event.turnID = "t1"
            event.itemID = item
            event.body = body
            ChatStore.apply(&state, event)
        }
        func completed(_ item: PWItem) -> PWAgentEvent.OneOf_Body {
            var body = PWItemCompleted()
            body.item = item
            return .itemCompleted(body)
        }
        var started = PWTurnStarted()
        started.promptID = "p1"
        stored(.turnStarted(started))
        var block = PWPromptBlock()
        block.text = "Review the tie-break change before I merge it. Look for a case where two ranks could still jump."
        var prompt = PWItem()
        prompt.itemID = "prompt-p1"
        prompt.kind = .userMessage
        prompt.blocks = [block]
        stored(completed(prompt), item: prompt.itemID)
        var running = PWSessionStateChanged()
        running.state = .running
        stored(.sessionState(running))
        var diff = PWItem()
        diff.itemID = "tool-1"
        diff.kind = .toolCall
        diff.name = "Bash"
        diff.toolKind = .execute
        diff.title = "Read the change of the branch"
        diff.status = .completed
        diff.output = " web/lib/scoring/score-fight.ts      | 12 +++++++-----\n web/lib/scoring/score-fight.test.ts | 24 ++++++++++++++++++++++++\n 2 files changed, 31 insertions(+), 5 deletions(-)"
        stored(completed(diff), item: diff.itemID, after: 4_000)
        var text = PWItem()
        text.itemID = "text-1"
        text.kind = .assistantText
        text.text = "The rank itself is right now. I am checking the order of two members with the same total and the same `userId` prefix."
        stored(completed(text), item: text.itemID, after: 9_000)
        return state
    }

    /// A chat record whose agent is in this state, as its host would list it.
    private static func chat(_ id: String, workspace: String, title: String, created: UInt64, agent: AgentDot) -> PWChat {
        var chat = PWChat()
        chat.chatID = id
        chat.workspaceID = workspace
        chat.agent = "claude"
        chat.account = "a"
        chat.title = title
        chat.model = "opus"
        chat.effort = "xhigh"
        chat.createdMs = created
        chat.activeMs = created
        chat.state = .idle
        switch agent {
        case .needsYou:
            chat.state = .requiresAction
            chat.pendingApprovals = 1
        case .working:
            chat.state = .running
        case .unread:
            // Nothing of the fixture was seen: any event is a new one.
            chat.lastSeq = 12
        case .error, .idle:
            break
        }
        return chat
    }

    /// What the two terminals of the drawer hold, by the ID of their tab:
    /// the lines of design 15, in the colors of the sheet.
    static let terminalLines: [String: String] = {
        func color(_ hex: UInt32) -> String { "\u{1B}[38;2;\((hex >> 16) & 0xFF);\((hex >> 8) & 0xFF);\(hex & 0xFF)m" }
        let text = color(0xF4F4F5), body = color(0xD0D0D4), soft = color(0xA0A0A6), mute = color(0x6C6C73)
        let add = color(0x74D39A), del = color(0xF0766B)
        func prompt(_ machine: UInt32, _ command: String) -> String {
            "\(color(machine))standings-tie-break\(mute) git:(\(body)bern/standings-tie-break\(mute)) \(text)\(command)"
        }
        let home: UInt32 = 0x4ADE80, this: UInt32 = 0x60A5FA
        let tests = [
            prompt(home, "npm test -- lib/scoring"),
            "\(mute)> fitfight-web@0.1.0 test",
            "\(mute)> tsx --test lib/scoring/*.test.ts",
            "",
            "\(text)▶ competitionRank",
            "\(add)  ✔ tied members share a rank (0.41ms)",
            "\(add)  ✔ next rank skips tied places (0.12ms)",
            "\(text)▶ scoreFight",
            "\(add)  ✔ ties sort by user id (0.88ms)",
            "\(add)  ✔ goal is hit at exactly the goal (0.10ms)",
            "\(add)  ✔ synced today uses the member time zone (1.92ms)",
            "",
            "\(soft)ℹ tests 14",
            "\(add)ℹ pass 14",
            "\(soft)ℹ fail 0",
            "\(mute)ℹ duration_ms 412",
            prompt(home, ""),
        ]
        let zsh = [
            prompt(this, "git status --short"),
            "\(soft) M web/app/api/v1/fights/[id]/standings/route.ts",
            "\(soft) M web/lib/scoring/score-fight.test.ts",
            "\(soft) M web/lib/scoring/score-fight.ts",
            prompt(this, "curl -s home-mac:3000/api/v1/fights/duel/standings | jq '.standings[0]'"),
            "\(del)curl: (7) Failed to connect to home-mac port 3000: Connection refused",
            prompt(this, ""),
        ]
        return ["t-tests": tests.joined(separator: "\r\n"), "t-zsh": zsh.joined(separator: "\r\n")]
    }()
}

// Card A35. The sample of the review of "Standings tie-break": the files,
// the changes and the checks of design 15 (`v15-drawer-files.png`,
// `v15-drawer-changes.png`, `v15-drawer-checks.png`).

extension Fixture {
    /// The file that the Files drawer shows as open, and whose diff shows.
    public static let reviewFile = "web/lib/scoring/score-fight.ts"

    public static func reviewSample() -> ReviewSample {
        var sample = ReviewSample()
        let files: [(String, FileState)] = [
            (".github/workflows/ci.yml", .clean), ("AGENTS.md", .clean), ("FitFight/App.swift", .clean), ("docs/README.md", .clean),
            ("supabase/config.toml", .clean), ("web/app/api/v1/fights/[id]/standings/route.ts", .modified), ("web/lib/http.ts", .clean),
            ("web/lib/scoring/civil-day.ts", .clean), ("web/lib/scoring/score-fight.test.ts", .modified), (reviewFile, .modified),
            ("web/lib/supabase/client.ts", .clean), ("web/lib/types/database.ts", .clean), ("web/package.json", .clean),
        ]
        sample.listing.items = files.map { FileItem(path: $0.0, state: $0.1) }
        sample.expanded = [
            "web", "web/app", "web/app/api", "web/app/api/v1", "web/app/api/v1/fights", "web/app/api/v1/fights/[id]",
            "web/app/api/v1/fights/[id]/standings", "web/lib", "web/lib/scoring", "web/lib/types",
        ]
        sample.files[reviewFile] = reviewFileText
        sample.openFile = reviewFile
        sample.selectedChange = reviewFile

        sample.diff.base = "origin/main"
        sample.diff.added = 32
        sample.diff.removed = 4
        // In the order of the host: by path.
        sample.diff.files = [
            ("web/app/api/v1/fights/[id]/standings/route.ts", 2, 1), ("web/lib/scoring/score-fight.test.ts", 18, 0), (reviewFile, 12, 3),
        ].map { path, added, removed in
            var entry = PWDiffEntry()
            entry.path = path
            entry.status = .modified
            entry.added = UInt32(added)
            entry.removed = UInt32(removed)
            return entry
        }
        sample.fileDiffs[reviewFile] = reviewDiff
        sample.fileDiffs["web/lib/scoring/score-fight.test.ts"] = [
            "@@ -3,3 +3,6 @@ import { competitionRank } from \"./score-fight\";",
            " test(\"tied members share a rank\", () => {",
            "+    assert.equal(competitionRank(9000, [9000, 9000, 7000]), 1);",
            "+});",
            "+test(\"next rank skips tied places\", () => {",
            "     assert.equal(competitionRank(7000, [9000, 9000, 7000]), 3);",
            " });",
        ].joined(separator: "\n")
        sample.fileDiffs["web/app/api/v1/fights/[id]/standings/route.ts"] = [
            "@@ -17,4 +17,5 @@ export async function GET(request: Request) {",
            "     rank: row.rank,",
            "-    total: row.total,",
            "+    total: row.total,",
            "+    tied: row.tiedWith,",
            " }));",
        ].joined(separator: "\n")

        sample.git.branch = "bern/standings-tie-break"
        sample.git.ahead = 2
        var pullRequest = PWPullRequest()
        pullRequest.number = 412
        pullRequest.url = "https://github.com/fitfight/fitfight/pull/412"
        pullRequest.state = .open
        pullRequest.checks = [
            ("Bugbot review", PWCheckState.skipped), ("Database tests", .passed), ("Typecheck", .passed), ("Web tests", .passed),
            ("iOS simulator build", .pending),
        ].map { name, state in
            var check = PWCheck()
            check.name = name
            check.state = state
            check.url = "https://github.com/fitfight/fitfight/actions"
            return check
        }
        pullRequest.checksPassed = 3
        pullRequest.checksPending = 1
        sample.git.pullRequest = pullRequest

        return sample
    }

    /// The diff of `v15-drawer-changes.png` (lines 677 to 702 of the design).
    static let reviewDiff = [
        "diff --git a/web/lib/scoring/score-fight.ts b/web/lib/scoring/score-fight.ts",
        "--- a/web/lib/scoring/score-fight.ts",
        "+++ b/web/lib/scoring/score-fight.ts",
        "@@ -6,5 +6,6 @@ export type ScoreMemberResult = {",
        "     currentValue: number;",
        "     rank: number;",
        "+    tiedWith: number;",
        "     hitGoal: boolean;",
        " };",
        " ",
        "@@ -11,5 +13,7 @@ export type ScoreMemberResult = {",
        "+// Members with the same total share a rank. The next rank skips",
        "+// the tied places, so 1, 1, 3 (standard competition ranking).",
        " export function competitionRank(value: number, values: number[]): number {",
        "-    return values.filter((other) => other >= value).length;",
        "+    return values.filter((other) => other > value).length + 1;",
        " }",
        "@@ -28,6 +31,8 @@ export function scoreFight(",
        "         const rank = competitionRank(member.steps, values);",
        "+        const tiedWith = values.filter((other) => other === member.steps).length;",
        "         return {",
        "+            tiedWith,",
        "-    .sort((a, b) => a.rank - b.rank);",
        "+    .sort((a, b) => a.rank - b.rank || a.userId.localeCompare(b.userId));",
        "",
    ].joined(separator: "\n")

    /// The file of the peek of design 15 (lines 538 to 606).
    static let reviewFileText = [
        "import { civilDay } from \"./civil-day\";",
        "",
        "export type ScoreMemberResult = {",
        "    userId: string;",
        "    currentValue: number;",
        "    rank: number;",
        "    tiedWith: number;",
        "    hitGoal: boolean;",
        "};",
        "",
        "// Members with the same total share a rank. The next rank skips",
        "// the tied places, so 1, 1, 3 (standard competition ranking).",
        "export function competitionRank(value: number, values: number[]): number {",
        "    return values.filter((other) => other > value).length + 1;",
        "}",
        "",
        "export function scoreFight(members: Member[], goal: number): ScoreMemberResult[] {",
        "    const values = members.map((member) => member.steps);",
        "    return members",
        "        .map((member) => {",
        "            const rank = competitionRank(member.steps, values);",
        "            const tiedWith = values.filter((other) => other === member.steps).length;",
        "            return { userId: member.userId, currentValue: member.steps, rank, tiedWith, hitGoal: member.steps >= goal };",
        "        })",
        "        .sort((a, b) => a.rank - b.rank || a.userId.localeCompare(b.userId));",
        "}",
        "",
    ].joined(separator: "\n")
}

// Card A408. The sample data of part 4, read from the files
// `Resources/Fixtures/chat-tools.json` (a `ChatTools`), `mcp-servers.json`
// and `subagents.json` (a `HostSnapshot` with only those lists), and
// `device-request.json` (a `DeviceRunRequest`), in the JSON form of
// SwiftProtobuf. The fixture window shows them: the Tools drawer of the
// sample chat, the servers and sub-agents of the host "home".

extension Fixture {
    /// The tools of the sample chat: a Claude chat with every kind of row
    /// of CONTRACTS-4.md 10.4.
    public static func chatTools() throws -> PWChatTools {
        try PWChatTools(jsonUTF8Data: Data(contentsOf: resource("chat-tools", "json")))
    }

    /// The outside servers of the host "home": one in each state.
    public static func mcpServers() throws -> [PWMcpServer] {
        try PWHostSnapshot(jsonUTF8Data: Data(contentsOf: resource("mcp-servers", "json"))).mcpServers
    }

    /// The sub-agents of the sample organizations.
    public static func subAgents() throws -> [PWSubAgent] {
        try PWHostSnapshot(jsonUTF8Data: Data(contentsOf: resource("subagents", "json"))).subagents
    }

    /// A device request whose command holds a U+202E and a line end.
    public static func deviceRequest() throws -> PWDeviceRunRequest {
        try PWDeviceRunRequest(jsonUTF8Data: Data(contentsOf: resource("device-request", "json")))
    }
}

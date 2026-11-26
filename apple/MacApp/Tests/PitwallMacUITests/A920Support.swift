import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Card A920. Design 15's window is gone; the tests that proved a behavior
// through it build the dock window instead. `FixtureDock` is design 15's
// fixture window (`FixtureWindow`, gone with it) on the app's dock host
// (`DockAppHost`, as `AppModel` uses it): the sample controllers of the
// work, the chat, the review and the archive, wired as that window wired
// them, with the dock as their window. `dockHost()` gives an `AppModel` the
// dock as its window, as the tests `a911_` and `a917_` do.
//
// The dock window sets `Theme.style`, a global that other tests of this
// package read on the main actor while these wait. Card A921: both put the
// default theme (the first of `Themes.all`) back once the window is made,
// with no wait in between, so no test reads another test's theme.

/// The defaults of the theme of `dockHost()`'s windows: nothing is saved there.
private let dockStyleSuite = "pitwall.test.a920.dock"

/// The dock window of an `AppModel`, with a theme of its own that nothing
/// saves, and no layout kept.
@MainActor
func dockHost() -> DockAppHost {
    keepTheMainLoop()
    let style = StyleModel(defaults: UserDefaults(suiteName: dockStyleSuite) ?? .standard)
    let dock = DockAppHost(style: style, store: nil)
    Theme.style = Theme.defaultStyle
    return dock
}

/// `body` with the theme of `dockHost()`'s windows in `Theme.style`: the
/// default theme, as the app has it with nothing saved. It must not wait.
@MainActor
func inDockLook<T>(_ body: () throws -> T) rethrows -> T {
    Theme.style = StyleModel(defaults: UserDefaults(suiteName: dockStyleSuite) ?? .standard).tokens
    defer { Theme.style = Theme.defaultStyle }
    return try body()
}

extension DockAppHost {
    /// The title bar and the dock: where the views of the window are.
    var rootView: DockRootView { controller.root }
    /// The dock itself: its groups and its tabs.
    var dockView: DockView { controller.dock }

    /// The view of the tab `id` (a panel's id: "changes", "term:<id>",
    /// "chat:<id>", "file:<path>").
    func panelView(_ id: String) -> NSView? { dockView.panel(id)?.view }

    /// Brings the tab `id` forward in its group, or opens it, and lays the
    /// window out.
    func bringTabForward(_ id: String) {
        let group = dockView.model.group(holding: id)?.id
        dockView.change { $0.add(id, to: group) }
        rootView.layoutSubtreeIfNeeded()
    }
}

/// The review's part of the title bar (the counts, the pull request,
/// "Behind", the ports): what design 15 had in its header. In the dock a
/// drawer's rows (Changes) can come first in `root` with the same
/// identifiers, so the header is looked at alone.
@MainActor
func reviewHeader(_ root: NSView) -> NSView {
    find(root, ReviewID.header) ?? NSView()
}

/// Design 15's fixture window (card A16 and A23) on the dock host.
@MainActor
final class FixtureDock {
    /// What a sample window can open over the list: design 15's `--panel`.
    enum Panel: String, CaseIterable, Sendable {
        /// The full list of workspaces.
        case list
        /// The sheet "Add a project".
        case add
        /// The settings of a project.
        case project
        /// The settings of an organization.
        case organization
    }

    let style: StyleModel
    let dock: DockAppHost
    let work: WorkController
    let chat: ChatController
    let review: ReviewController
    let archive: ArchiveController
    /// The model before the controllers decorate it: the title of the
    /// fixture file, its machines and terminals, and the drawer asked for.
    private var model: ShellModel
    private let state: WorkState
    private var terminals: [String: DockTerminalView] = [:]
    private var gitReader: Task<Void, Never>?
    private var chatReader: Task<Void, Never>?

    var root: DockRootView { dock.rootView }
    var view: DockView { dock.dockView }
    /// The model that the dock shows now, as the controllers decorated it.
    var shown: ShellModel { dock.model }

    /// Design 15's `Fixture.window`: the sample of part 2 (card A16), its
    /// workspace "caracas" selected.
    static func work(drawer: DrawerKind? = nil, panel: Panel? = nil) throws -> FixtureDock {
        let window = FixtureDock(model: try Fixture.shellModel(), state: Fixture.workState())
        window.work.railClick(Fixture.workspaceID)
        // Asked once the workspace shows: the dock gives each workspace a layout of its own.
        window.show(drawer)
        if let panel { window.open(panel) }
        // Laid out, as design 15's window was in its window (`host`).
        window.root.layoutSubtreeIfNeeded()
        return window
    }

    /// Design 15's `Fixture.chatWindow` (card A23): the workspace
    /// "Standings tie-break" with its three chats and its two terminals.
    /// `nested` (card F2A) and `agents` (card A42) add their samples.
    static func chat(
        drawer: DrawerKind? = nil, panel: Panel? = nil, defaults: UserDefaults? = nil, nested: Bool = false, agents: Bool = false
    ) throws -> FixtureDock {
        var model = try Fixture.shellModel()
        model.tabs = [
            TerminalTab(id: "t-tests", title: "tests", hostID: "home", status: .live),
            TerminalTab(id: "t-zsh", title: "zsh", hostID: "this", status: .live),
        ]
        model.selectedTabID = "t-tests"
        var work = Fixture.chatWorkState()
        var chats = Fixture.chatStates()
        if nested { Fixture.addNestedSample(&work, &chats) }
        if agents { Fixture.addAgentSamples(&work, &chats) }
        let window = FixtureDock(model: model, state: work, chats: chats, defaults: defaults)
        window.chat.setAgentStatuses(AgentSamples.statuses, ofHost: Fixture.workHostID)
        if agents { window.chat.setModelList(AgentSamples.models, ofChat: AgentSamples.codexChat.chatID, model: AgentSamples.codexChat.model) }
        // The host's Claude list, as `list_models { agent_id }` gives it: the app has none of its own (25 Nov 2026).
        window.chat.setModelList(AgentSamples.claudeModels, ofAgent: "claude", onHost: Fixture.workHostID)
        window.work.railClick(Fixture.chatWorkspaceID)
        window.show(drawer)
        if let panel { window.open(panel) }
        // Laid out, as design 15's window was in its window (`host`).
        window.root.layoutSubtreeIfNeeded()
        return window
    }

    /// `chats`: the sample state of a chat, by its ID.
    init(model: ShellModel, state: WorkState, chats: [String: ChatState] = [:], defaults: UserDefaults? = nil) {
        self.model = model
        self.state = state
        let suite = "pitwall.test.a920.fixture"
        style = StyleModel(defaults: UserDefaults(suiteName: suite) ?? .standard)
        dock = DockAppHost(style: style, store: nil)
        Theme.style = Theme.defaultStyle
        work = WorkController(shell: dock)
        chat = ChatController(shell: dock, defaults: defaults)
        review = ReviewController(shell: dock)
        archive = ArchiveController(shell: dock)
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
        chat.otherSheetIsOpen = { [weak self] in self?.work.sheet != nil || self?.review.hasSheet == true }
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
        // The dock's list is always open: its tab comes forward.
        review.showWorkspaces = { [weak self] in self?.dock.showWorkspaces() }
        review.openDrawer = { [weak self] kind in self?.show(kind) }
        review.otherSheetIsOpen = { [weak self] in self?.work.sheet != nil || self?.chat.hasSheet == true }
        // Card A42: the buttons of part 5 that open the editor, the Files
        // drawer or a terminal. The fixture has no terminal to open.
        chat.openFile = { [weak self] path in self?.review.openEditor(path) }
        chat.showFolder = { [weak self] path in self?.review.showFolder(path) }
        chat.openTerminalThere = { _, workspaceID in NSLog("Pitwall: no terminal in the fixture mode (%@)", workspaceID) }
        // Card A408: the Tools drawer of the sample chat, from the files of part 4.
        review.tools = { [weak self] in self?.chat.showsChat == true ? self?.toolsModel : nil }
        review.toolsAction = { [weak self] action in self?.changeTool(action) }
        // Only the sample of design 15's chats has the sample of its review.
        if chats[Fixture.chatIDs[0]] != nil { review.sample = Fixture.reviewSample() }
        // The times of the reference picture, on every Mac.
        chat.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        chat.locale = Locale(identifier: "en_US_POSIX")
        dock.onAction = { [weak self] action in self?.handle(action) }
        dock.join(
            work: work, chat: chat, review: review, terminalView: { [weak self] id in self?.terminal(id) },
            closeTerminal: { id in NSLog("Pitwall: no terminal to close in the fixture mode (%@)", id) })
        refresh()
    }

    /// The commands of the chat go to this connection, and the chat on the
    /// screen is watched there. `review`: the review asks this host too, in
    /// place of its sample, and the events of the chats are read.
    func connect(_ connection: Connection, review joinsReview: Bool = false) {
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

    /// Opens a sheet over the window: the list is always open in the dock.
    func open(_ panel: Panel) {
        switch panel {
        case .list:
            dock.showWorkspaces()
        case .add:
            work.open(.addProject(Fixture.addProjectModel(state)), onHost: Fixture.workHostID)
        case .project:
            work.send(WorkspaceListAction.projectSettings(projectID: "p-fitfight"))
        case .organization:
            work.send(WorkspaceListAction.organizationSettings(organizationID: "o2"))
        }
        root.layoutSubtreeIfNeeded()
    }

    /// Asks for a drawer, as design 15's icon bar did: its tab comes forward.
    /// `nil`, as design 15's window opened with no drawer: the placeholder
    /// Search comes in front of the review's tabs, so none of them shows.
    func show(_ drawer: DrawerKind?) {
        guard let drawer else {
            dock.bringTabForward(DockAppHost.searchID)
            return
        }
        // The terminals are made when they are first asked for, as design
        // 15's Terminal drawer made them.
        if drawer == .terminal { terminalsAsked = true }
        model.drawer = drawer
        refresh()
        root.layoutSubtreeIfNeeded()
    }

    /// True once the terminals were asked for (`show(.terminal)`).
    private var terminalsAsked = false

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

    private func handle(_ action: ShellAction) {
        switch action {
        case .selectTab(let id): model.selectedTabID = id
        }
        refresh()
    }

    /// Draws again, as `AppModel.render` does for the dock: the list stays
    /// open, and a drawer asked for comes forward once.
    func refresh() {
        guard work.isListOpen else {
            work.toggleList()
            return
        }
        chat.follow()
        review.follow()
        let decorated = chat.decorate(work.decorate(model))
        if dock.model != decorated {
            dock.model = decorated
        }
        model.drawer = nil
        work.render()
        chat.render()
        review.render()
        archive.render()
        dock.unreadCount = NextUnread.count(rail: chat.railDots())
    }

    /// The sample terminal of a tab, as the dock's fixture has it: a
    /// surface fed once with its lines, when it first has its size.
    private func terminal(_ id: String) -> NSView? {
        if let known = terminals[id] { return known }
        guard terminalsAsked, let lines = Fixture.terminalLines[id] else { return nil }
        let view = DockTerminalView(feed: Data(lines.utf8), style: style)
        terminals[id] = view
        return view
    }
}

import AppKit
import OSLog
import BastionKit

private let appDockLogger = Logger(subsystem: "bastion", category: "dock")

// Card A911. The dock as the window of the app (`BastionApp --dock`): the
// real workspaces, chats, review, editor and terminals of the engine, in
// the panels of cards A905 to A910. What design 15 shows goes so:
//
// - the title and the subtitle: the title bar's name and branch; the host
//   chip and its menu: at the right of the title bar, before the review's
//   state (the pull request);
// - the rail: not shown, the tab Workspaces replaces it, with the count of
//   the chats that wait for the owner after its title;
// - the terminal tabs: a tab `term:<id>` for each, holding that terminal's
//   own surface; a tab used selects its terminal, and closing a tab closes
//   its terminal;
// - the drawers: each is a tab, so a drawer only brings its tab forward;
//   Tools is a tab that the "+" lists;
// - every sheet covers the window's content.
//
// The layout is kept for each workspace in a `DockStore`; a workspace with
// no saved layout gets `DockLayout.standard`.

/// The dock as the window of an `AppModel`: the window of its work
/// (`DockWorkShell`), of its chat (`DockChatHost`) and of its review
/// (`DockReviewHost`), with the terminals and the title bar of the app.
@MainActor
public final class DockAppHost: AppHost {
    /// The tab Search (card A923).
    static let searchID = SearchController.panelID
    /// The drawers that have a tab: the review's three, and Tools.
    static let kinds: [DrawerKind] = [.changes, .files, .checks, .tools]

    /// The id of a terminal's tab.
    static func terminalPanelID(_ terminalID: String) -> String { "term:\(terminalID)" }

    /// The word after the machine on a terminal's tab while its stream is
    /// not live. `nil` for a live one.
    static func statusWord(_ status: TerminalTab.Status) -> String? {
        switch status {
        case .live: nil
        case .catchingUp: "catching up"
        case .paused: "paused"
        case .offline: "offline"
        case .ended: "ended"
        }
    }

    /// The window: its title bar and its dock. It keeps the controllers of
    /// the app and gives them the colors of each new theme.
    public let controller: DockWindowController
    let workShell: DockWorkShell
    let chatHost: DockChatHost
    let reviewHost: DockReviewHost
    /// Card A923. The tab Search, on the review's hosts.
    let search: SearchController
    private let style: StyleModel
    private let store: DockStore?
    private var dock: DockView { controller.dock }
    private var root: DockRootView { controller.root }

    private weak var work: WorkController?
    private weak var chat: ChatController?
    /// The view of a terminal: its surface, or the surface under the line of
    /// an agent's login. `nil` while the app has none.
    private var terminalView: @MainActor (String) -> NSView? = { _ in nil }
    /// Stops the processes of a terminal (`AppModel.closeTerminal`).
    private var closeTerminal: @MainActor (String) -> Void = { _ in }

    private var shown: ShellModel
    /// The view of each terminal's tab, by terminal id.
    private var terminals: [String: DockSurfaceView] = [:]
    /// The terminals whose tab was open at the last placing of the groups.
    private var openTerminals: Set<String> = []
    /// The terminals whose tab the person closed, until the host closed them.
    private var closing: Set<String> = []
    /// The workspace whose layout the dock shows, "" for none; `nil` before the first.
    private var layoutKey: String?
    private var layoutHost: String?
    /// Layouts on disk are shared by workspace ID. A kept editor belongs
    /// only to this window, its host and its workspace.
    private var keptLayouts: [ReviewController.Key: (layout: DockLayout, choice: UUID?, terminal: String?)] = [:]
    /// The selected terminal and the drawer of the model last shown.
    private var selectedTab: String?
    private var drawer: DrawerKind?
    private var sheet: NSView?
    /// Card A940. The tab "Get started" while it is open, and the layout it
    /// was opened in (the first start's has no workspace: ""). It stays in
    /// that layout, in the chats' group, until the person closes it; the
    /// layout of a workspace keeps its own tabs.
    private var getStarted: DockPanel?
    private var getStartedKey: String?
    /// Card A940. The person closed the tab "Get started".
    public var onGetStartedClosed: (@MainActor () -> Void)?
    /// Card A940. The group that the first start gave the whole window.
    private var getStartedAlone: String?
    /// True while the dock is changed here, not by the person.
    private var applying = false
    private var syncing = false
    private var syncAgain = false

    /// The window, in the theme in front of `style`, with the tabs
    /// Workspaces, Changes, Files, Checks and Search in the standard layout,
    /// and Tools closed. `store`: where the layout of each workspace is
    /// kept; `nil` keeps none.
    public init(style: StyleModel, store: DockStore?) {
        // The theme in front from the start: the views made below read it.
        Theme.style = style.tokens
        self.style = style
        self.store = store
        let workShell = DockWorkShell()
        let reviewHost = DockReviewHost(style: style, kinds: Self.kinds)
        self.workShell = workShell
        self.reviewHost = reviewHost
        chatHost = DockChatHost(chats: [], style: style)
        let model = ShellModel(
            title: "Bastion", subtitle: "", hosts: [], headerHostID: nil, tabs: [], selectedTabID: nil, drawer: nil)
        shown = model
        let search = SearchController()
        self.search = search
        let tools = DockReviewHost.kinds.map(DockReviewHost.panelID) + [Self.searchID]
        controller = DockWindowController(
            title: model.title, branch: "", workspaceID: "", panels: [workShell.panel] + reviewHost.panels + [search.panel],
            layout: DockLayout.standard(left: [DockWorkShell.panelID], middle: [], right: tools, bottom: []).sizingSidebar(), style: style)
        controller.workShell = workShell
        controller.reviewHost = reviewHost
        controller.search = search
        search.join(controller.dock)
        root.hostChip.onClick = { [weak self] chip in self?.onHostChip?(chip) }
        reviewHost.home = { [weak self] in self?.workHome }
        dock.onUse.append { [weak self] panel in self?.used(panel) }
        dock.onPlace.append { [weak self] in self?.placed() }
        // Card A955. The Dashboard's tab, read from the controllers that `join` gives the window.
        controller.attachDashboard()
    }

    /// Card A913. What the "+" of each group offers besides the closed tabs.
    var plusSource: DockPlusSource? {
        get { dock.plusSource }
        set { dock.plusSource = newValue }
    }

    /// Joins the controllers of the app. `terminalView` gives the view of
    /// a terminal, `closeTerminal` stops one whose tab the person closed.
    func join(
        work: WorkController, chat: ChatController, review: ReviewController, terminalView: @escaping @MainActor (String) -> NSView?,
        closeTerminal: @escaping @MainActor (String) -> Void
    ) {
        self.work = work
        self.chat = chat
        self.terminalView = terminalView
        self.closeTerminal = closeTerminal
        controller.work = work
        controller.chat = chat
        controller.review = review
        controller.projectTab = DockProjectTab(owner: controller, style: style)
        // Card A919. The archived workspaces are the last group of the list
        // itself, in the web's look: the group that design 15's panel shows
        // under the list stays empty here.
        workShell.attach(dock, work: work, archived: work.archivedRows, action: work.archivedAction)
        work.archivedRows = { _ in [] }
        chatHost.openFirst = { [weak self] id in self?.openFirstChat(id) }
        chatHost.join(dock, chat: chat)
        reviewHost.join(dock, root: root, review: review)
        // Card A923. Search asks the review's hosts, and opens a line as the review does.
        search.selection = { [weak work] in work?.selected }
        search.hosts = { [weak review] in review?.hosts() ?? [] }
        search.connection = { [weak review] hostID in review?.connection(hostID) }
        search.sample = { [weak review] in review?.sample?.searchFiles }
        search.openLine = { [weak review] path, line in review?.openFile(path, line: line) }
        search.follow()
    }

    /// Brings the tab Workspaces forward: the menu item "Workspaces", and
    /// "Show workspaces" of a drawer.
    func showWorkspaces() {
        dock.setSidebarVisible(true)
        dock.change { $0.add(DockWorkShell.panelID) }
    }

    // MARK: Following the app

    /// Shows what the app shows now: the title bar, the chats and the
    /// terminals of the selected workspace in the layout of that workspace,
    /// the selected terminal and the drawer asked for. A change that this
    /// causes (a chat selected by its tab) shows once this one is done.
    private func sync() {
        guard !syncing else {
            syncAgain = true
            return
        }
        syncing = true
        // Card A924. Tabs that go behind while the dock follows the app are
        // no doing of the person: the chat's panes follow when they are placed.
        chatHost.isSyncing = true
        defer {
            syncing = false
            chatHost.isSyncing = false
        }
        repeat {
            syncAgain = false
            applying = true
            syncOnce()
            applying = false
        } while syncAgain
    }

    private func syncOnce() {
        let selection = work?.selected
        let key = selection?.workspace.workspaceID ?? ""
        let entering = key != layoutKey || selection?.hostID != layoutHost
        // The title refresh follows Feed before the new layout is installed.
        if entering { root.feed?.leave() }
        if let workspace = selection?.workspace {
            root.show(title: shown.title, branch: workspace.branch, detail: DockRootView.detail(of: selection))
        } else {
            root.show(title: shown.title, branch: shown.subtitle, isBranch: false)
        }
        root.setHost(shown.headerHostID.flatMap { id in shown.hosts.first { $0.id == id } })

        let records = selection.flatMap { selection in chat?.chats(ofWorkspace: selection.workspace.workspaceID, onHost: selection.hostID) } ?? []
        let chats = chatHost.update(chats: records.map { (id: $0.chatID, title: $0.title.isEmpty ? "New chat" : $0.title) })
        let terms = updateTerminals()
        let added = chats.added + terms.added
        let removed = chats.removed + terms.removed
        if entering {
            enter(key, host: selection?.hostID, added: added, removed: removed)
        } else if !added.isEmpty || !removed.isEmpty {
            change(added: added, removed: removed)
        }
        for record in records {
            dock.setTitle(record.title.isEmpty ? "New chat" : record.title, of: DockChatHost.panelID(record.chatID))
        }
        openMissingTerminals()
        dock.standard = standardLayout()
        search.follow()

        if shown.selectedTabID != selectedTab {
            selectedTab = shown.selectedTabID
            if let id = selectedTab { bringForward(terminal: id) }
        }
        if shown.drawer != drawer {
            drawer = shown.drawer
            if let kind = drawer { bringForward(kind) }
        }
    }

    /// The terminals of the model: a view for each new one, its title, its
    /// host and its state on its tab, and its view from the app. Returns
    /// the panels of the new ones and the ids of those that went.
    private func updateTerminals() -> (added: [DockPanel], removed: [String]) {
        let ids = Set(shown.tabs.map(\.id))
        let gone = terminals.keys.filter { !ids.contains($0) }
        for id in gone { terminals[id] = nil }
        closing.formIntersection(ids)
        var added: [DockPanel] = []
        for tab in shown.tabs {
            let host = shown.hosts.first { $0.id == tab.hostID }?.name ?? ""
            let aside = Self.statusWord(tab.status).map { host.isEmpty ? $0 : "\(host) · \($0)" } ?? host
            let panelID = Self.terminalPanelID(tab.id)
            let view: DockSurfaceView
            if let known = terminals[tab.id] {
                view = known
                dock.setTitle(tab.title, of: panelID)
                dock.setAside(aside.isEmpty ? nil : aside, of: panelID)
            } else {
                view = DockSurfaceView(terminalID: tab.id, style: style)
                terminals[tab.id] = view
                added.append(DockPanel(id: panelID, title: tab.title, aside: aside.isEmpty ? nil : aside, monospaced: true, view: view))
            }
            view.hold(terminalView(tab.id))
        }
        return (added, gone.map(Self.terminalPanelID))
    }

    /// Another workspace: its chats and terminals take the place of the old
    /// one's, in the layout saved for it, else the standard one, and each
    /// change of the layout is saved for it from now on.
    private func enter(_ key: String, host: String?, added: [DockPanel], removed: [String]) {
        // Card A955c. An open Dashboard follows across workspaces, as the Search tab is always there: where it is now.
        let dashboard = controller.dashboard.flatMap { _ in DashboardController.place(in: dock.model) }
        dock.onChange = nil
        if let prior = reviewHost.keptOwner, prior.workspaceID == layoutKey, prior.hostID == layoutHost {
            keptLayouts[prior] = (dock.model, chat?.chatChoices[prior.workspaceID], selectedTab)
        }
        reviewHost.leaveWorkspace()
        for id in removed { dock.forget(id) }
        for panel in added { dock.register(panel) }
        // A saved layout whose tabs are all gone shows nothing: the standard one then.
        // Card A940: the tab "Get started" is a panel of its own layout only,
        // so the "+" of a workspace does not list it as a closed tab.
        layoutKey = key
        layoutHost = host
        if let panel = getStarted {
            if key == getStartedKey { dock.register(panel) } else { dock.forget(panel.id) }
        }
        var stored: DockLayout?
        if let host {
            let owner = ReviewController.Key(hostID: host, workspaceID: key)
            if let kept = keptLayouts.removeValue(forKey: owner),
               reviewHost.restoreKept(kept.layout, for: owner, explicitChat: kept.choice != chat?.chatChoices[key]) {
                stored = kept.layout
                // AppModel also remembers the selected terminal when its tab
                // is behind a file. Only a fresh selection should raise it.
                if let terminal = shown.selectedTabID, kept.terminal == terminal, shown.drawer != .terminal,
                   let active = kept.layout.group(holding: Self.terminalPanelID(terminal))?.active,
                   dock.panel(active)?.filePath != nil {
                    selectedTab = terminal
                }
                if let shown = chat?.shown, shown.hostID == host, shown.workspaceID == key,
                   let active = kept.layout.group(holding: DockChatHost.panelID(shown.chatID))?.active,
                   dock.panel(active)?.filePath != nil {
                    chatHost.restoreBehindEditor(shown, choice: kept.choice)
                }
            }
        }
        if stored == nil { stored = store?.load(workspace: key) }
        if let layout = stored, hidesChats(layout), wasSavedByOldApp(key) { stored = nil }
        controller.projectTab?.enter(saved: stored)
        // Register before filtering unknown tabs. A saved omission stays closed until a reopen or Reset.
        if let selected = work?.selected, selected.project?.chief == false, root.chiefHost == nil,
           NeedsYouWorkState.counts(selected.workspace),
           AppearanceSettings.current.layout == .notion || stored?.panels.contains(WorkspaceFeedPanel.id) == true {
            controller.feed.register()
        }
        // Card A955: the Dashboard's tab, when this workspace's layout holds it.
        controller.dashboard?.keep(for: stored)
        let saved = stored.flatMap { layout in layout.panels.contains { dock.panel($0) != nil } ? layout : nil }
        var next = saved?.sizingSidebar() ?? fronted(standardLayout(includingFeed: stored == nil))
        if let dashboard { controller.dashboard?.carry(dashboard, into: &next) }
        dock.use(next)
        controller.projectTab?.refresh()
        guard let store else { return }
        dock.onChange = { layout in
            do {
                try store.save(layout, workspace: key)
            } catch {
                appDockLogger.error("The layout of \(key, privacy: .public) was not saved: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Every chat of the workspace is a tab of the tools' group, where the overview of the quiet design covered it.
    private func hidesChats(_ layout: DockLayout) -> Bool {
        let homes = Set(chatHost.views.compactMap { layout.group(holding: DockChatHost.panelID($0.chatID))?.id })
        return homes.count == 1 && homes.first == layout.group(holding: DockReviewHost.panelID(.changes))?.id
    }

    /// Until this date the app itself put the first chat of a workspace there, and saved it. Later it is the choice of
    /// the person, and stays.
    private func wasSavedByOldApp(_ key: String) -> Bool {
        guard let file = store?.file(workspace: key) else { return false }
        do {
            let saved = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            return saved.map { $0 < Self.chatsHaveTheirPlace } ?? false
        } catch {
            appDockLogger.error("The date of the layout of \(key, privacy: .public) was not read: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// 1 Feb 2027, 00:00 UTC.
    static let chatsHaveTheirPlace = Date(timeIntervalSince1970: 1_801_440_000)

    /// Chats or terminals came or went in the workspace on the screen. A
    /// layout that is still the standard one becomes the new standard one;
    /// else a new chat joins the chats and a new terminal the terminals,
    /// behind the tab in front there (the chat and the terminal that the
    /// app shows come forward by themselves).
    private func change(added: [DockPanel], removed: [String]) {
        // Card A913. A chat or a terminal that the "+" of a group asked for
        // opens in that group, in front, and the layout stays the person's.
        let target = dock.takeExpectedTab(in: added)
        if isStandard, target == nil {
            for id in removed { dock.forget(id) }
            for panel in added { dock.register(panel) }
            let layout = fronted(standardLayout())
            dock.change { $0 = layout }
            return
        }
        if let chat = added.first(where: { $0.id.hasPrefix("chat:") })?.id, !dock.model.panels.contains(where: { $0.hasPrefix("chat:") }),
           target == nil || target?.group == toolsGroup {
            for id in removed { dock.forget(id) }
            for panel in added { dock.register(panel) }
            openFirstChat(chat)
            return
        }
        for id in removed { dock.remove(id) }
        for panel in added {
            dock.register(panel)
            if let target, panel.id == target.panel, dock.model.group(target.group) != nil {
                dock.change { $0.add(panel.id, to: target.group) }
            } else if panel.id.hasPrefix("chat:") {
                addBehind(panel.id, to: workHome)
            }
        }
    }

    /// With no chat on the screen there is no group for one: it takes the
    /// middle, as in the standard layout, and every other open tab stays
    /// behind it. Among the tools it would hide them, and in the first group
    /// it would cover the list of workspaces.
    private func openFirstChat(_ chat: String) {
        var layout = standardLayout()
        let middle = layout.group(holding: chat)?.id
        for id in dock.model.panels where dock.panel(id) != nil && layout.group(holding: id) == nil {
            layout.add(id, to: middle)
        }
        layout.activate(chat)
        layout = fronted(layout)
        dock.change { $0 = layout }
    }

    /// Each terminal of the model has a tab: closing a tab closes its
    /// terminal, so one with none is one that the layout did not know yet.
    private func openMissingTerminals() {
        for tab in shown.tabs where !closing.contains(tab.id) {
            let id = Self.terminalPanelID(tab.id)
            guard dock.panel(id) != nil, dock.model.group(holding: id) == nil else { continue }
            if let group = terminalsGroup {
                addBehind(id, to: group)
            } else if let tools = toolsGroup {
                // Under the tools, as the standard layout has the terminals.
                let front = dock.model.group(tools)?.active
                dock.change { layout in
                    layout.add(id, to: tools)
                    layout.move(id, to: tools, edge: .bottom)
                    if let front { layout.activate(front) }
                }
            } else {
                dock.change { $0.add(id) }
            }
        }
    }

    /// Opens the tab of `panel` in `group` behind the tab in front there.
    private func addBehind(_ panel: String, to group: String?) {
        let front = group.flatMap { dock.model.group($0)?.active }
        dock.change { layout in
            layout.add(panel, to: group)
            if let front { layout.activate(front) }
        }
    }

    /// The tab of a terminal comes forward, among the terminals.
    private func bringForward(terminal terminalID: String) {
        let id = Self.terminalPanelID(terminalID)
        guard dock.panel(id) != nil, !closing.contains(terminalID) else { return }
        let group = terminalsGroup
        if dock.openingChat == nil || shown.tabs.first(where: { $0.id == terminalID })?.title != "Setup" {
            dock.setGroup(holding: id, visible: true)
        }
        dock.change { $0.add(id, to: group) }
    }

    /// A drawer asked for: its tab comes forward. The terminal drawer is the
    /// tab of the selected terminal.
    private func bringForward(_ kind: DrawerKind) {
        switch kind {
        case .terminal:
            if let id = shown.selectedTabID ?? shown.tabs.first?.id { bringForward(terminal: id) }
        case .files, .changes, .checks, .tools:
            reviewHost.show(kind)
        }
    }

    // MARK: The layout

    /// The web's first layout for what the workspace has now: Workspaces at
    /// the left, the chats and the open file in the middle, the tools at
    /// the right, and the terminals under them. With no chat and no file
    /// the terminals take the middle, as in design 15. Tools is closed.
    private func standardLayout(includingFeed: Bool = true) -> DockLayout {
        let chats = chatHost.views.map { DockChatHost.panelID($0.chatID) }
        let files = dock.panels.map(\.id).filter { $0.hasPrefix("file:") && dock.model.group(holding: $0) != nil }
        // Card A3001: only the tools the dock has now (Chief's place sets them aside).
        var tools = DockReviewHost.kinds.map(DockReviewHost.panelID).filter { dock.panel($0) != nil }
        if includingFeed, AppearanceSettings.current.layout == .notion, dock.panel(WorkspaceFeedPanel.id) != nil {
            tools.append(WorkspaceFeedPanel.id)
        }
        if dock.panel(Self.searchID) != nil { tools.append(Self.searchID) }
        if AppearanceSettings.current.layout == .notion, dock.panel(DockProjectTab.id) != nil {
            tools.append(DockProjectTab.id)
        }
        let terms = shown.tabs.filter { !closing.contains($0.id) }.map { Self.terminalPanelID($0.id) }.filter { dock.panel($0) != nil }
        // Card A940. The tab "Get started" is the first of the chats' group, in its own layout.
        let work = (hasGetStarted ? [GetStartedController.panelID] : []) + chats + files
        return DockLayout.standard(left: [DockWorkShell.panelID], middle: work.isEmpty ? terms : work, right: tools, bottom: work.isEmpty ? [] : terms).sizingSidebar()
    }

    /// `layout` with the chat on the screen and the selected terminal in
    /// front, so placing it changes neither.
    private func fronted(_ layout: DockLayout) -> DockLayout {
        var layout = layout
        if let chatID = chat?.shown?.chatID { layout.activate(DockChatHost.panelID(chatID)) }
        if let id = shown.selectedTabID { layout.activate(Self.terminalPanelID(id)) }
        return layout
    }

    /// True when the groups hold the tabs of the standard layout, in any
    /// order and any size.
    private var isStandard: Bool {
        dock.model.groups.map { Set($0.tabs) } == dock.standard.groups.map { Set($0.tabs) }
    }

    /// The group of the chats, where a chat or a file opens; with no chat,
    /// the group of the tools.
    private var workHome: String? {
        chatHost.home ?? toolsGroup
    }

    private var toolsGroup: String? {
        (DockReviewHost.kinds.map(DockReviewHost.panelID) + [Self.searchID]).lazy.compactMap { self.dock.model.group(holding: $0)?.id }.first
    }

    private var terminalsGroup: String? {
        dock.model.groups.first { $0.tabs.contains { $0.hasPrefix("term:") } }?.id
    }

    // MARK: What the person does in the dock

    /// A tab used: a terminal's selects it, as design 15's tab bar does.
    private func used(_ panel: String) {
        guard panel.hasPrefix("term:") else { return }
        let terminalID = String(panel.dropFirst(5))
        guard terminals[terminalID] != nil else { return }
        onAction?(.selectTab(terminalID))
    }

    /// After each placing of the groups: a terminal whose tab the person
    /// closed is closed.
    private func placed() {
        let open = Set(terminals.keys.filter { dock.model.group(holding: Self.terminalPanelID($0)) != nil })
        if !applying { controller.projectTab?.refresh(placementOnly: true) }
        let closed = openTerminals.subtracting(open)
        openTerminals = open
        guard !applying else { return }
        // Card A940. The person closed the tab "Get started": Help brings it back.
        if let panel = getStarted, hasGetStarted, dock.model.group(holding: panel.id) == nil {
            getStarted = nil
            getStartedKey = nil
            dock.forget(panel.id)
            dock.standard = standardLayout()
            restoreAfterGetStarted()
            onGetStartedClosed?()
        }
        for terminalID in closed where terminals[terminalID] != nil && !closing.contains(terminalID) {
            closing.insert(terminalID)
            closeTerminal(terminalID)
        }
    }

    // MARK: Card A940: the tab "Get started"

    /// Opens the tab in the chats' group (with no chat, where the chats
    /// would be), in front. A tab that is open already comes to the front.
    /// `alone`: its group fills the window, as the web draws the first start
    /// (a double click on the tab, or closing it, gives the others back).
    public func openGetStarted(_ panel: DockPanel, alone: Bool) {
        controller.home.leave(restoringKeyboard: false)
        let wasStandard = isStandard
        getStarted = panel
        getStartedKey = layoutKey ?? ""
        applying = true
        defer { applying = false }
        dock.register(panel)
        if dock.model.group(holding: panel.id) != nil {
            dock.setGroup(holding: panel.id, visible: true)
            dock.change { $0.activate(panel.id) }
        } else if wasStandard {
            let layout = fronted(standardLayout())
            dock.change { next in
                next = layout
                next.activate(panel.id)
            }
        } else {
            let group = chatHost.home ?? terminalsGroup ?? toolsGroup
            dock.change { $0.add(panel.id, to: group) }
        }
        dock.standard = standardLayout()
        if alone, dock.model.maximized == nil, let group = dock.model.group(holding: panel.id)?.id {
            dock.change { $0.maximize(group) }
            getStartedAlone = group
        }
    }

    /// The window the first start gave to the tab goes back to every group.
    private func restoreAfterGetStarted() {
        guard let group = getStartedAlone else { return }
        getStartedAlone = nil
        if dock.model.maximized == group { dock.change { $0.restore() } }
    }

    /// Closes the tab, as its close button does, and forgets it.
    public func closeGetStarted() {
        guard let panel = getStarted else { return }
        getStarted = nil
        getStartedKey = nil
        applying = true
        defer { applying = false }
        dock.remove(panel.id)
        dock.standard = standardLayout()
        restoreAfterGetStarted()
    }

    /// The tab is open, and the layout on the screen is the one it lives in.
    private var hasGetStarted: Bool {
        getStarted != nil && (layoutKey ?? "") == getStartedKey
    }

    /// The tab is open in the dock.
    public var isGetStartedOpen: Bool {
        getStarted.map { dock.model.group(holding: $0.id) != nil } ?? false
    }

    /// Card A725. The banner of a host newer than this app, with its words,
    /// under the title bar; `nil` removes it.
    func setNewerHost(_ text: String?, onClose: @escaping @MainActor () -> Void) {
        root.setNewerHost(text, onClose: onClose)
    }

    /// Card A725. The words of the banner on the window now, or `nil`.
    var newerHostText: String? { root.newerHost?.text }

    /// Card A1901. The line of many chats that retry, under the title bar;
    /// `nil` removes it.
    func setRetryBanner(_ text: String?, onOpenStatus: @escaping @MainActor () -> Void) {
        root.setRetryBanner(text, onOpenStatus: onOpenStatus)
    }

    /// Card A1901. The words of that line on the window now, or `nil`.
    var retryBannerText: String? { root.retryBanner?.text }

    // MARK: AppHost

    public var model: ShellModel {
        get { shown }
        set {
            shown = newValue
            sync()
        }
    }

    /// Each terminal's tab holds its own view (`terminalView`), also when
    /// several are in front at once: the dock has no one slot to fill.
    public func setTerminalView(_ view: NSView?) {}

    public var onAction: (@MainActor (ShellAction) -> Void)?
    public var onHostChip: (@MainActor (NSView) -> Void)?

    /// After the title of the tab Workspaces, as design 15's rail has it on
    /// its button. "Next Unread" is in the menu.
    public var unreadCount = 0 {
        didSet { dock.setAside(unreadCount > 0 ? NextUnread.countText(unreadCount) : nil, of: DockWorkShell.panelID) }
    }

    public var shownSheet: NSView? { sheet }

    public var window: NSWindow? { controller.window }

    /// One sheet at a time over the window's content, as in design 15: a
    /// new one takes the place of the one before.
    public func setSheet(_ view: NSView?) {
        guard sheet !== view else { return }
        sheet?.removeFromSuperview()
        sheet = view
        guard let view else { return }
        view.frame = root.bounds
        view.autoresizingMask = [.width, .height]
        root.addSubview(view)
    }

    // MARK: ChatHost

    public func setPanes(_ panes: [String: NSView], near: String?) {
        // The chats of the workspace may have changed with no change of the model.
        sync()
        chatHost.setPanes(panes, near: near)
    }

    public var frontChats: [String] { chatHost.frontChats }

    /// The chat's tabs are not shown: the dock's tabs are the chats. Card
    /// A925: at each render of the chat they take the state of their chats.
    public func setHeaderCenter(_ view: NSView?, width: CGFloat) {
        chatHost.setHeaderCenter(view, width: width)
    }

    // MARK: ReviewHost

    public func setHeaderRight(_ view: NSView?, width: CGFloat) {
        reviewHost.setHeaderRight(view, width: width)
    }

    public var changesCount: Int {
        get { reviewHost.changesCount }
        set { reviewHost.changesCount = newValue }
    }

    public var shownDrawers: [DrawerKind] { reviewHost.shownDrawers }

    public func setDrawerBody(_ view: NSView?, of kind: DrawerKind) {
        reviewHost.setDrawerBody(view, of: kind)
    }

    public func showCover() {
        reviewHost.showCover()
    }

    public func setCover(_ view: NSView?, path: String?) {
        reviewHost.setCover(view, path: path)
        // Each render updates the file listing and the project, even with no change to the window title.
        controller.projectTab?.refresh()
    }

    // MARK: WorkShell

    public func setBar(_ view: NSView?, height: CGFloat) {
        let foot = workShell.view.foot
        workShell.setBar(view, height: height)
        // The button Settings lies over the list's foot, in the window's own view.
        if workShell.view.foot != foot { controller.root.needsLayout = true }
    }

    public func setPanel(_ view: NSView?, width: CGFloat) {
        workShell.setPanel(view, width: width)
    }
}

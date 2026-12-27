import AppKit
import BastionKit

// Part 22, card A2205 (CONTRACTS-22.md 5): the tab is the Sidebar while the
// layout is Notion, with its title; the marks, the archive, the count of Needs
// you and the 5-hour window go to it as the marks go to the list.
// Card A910. The work in the dock: the tab Workspaces holds the real list of
// the `WorkController` (design 15's list panel, with its host chips), always
// there; a choice in it names the workspace in the title bar; the bar of a
// workspace that is not ready sits under the list; the sheets (add a
// project, the settings of a project or of an organization) cover the
// window, as the chat's do.

/// The dock as the window of the work. Design 15 opens its list as a panel
/// and closes it after a choice; here the list is a tab, so the list opens
/// again at once after each choice and the same panel stays in the tab.
@MainActor
final class DockWorkShell: WorkShell {
    /// The id of the tab Workspaces.
    static let panelID = "workspaces"

    let view = DockWorkView()
    private weak var dock: DockView?
    private weak var root: DockRootView?
    private weak var work: WorkController?
    private var sheet: NSView?
    /// Card A919. The archived workspaces of a host, and what the buttons of
    /// their group do: the archive's (`ArchiveController`). The list shows
    /// them as its last group.
    private var archivedRows: @MainActor (_ hostID: String) -> [ArchivedRow] = { _ in [] }
    private var archivedAction: @MainActor (_ action: ArchivedListAction, _ hostID: String) -> Void = { _, _ in }
    /// Card A919. The archive of a dock with no app (the fixture's): made by
    /// `join`, with this shell as the host of its sheets. The app has its own.
    private(set) var archive: ArchiveController?

    /// The tab Workspaces. A tool: it sits back on `frame`, as design 15's
    /// panel sits on its `surface`. Part 22, card A2205: its title follows the
    /// layout (`title(for:)`).
    var panel: DockPanel {
        DockPanel(id: Self.panelID, title: Self.title(for: AppearanceSettings.current.layout), view: view)
    }

    /// Part 22, card A2205 (CONTRACTS-22.md 5): "Sidebar" in the Notion layout,
    /// "Workspaces" in Classic. The panel keeps its id.
    static func title(for layout: PageLayout) -> String {
        layout == .notion ? "Sidebar" : "Workspaces"
    }

    /// Part 22, card A2205. True while a read of the Sidebar's counts waits
    /// for the end of this turn of the main loop.
    private var countsLater = false

    init() {
        view.beforePlacing = { [weak self] in self?.showMarks() }
        // The tab takes its title at once; the panel draws the other layout by itself.
        NotificationCenter.default.addObserver(forName: AppearanceSettings.layoutDidChange, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.dock?.setTitle(Self.title(for: AppearanceSettings.current.layout), of: Self.panelID)
                self.showMarks()
            }
        }
    }

    /// Card A914. The marks of the list's rows: the state of the agents of
    /// each workspace of the host that the list shows, as design 15's rail
    /// shows it (`ChatController.decorate`): a ready workspace with chats
    /// has the dot of its chats. The chat is the window's, which joins
    /// after the work: so this runs at each placing of the tab too.
    private func showMarks() {
        guard let panel = view.list as? WorkPanelView else { return }
        let list = panel.list
        let dots = agentDots()
        if list.agentDots != dots { list.agentDots = dots }
        // Card A1901: the workspaces whose agent retries a request.
        let retrying = retryingWorkspaces()
        if list.retrying != retrying { list.retrying = retrying }
        // Part 22, card A2205: the Sidebar shows the same marks.
        panel.sidebar.agentDots = dots
        panel.sidebar.retrying = retrying
        if Quiet.on { showChats(on: panel.sidebar) }
        panel.sidebar.checkAccountMenu()
        showCounts()
    }

    /// Part 22, card A2205 (CONTRACTS-22.md 5.1 rules 4 and 10). The count of Needs you and the 5-hour window of
    /// the Sidebar, and the lines of the machines that do not answer above it, now and once more at the end of this
    /// turn: the status bar, the page "Needs you" and those lines read the app after the work draws.
    private func showCounts() {
        // The old list shows neither: nothing is read for it.
        guard AppearanceSettings.current.layout == .notion, let panel = view.list as? WorkPanelView else { return }
        let window = dock?.window?.windowController as? DockWindowController
        panel.sidebar.needsYouCount = Self.needsYouCount(window)
        panel.sidebar.usage = Self.usage(window)
        showChief(on: panel.sidebar)
        panel.followNotices()
        guard !countsLater else { return }
        countsLater = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.countsLater = false
            guard let panel = self.view.list as? WorkPanelView else { return }
            let window = self.dock?.window?.windowController as? DockWindowController
            panel.sidebar.needsYouCount = Self.needsYouCount(window)
            panel.sidebar.usage = Self.usage(window)
            self.showChief(on: panel.sidebar)
            panel.followNotices()
        }
    }

    /// Part 30, card A3001 (CONTRACTS-30.md 10.2 rule 1). Chief's row of the Sidebar, from the host of the list: its
    /// count is the open items and the drafts of Chief there, and its mark twinkles while one of its threads works.
    private func showChief(on sidebar: SidebarView) {
        guard let work, let hostID = work.currentHostID, let state = work.work(ofHost: hostID) else {
            sidebar.chiefCount = 0
            sidebar.chiefWorking = false
            return
        }
        sidebar.chiefCount = state.chief.count
        let chat = (dock?.window?.windowController as? DockWindowController)?.chat
        let threads = state.chief.home.map { chat?.chats(ofWorkspace: $0.workspaceID, onHost: hostID) ?? [] } ?? []
        sidebar.chiefWorking = threads.contains { chat?.dot(of: $0) == .working }
    }

    /// The count of the page "Needs you" (CONTRACTS-17.md 10.4, `needsYouPageCount`): the agents that wait for
    /// the owner as the status bar counts them, with the page's test items and to-dos, and Chief's open items (card
    /// A3003, CONTRACTS-30.md 10.4 rule 1: `NeedsYouWork.count`). The agents are read from the chats now, not from the
    /// Dashboard's last read, which waits while its tab is behind.
    static func needsYouCount(_ window: DockWindowController?) -> Int {
        guard let window, let chat = window.chat else { return 0 }
        let waiting = chat.railDots().filter { $0.dot == .needsYou }.count
        let page = window.dashboard.flatMap { NeedsYouWork.of($0.model) }
        return waiting + (page?.count ?? 0)
    }

    /// The status bar's 5-hour item, as it reads it: its words ("21%") and its tooltip. `nil` while it is unknown.
    static func usage(_ window: DockWindowController?) -> SidebarUsage? {
        guard let item = window?.statusBar?.items.first(where: { $0.id == .usage }), !item.text.isEmpty else { return nil }
        return SidebarUsage(text: item.text, tooltip: item.tooltip)
    }

    /// The switcher can outlive a Mac selection. Resolve its own window's active
    /// host and the already loaded summary together while checking the menu.
    static func accountUsage(for sidebar: SidebarView) -> [String] {
        guard AppearanceSettings.current.layout == .notion, !sidebar.isHiddenOrHasHiddenAncestor,
              let window = sidebar.window?.windowController as? DockWindowController,
              let panel = window.workShell?.view.list as? WorkPanelView, panel.sidebar === sidebar, panel.layoutShown == .notion,
              let board = window.dashboard, board.belongs(to: window), !board.model.isFixture,
              let app = board.model.registeredApp(), window.work === app.work, app.work.isListOpen,
              let id = sidebar.hostID, app.work.currentHostID == id, app.work.isConnected(id),
              let mac = LiveMachineTarget.resolve(id, in: app), sidebar.workspaceConnection == ObjectIdentifier(mac.connection),
              let host = app.hosts[id], host.state.epoch != nil,
              let source = app.usage.verifiedSummary(for: id, on: mac.connection), source.limitsComplete else { return [] }
        let matches = app.work.hosts().filter { $0.chip.id == id }
        guard matches.count == 1, let shown = matches.first, shown.work == host.work,
              shown.chip.name.utf8.elementsEqual(mac.record.name.utf8) else { return [] }
        let owners = host.work.organizations
        let now = app.usage.now()
        let summary = app.usage.summary
        let points = Dictionary(grouping: summary.points, by: \.account)
        return UsagePageData.accounts(of: app).compactMap { account in
            let name = account.name
            guard name != id, name != mac.welcome, !name.contains("@"), UUID(uuidString: name) == nil, !ToolCallText.sensitive(name),
                  let owner = OrganizationAccounts.claudeOwner(of: name, in: owners),
                  owner.name.utf8.elementsEqual(account.organization.utf8),
                  !owners.contains(where: {
                      $0.organizationID != owner.organizationID && ChatAccounts.names(of: $0.accounts).contains(name)
                  }),
                  summary.names[owner.organizationID]?.utf8.elementsEqual(owner.name.utf8) == true,
                  sidebar.sections.contains(where: { $0.id == owner.organizationID && $0.name.utf8.elementsEqual(owner.name.utf8) }),
                  let samples = points[name],
                  let reading = AppStatusState.Usage.latest(UsageSummary.session, account: name, points: samples,
                                                          interval: source.interval, now: now),
                  reading.tsMs >= owner.createdMs, let used = reading.usedPercent else { return nil }
            return "\(ChatAccounts.label(name)) · \(Int(used.rounded()))% used"
        }
    }

    private func retryingWorkspaces() -> Set<String> {
        guard let work, let hostID = work.currentHostID, let chat = (dock?.window?.windowController as? DockWindowController)?.chat else { return [] }
        return chat.retryingWorkspaces(onHost: hostID)
    }

    /// The quiet design: the chats of each workspace under it in the Sidebar. A click shows that chat.
    private func showChats(on sidebar: SidebarView) {
        guard let work, let hostID = work.currentHostID, let chat = (dock?.window?.windowController as? DockWindowController)?.chat,
            let state = work.work(ofHost: hostID)
        else {
            sidebar.chats = [:]
            return
        }
        var all: [String: [SidebarChat]] = [:]
        for workspace in state.workspaces where workspace.state == .ready {
            let chats = chat.chats(ofWorkspace: workspace.workspaceID, onHost: hostID)
            guard !chats.isEmpty else { continue }
            all[workspace.workspaceID] = chats.map { SidebarChat(id: $0.chatID, title: $0.title, dot: chat.dot(of: $0, onHost: hostID)) }
        }
        sidebar.chats = all
        sidebar.shownChatID = chat.shownChatID
        sidebar.onChat = { [weak chat] workspaceID, chatID in chat?.pick(chatID, inWorkspace: workspaceID) }
    }

    private func agentDots() -> [String: AgentDot] {
        guard let work, let hostID = work.currentHostID, let chat = (dock?.window?.windowController as? DockWindowController)?.chat,
            let state = work.work(ofHost: hostID)
        else { return [:] }
        var dots: [String: AgentDot] = [:]
        for workspace in state.workspaces where workspace.state == .ready && !chat.chats(ofWorkspace: workspace.workspaceID, onHost: hostID).isEmpty {
            dots[workspace.workspaceID] = chat.dot(ofWorkspace: workspace.workspaceID, onHost: hostID)
        }
        return dots
    }

    /// Joins the dock, its title bar and the controller: each change of the
    /// work draws here (`render`), and it draws once now. Card A919: with an
    /// archive of its own for the group "Archived", whose sheet (delete)
    /// covers the window as the work's do.
    func join(_ dock: DockView, root: DockRootView, work: WorkController) {
        self.root = root
        let archive = ArchiveController(shell: self)
        archive.selection = { [weak work] in work?.selected }
        archive.hosts = { [weak work] in work?.hosts() ?? [] }
        archive.changed = { [weak self] in self?.render() }
        archive.notice = { [weak work] text in work?.notice(text) }
        archive.otherSheetIsOpen = { [weak self, weak work] in
            let window = self?.dock?.window?.windowController as? DockWindowController
            return work?.sheet != nil || window?.chat?.hasSheet == true
        }
        archive.showWorkspace = { [weak work] workspaceID, hostID in work?.show(workspaceID: workspaceID, onHost: hostID) }
        self.archive = archive
        // The work leaves the sheet of the archive in place.
        let otherSheet = work.chatSheetIsOpen
        work.chatSheetIsOpen = { [weak archive] in otherSheet() || archive?.hasSheet == true }
        attach(
            dock, work: work, archived: { [weak archive] hostID in archive?.rows(ofHost: hostID) ?? [] },
            action: { [weak archive] action, hostID in archive?.send(action, onHost: hostID) })
        work.changed = { [weak self] in self?.render() }
        render()
    }

    /// Card A919. Knows the dock and the work, whose owner draws them (the
    /// app's `DockAppHost`, or `join`): the list gets the marks of the
    /// agents and the group "Archived" from them at each render.
    /// `archived` and `action` are the archive's rows and buttons.
    func attach(
        _ dock: DockView, work: WorkController, archived: @escaping @MainActor (String) -> [ArchivedRow],
        action: @escaping @MainActor (ArchivedListAction, String) -> Void
    ) {
        self.dock = dock
        self.work = work
        archivedRows = archived
        archivedAction = action
    }

    /// Card A919. The group "Archived" of the host that the list shows, as
    /// the last group of the list.
    private func showArchived() {
        guard let panel = view.list as? WorkPanelView, let work else { return }
        let list = panel.list
        let hostID = work.currentHostID ?? ""
        let rows = archivedRows(hostID)
        list.archived = rows
        let action = archivedAction
        list.onArchivedAction = { action($0, hostID) }
        // Part 22, card A2205: the Sidebar's group "Archived", each row with its project's icon.
        let projects = work.work(ofHost: hostID)?.workspaces.map { ($0.workspaceID, $0.projectID) } ?? []
        panel.sidebar.archived = rows
        panel.sidebar.archivedProjects = Dictionary(projects, uniquingKeysWith: { first, _ in first })
        panel.sidebar.onArchivedAction = { action($0, hostID) }
    }

    /// After each change of the work: the list is open, the title bar names
    /// the selected workspace and its branch, and the controller puts its
    /// views here.
    func render() {
        guard let work else { return }
        guard work.isListOpen else {
            // A choice closed the list, as in design 15. It opens again, and
            // that change draws.
            work.toggleList()
            return
        }
        let selected = work.selected?.workspace
        root?.show(title: selected.map(WorkspaceHeader.title) ?? "", branch: selected?.branch ?? "", detail: DockRootView.detail(of: work.selected))
        work.render()
        archive?.render()
    }

    /// The colors of a new theme, which `Theme.style` holds already, for the
    /// list. The bar and a sheet keep theirs until they are made again.
    func applyColors() {
        (view.list as? WorkPanelView)?.applyColors()
        view.needsDisplay = true
    }

    // MARK: WorkShell

    var window: NSWindow? { dock?.window }

    func setBar(_ view: NSView?, height: CGFloat) {
        self.view.setBar(view, height: height)
    }

    /// The list fills the tab: the tab's width, not design 15's `width`.
    /// Each render of the work gives it the marks of the agents again, and
    /// the archived workspaces (card A919).
    func setPanel(_ view: NSView?, width: CGFloat) {
        self.view.setList(view)
        showMarks()
        showArchived()
    }

    func setSheet(_ view: NSView?) {
        guard sheet !== view else { return }
        sheet?.removeFromSuperview()
        sheet = view
        guard let view, let content = window?.contentView else { return }
        view.frame = content.bounds
        view.autoresizingMask = [.width, .height]
        content.addSubview(view)
    }
}

/// The view of the tab Workspaces: design 15's panel of the list over the
/// whole tab, and at its foot the bar of the selected workspace while it is
/// not ready (setting up, failed, archiving). Card A914: the bar has the
/// list's quiet look, on `tint` and rounded as a row, with no rule.
@MainActor
final class DockWorkView: NSView {
    /// Design 15's panel draws a line on its right edge, where it meets the
    /// middle of its window. In a group that edge is the group's own: the
    /// panel runs this much past the tab, which cuts the line off.
    private static let panelEdge: CGFloat = 1

    /// The panel of the list, once the controller gave it.
    private(set) var list: NSView?
    /// The bar of the selected workspace, and its height.
    private(set) var bar: NSView?
    private var barHeight: CGFloat = 0
    /// What the bar takes of the tab, under the list.
    var foot: CGFloat { bar == nil ? 0 : barHeight + DockMetrics.line }
    /// Card A914. Called before each placing: the shell gives the list the
    /// marks of the agents.
    var beforePlacing: (() -> Void)?

    init() {
        super.init(frame: .zero)
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    func setList(_ view: NSView?) {
        guard list !== view else { return }
        list?.removeFromSuperview()
        list = view
        if let view { addSubview(view, positioned: .below, relativeTo: nil) }
        needsLayout = true
    }

    func setBar(_ view: NSView?, height: CGFloat) {
        guard bar !== view || barHeight != height else { return }
        if bar !== view {
            bar?.removeFromSuperview()
            bar = view
            if let view {
                // It sits on the card that `draw` paints, not on a color of its own.
                view.layer?.backgroundColor = nil
                addSubview(view)
            }
        }
        barHeight = view == nil ? 0 : height
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        place()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        place()
    }

    private func place() {
        beforePlacing?()
        list?.frame = CGRect(x: 0, y: 0, width: bounds.width + Self.panelEdge, height: max(0, bounds.height - foot))
        bar?.frame = CGRect(x: 0, y: bounds.height - barHeight, width: bounds.width, height: barHeight)
    }

    /// The card under the bar: `tint`, inside the list's side padding, with
    /// the corners of a row of the list.
    override func draw(_ dirtyRect: NSRect) {
        guard bar != nil else { return }
        let inset = Theme.List.inset
        let card = CGRect(x: inset, y: bounds.height - barHeight + 2, width: max(0, bounds.width - 2 * inset), height: max(0, barHeight - 4))
        Theme.Color.hoverWash.setFill()
        NSBezierPath(roundedRect: card, xRadius: Theme.List.rowRadius, yRadius: Theme.List.rowRadius).fill()
    }
}

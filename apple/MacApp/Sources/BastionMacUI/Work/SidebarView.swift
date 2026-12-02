import AppKit
import BastionKit

// Part 22, card A2205 (CONTRACTS-22.md 5). The web's Sidebar (`testing-ui/app/variants/v11-sidebar.tsx`,
// `design/reference/part21/web-workspace.png`) in the dock's tab while the layout is Notion: the search, Home and
// Needs you, New workspace, then every workspace of the host picked by status, with its project's icon, the
// agent's state on the icon's corner and the lines it changed, and the footer with the organization and the
// 5-hour window. It changes nothing itself: a row sends the old list's `WorkspaceListAction`s, Home and Needs you
// ask the window through the responder chain (`HomeActions`), and the window says when Home is on
// (`HomeEvents.didChange`).

/// The identifiers of the Sidebar's views, for tests.
enum SidebarID {
    static let view = "sidebar"
    static let search = "sidebar.search"
    static let home = "sidebar.home"
    static let needsYou = "sidebar.needsYou"
    static let needsYouCount = "sidebar.needsYouCount"
    static let newWorkspace = "sidebar.newWorkspace"
    static let hover = "sidebar.hover"
    static let list = "sidebar.list"
    static func group(_ id: String) -> String { "sidebar.group.\(id)" }
    static func groupCount(_ id: String) -> String { "sidebar.groupCount.\(id)" }
    static func row(_ workspaceID: String) -> String { "sidebar.row.\(workspaceID)" }
    static func rowIcon(_ workspaceID: String) -> String { "sidebar.rowIcon.\(workspaceID)" }
    static func rowName(_ workspaceID: String) -> String { "sidebar.rowName.\(workspaceID)" }
    static func rowDetail(_ workspaceID: String) -> String { "sidebar.rowDetail.\(workspaceID)" }
    static func rowAdded(_ workspaceID: String) -> String { "sidebar.rowAdded.\(workspaceID)" }
    static func rowRemoved(_ workspaceID: String) -> String { "sidebar.rowRemoved.\(workspaceID)" }
    static func rowRetrying(_ workspaceID: String) -> String { "sidebar.rowRetrying.\(workspaceID)" }
    static func retry(_ workspaceID: String) -> String { "sidebar.retry.\(workspaceID)" }
    static func discard(_ workspaceID: String) -> String { "sidebar.discard.\(workspaceID)" }
    static func archived(_ workspaceID: String) -> String { "sidebar.archived.\(workspaceID)" }
    static func archivedName(_ workspaceID: String) -> String { "sidebar.archivedName.\(workspaceID)" }
    static func archivedMeta(_ workspaceID: String) -> String { "sidebar.archivedMeta.\(workspaceID)" }
    static func restore(_ workspaceID: String) -> String { "sidebar.restore.\(workspaceID)" }
    static func delete(_ workspaceID: String) -> String { "sidebar.delete.\(workspaceID)" }
    static let footer = "sidebar.footer"
    static let footerName = "sidebar.footerName"
    static let footerUsage = "sidebar.footerUsage"
    /// The items of the menu of New workspace, and of a row's menu.
    static func newWorkspaceItem(_ projectID: String) -> String { "sidebar.newWorkspaceItem.\(projectID)" }
    static let addProjectItem = "sidebar.addProjectItem"
    static let projectSettingsItem = "sidebar.projectSettingsItem"
}

private typealias M = SidebarMetrics

/// The Sidebar. What it shows is set from outside (`WorkPanelView`, `DockWorkShell`); it is drawn again at its next
/// layout, and only while it shows.
@MainActor
final class SidebarView: FlippedView {
    /// The workspaces of the host picked, as the old list has them, and the one selected.
    var sections: [OrganizationSection] = [] {
        didSet { if sections != oldValue { invalidate() } }
    }
    var selectedWorkspaceID: String? {
        didSet { if selectedWorkspaceID != oldValue { invalidate() } }
    }
    /// The progress of the workspaces that show a stage (`WorkspaceStages.shown`): their group and their lines.
    var progress: [String: BNWorkspaceProgress] = [:] {
        didSet { if progress != oldValue { invalidate() } }
    }
    /// The state of the agents of each workspace, the old list's marks.
    var agentDots: [String: AgentDot] = [:] {
        didSet { if agentDots != oldValue { invalidate() } }
    }
    /// The workspaces with an agent that retries a request.
    var retrying: Set<String> = [] {
        didSet { if retrying != oldValue { invalidate() } }
    }
    /// The workspaces that move or moved: read-only, the one that moves with the turning arc.
    var moveStates: [String: BNWorkspaceState] = [:] {
        didSet { if moveStates != oldValue { invalidate() } }
    }
    /// The archived workspaces of the host, and the project of each, for its icon.
    var archived: [ArchivedRow] = [] {
        didSet { if archived != oldValue { invalidate() } }
    }
    var archivedProjects: [String: String] = [:] {
        didSet { if archivedProjects != oldValue { invalidate() } }
    }
    /// The count of the page "Needs you" (CONTRACTS-17.md 10.4).
    var needsYouCount = 0 {
        didSet { needsYouRow.count = needsYouCount }
    }
    /// The 5-hour window of the account in front, as the status bar's item says it. `nil`: unknown.
    var usage: SidebarUsage? {
        didSet { if usage != oldValue { footer.usage = usage } }
    }

    var onAction: ((WorkspaceListAction) -> Void)?
    var onArchivedAction: ((ArchivedListAction) -> Void)?
    /// The menu of a row: the old list's items, before "Project settings…".
    var rowMenu: ((String) -> NSMenu?)?
    /// CONTRACTS-2.md 6.7: the field of a workspace renamed from its row.
    let renamer = WorkspaceRenamer()

    /// True while the window shows Home (`HomeEvents.didChange`).
    private(set) var isHomeOn = false

    let searchRow = SidebarSearchRow()
    let homeRow = SidebarNavRow(symbol: "house", title: "Home", id: SidebarID.home)
    let needsYouRow = SidebarNavRow(symbol: "tray", title: "Needs you", id: SidebarID.needsYou, countID: SidebarID.needsYouCount)
    let newRow = SidebarNavRow(symbol: "plus", title: "New workspace", id: SidebarID.newWorkspace)
    let footer = SidebarFooter()
    let slab = SidebarSlab()
    private let scroll = NSScrollView()
    private let content = SidebarListView()
    /// The views of the list from the top, with their key (to keep the hover across a build), height and gap above.
    private var blocks: [(view: SidebarButton, key: String, height: CGFloat, gap: CGFloat)] = []
    private var needsRebuild = true
    /// The key of the row under the pointer, while the list's background is on it.
    private(set) var hoveredKey: String?
    /// The menu of New workspace while it is open: a menu keeps its targets weakly.
    private var shownMenu: NSMenu?

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(SidebarID.view)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Sidebar")

        searchRow.onClick = { [weak self] in self?.search() }
        homeRow.onClick = { [weak self] in self?.ask(#selector(HomeActions.showHome(_:))) }
        needsYouRow.onClick = { [weak self] in self?.ask(#selector(HomeActions.showNeedsYou(_:))) }
        newRow.onClick = { [weak self] in self?.showNewWorkspaceMenu() }
        newRow.toolTip = "New workspace in a project"

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = content
        content.identifier = NSUserInterfaceItemIdentifier(SidebarID.list)
        content.setAccessibilityLabel("Workspaces")
        content.onLeave = { [weak self] in self?.leave() }
        content.addSubview(slab)
        [searchRow, homeRow, needsYouRow, newRow, scroll, footer].forEach(addSubview)
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SidebarView is made in code")
    }

    // MARK: What it shows

    /// The organization of the selected workspace, else the first one with a project, else the first: the footer
    /// names it, and New workspace lists its projects.
    var organization: OrganizationSection? {
        sections.first { section in section.projects.contains { project in project.rows.contains { $0.id == selectedWorkspaceID } } }
            ?? sections.first { !$0.projects.isEmpty } ?? sections.first
    }

    /// The views are made again at the next layout.
    private func invalidate() {
        needsRebuild = true
        needsLayout = true
    }

    /// The colors of the theme in front, after the window changed it.
    func applyColors() {
        layer?.backgroundColor = SidebarColors.frame.cgColor
        for part in [searchRow, homeRow, needsYouRow, newRow, footer] as [SidebarButton] {
            part.changed(animated: false)
        }
        slab.applyColors()
        invalidate()
    }

    // MARK: Home (CONTRACTS-22.md 6.1)

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: HomeEvents.didChange, object: nil)
        guard let window else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(homeChanged(_:)), name: HomeEvents.didChange, object: window)
    }

    /// Home on lights its row, and draws the selected workspace lighter: its tabs are still the ones open.
    @objc private func homeChanged(_ note: Notification) {
        guard let on = note.userInfo?[HomeEvents.onKey] as? Bool, on != isHomeOn else { return }
        isHomeOn = on
        homeRow.isActive = on
        invalidate()
    }

    /// Asks the window, through the responder chain: nothing happens while nobody answers.
    private func ask(_ action: Selector) {
        tryToPerform(action, with: self)
    }

    /// Leaves Home before a workspace or the search shows (CONTRACTS-22.md 5.1).
    func leaveHome() {
        ask(#selector(HomeActions.leaveHome(_:)))
    }

    /// The search row: Home goes, and the tab Search comes forward.
    private func search() {
        leaveHome()
        (window?.windowController as? DockWindowController)?.showSearch()
    }

    // MARK: New workspace

    /// The menu of New workspace: the git projects of `organization`, each with its icon, then "Add a project…".
    /// A pick sends what the old list's "+" and "Add a project" send.
    func newWorkspaceMenu() -> NSMenu {
        let menu = NSMenu()
        for project in organization?.projects.filter(\.isGit) ?? [] {
            let item = NSMenuItem(title: project.name, action: #selector(pickProject(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = project.id
            item.image = ProjectIcon.of(projectID: project.id).image()
            item.identifier = NSUserInterfaceItemIdentifier(SidebarID.newWorkspaceItem(project.id))
            menu.addItem(item)
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        let add = NSMenuItem(title: "Add a project…", action: #selector(addProject(_:)), keyEquivalent: "")
        add.target = self
        add.identifier = NSUserInterfaceItemIdentifier(SidebarID.addProjectItem)
        menu.addItem(add)
        return menu
    }

    private func showNewWorkspaceMenu() {
        let menu = newWorkspaceMenu()
        shownMenu = menu
        menu.popUp(positioning: nil, at: NSPoint(x: M.rowPaddingX, y: newRow.bounds.height + 2), in: newRow)
        shownMenu = nil
    }

    @objc private func pickProject(_ item: NSMenuItem) {
        guard let projectID = item.representedObject as? String else { return }
        onAction?(.newWorkspace(projectID: projectID))
    }

    @objc private func addProject(_ item: NSMenuItem) {
        onAction?(.addProject)
    }

    /// A row's menu: the old list's items (part 8's), then "Project settings…", which the old list has on the
    /// project's heading.
    func menu(forRow item: SidebarRow) -> NSMenu {
        let menu = rowMenu?(item.row.id) ?? NSMenu()
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        let settings = NSMenuItem(title: "Project settings…", action: #selector(projectSettings(_:)), keyEquivalent: "")
        settings.target = self
        settings.representedObject = item.projectID
        settings.identifier = NSUserInterfaceItemIdentifier(SidebarID.projectSettingsItem)
        settings.isEnabled = true
        menu.addItem(settings)
        return menu
    }

    @objc private func projectSettings(_ item: NSMenuItem) {
        guard let projectID = item.representedObject as? String else { return }
        onAction?(.projectSettings(projectID: projectID))
    }

    // MARK: The list

    /// The list made again: the groups that have a row, each under its heading, its rows unless it is folded.
    private func rebuild() {
        for block in blocks {
            block.view.removeFromSuperview()
        }
        blocks = []
        let groups = SidebarGroup.rows(sections, progress: progress)
        let folds = SidebarFolds.current
        for group in SidebarGroup.allCases {
            let count = group == .archived ? archived.count : groups[group]?.count ?? 0
            guard count > 0 else { continue }
            let open = !folds.isFolded(group)
            let heading = SidebarHeading(group: group, count: count, open: open)
            heading.onClick = { [weak self] in self?.fold(group) }
            // On a heading the list's background leaves, as the web's `onPointerEnter={leave}`.
            heading.onHover = { [weak self] on in if on { self?.leave() } }
            add(heading, key: "g:" + group.rawValue, height: M.headingHeight, gap: blocks.isEmpty ? 0 : M.groupGap)
            guard open else { continue }
            if group == .archived {
                for row in archived {
                    let view = SidebarArchivedRow(row: row, projectID: archivedProjects[row.id])
                    view.onRestore = { [weak self] in self?.onArchivedAction?(.restore(row.id)) }
                    view.onDelete = { [weak self] in self?.onArchivedAction?(.delete(row.id)) }
                    add(view, key: "a:" + row.id, height: SidebarArchivedRow.height(row), gap: M.rowGap)
                }
                continue
            }
            for item in groups[group] ?? [] {
                let id = item.row.id
                let moving = moveStates[id]
                let view = SidebarWorkspaceRow(
                    item: item, selected: id == selectedWorkspaceID, homeOn: isHomeOn,
                    mark: WorkspaceListView.mark(of: item.row, dot: agentDots[id], moving: moving == .moving), readOnly: moving != nil,
                    retrying: retrying.contains(id))
                view.onClick = { [weak self] in self?.pick(id) }
                view.onRetry = { [weak self] in self?.onAction?(.retry(workspaceID: id)) }
                view.onDiscard = { [weak self] in self?.onAction?(.discard(workspaceID: id)) }
                view.contextMenu = { [weak self] in self?.menu(forRow: item) }
                add(view, key: "r:" + id, height: SidebarWorkspaceRow.height(item.row), gap: M.rowGap)
            }
        }
        if let hoveredKey, !blocks.contains(where: { $0.key == hoveredKey }) { leave() }
    }

    private func add(_ view: SidebarButton, key: String, height: CGFloat, gap: CGFloat) {
        if !(view is SidebarHeading) {
            view.onHover = { [weak self, weak view] on in
                guard on, let self, let view else { return }
                self.hover(key, view: view)
            }
        }
        // Made again under the pointer: it keeps its hover, at once.
        if key == hoveredKey { view.setHovered(true, animated: false) }
        content.addSubview(view)
        blocks.append((view, key, height, gap))
    }

    /// A workspace picked: Home goes first, then the workspace shows (CONTRACTS-22.md 5.1).
    private func pick(_ workspaceID: String) {
        leaveHome()
        onAction?(.select(workspaceID: workspaceID))
    }

    private func fold(_ group: SidebarGroup) {
        SidebarFolds.current.toggle(group)
        invalidate()
    }

    /// The pointer came on a row: the list's one background slides there, or fades in there when it was off.
    private func hover(_ key: String, view: NSView) {
        hoveredKey = key
        slab.show(view.frame, moves: Motion.moves)
    }

    /// The pointer left the list, or came on a heading: the background fades out.
    private func leave() {
        hoveredKey = nil
        slab.hide(moves: Motion.moves)
    }

    /// The view of `key` in the list, for tests.
    func block(_ key: String) -> SidebarButton? {
        blocks.first { $0.key == key }?.view
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        if needsRebuild, !isHiddenOrHasHiddenAncestor {
            needsRebuild = false
            rebuild()
        }
        footer.name = organization?.name
        let inner = max(0, bounds.width - 2 * M.inset)
        var y = M.top
        searchRow.frame = NSRect(x: M.inset, y: y, width: inner, height: M.searchHeight)
        y += M.searchHeight + M.navTop
        for row in [homeRow, needsYouRow, newRow] {
            row.frame = NSRect(x: M.inset, y: y, width: inner, height: M.rowHeight)
            y += M.rowHeight + M.rowGap
        }
        y += M.listTop - M.rowGap
        footer.isHidden = footer.name == nil
        let footTop = footer.isHidden ? bounds.height : bounds.height - M.inset - M.footerHeight
        footer.frame = NSRect(x: M.inset, y: footTop, width: inner, height: M.footerHeight)
        scroll.frame = NSRect(x: 0, y: y, width: bounds.width, height: max(0, footTop - y))
        placeList()
    }

    /// The list's views from the top, `px-2`, and the background on the row under the pointer.
    private func placeList() {
        let width = scroll.contentSize.width
        var y: CGFloat = 0
        for block in blocks {
            y += block.gap
            block.view.frame = NSRect(x: M.inset, y: y, width: max(0, width - 2 * M.inset), height: block.height)
            y += block.height
        }
        content.frame = NSRect(x: 0, y: 0, width: width, height: max(y + M.listBottom, scroll.contentSize.height))
        slab.frame = content.bounds
        if let hoveredKey, let view = block(hoveredKey) { slab.place(view.frame) } else { slab.place() }
        content.layoutSubtreeIfNeeded()
        renamer.place(in: self)
    }

    /// CONTRACTS-2.md 6.7: the field over the name of `workspaceID`'s row, with `title` selected.
    func beginRename(_ workspaceID: String, title: String) {
        layoutSubtreeIfNeeded()
        renamer.begin(workspaceID, title: title, nameID: SidebarID.rowName(workspaceID), in: self)
    }
}

/// The list's content: it tells when the pointer leaves it (the web's `onPointerLeave` on the `nav`).
@MainActor
final class SidebarListView: FlippedView {
    var onLeave: (() -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseExited(with event: NSEvent) {
        onLeave?()
    }
}

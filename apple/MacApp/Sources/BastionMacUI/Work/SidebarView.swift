import AppKit
import BastionKit

// Part 22, card A2205 (CONTRACTS-22.md 5). The web's Sidebar (`testing-ui/app/variants/v11-sidebar.tsx`,
// `design/reference/part21/web-workspace.png`) in the dock's tab while the layout is Notion: the search, Home and
// Needs you, New workspace, then every workspace of the host picked by status, with its project's icon, the
// agent's state on the icon's corner (no count of lines: the owner's ask, 5 Dec 2026), and the footer with the organization and the
// 5-hour window. It changes nothing itself: a row sends the old list's `WorkspaceListAction`s, Home and Needs you
// ask the window through the responder chain (`HomeActions`), and the window says when Home is on
// (`HomeEvents.didChange`). Part 30, card A3001: the row "Chief" between Home and Needs you asks for Chief's place
// the same way (`ChiefActions`, `ChiefEvents.didChange`), and a workspace where Chief drafts or steers ends its row
// with Chief's mark.

/// The identifiers of the Sidebar's views, for tests.
enum SidebarID {
    static let view = "sidebar"
    static let search = "sidebar.search"
    static let home = "sidebar.home"
    static let needsYou = "sidebar.needsYou"
    static let needsYouCount = "sidebar.needsYouCount"
    static let newWorkspace = "sidebar.newWorkspace"
    static let list = "sidebar.list"
    static func group(_ id: String) -> String { "sidebar.group.\(id)" }
    static func groupCount(_ id: String) -> String { "sidebar.groupCount.\(id)" }
    static func row(_ workspaceID: String) -> String { "sidebar.row.\(workspaceID)" }
    static func rowIcon(_ workspaceID: String) -> String { "sidebar.rowIcon.\(workspaceID)" }
    static func rowName(_ workspaceID: String) -> String { "sidebar.rowName.\(workspaceID)" }
    static func rowDetail(_ workspaceID: String) -> String { "sidebar.rowDetail.\(workspaceID)" }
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
    /// Part 30, card A3001 (CONTRACTS-30.md 10.2 rule 1). The count of Chief's row: the open items and the drafts of
    /// Chief on the host of the list (`ChiefState.count`); 0 shows no pill.
    var chiefCount = 0 {
        didSet { chiefRow.count = chiefCount }
    }
    /// Card A3001. A thread of Chief works: the mark of its row twinkles.
    var chiefWorking = false {
        didSet {
            chiefMark.working = chiefWorking
            chiefRow.spokenState = chiefWorking ? "working" : nil
        }
    }
    /// Card A3001 (10.2 rule 4). The level of each workspace where Chief drafts or steers: the mark at the end of
    /// its row.
    var levels: [String: BNWorkspaceLevel] = [:] {
        didSet { if levels != oldValue { invalidate() } }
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
    /// Part 30, card A3001. True while the window shows Chief's place (`ChiefEvents.didChange`).
    private(set) var isChiefOn = false

    let searchRow = SidebarSearchRow()
    let homeRow = SidebarNavRow(symbol: "house", title: "Home", id: SidebarID.home)
    /// Part 30, card A3001 (CONTRACTS-30.md 10.2 rule 1): "Chief" with its mark, between Home and Needs you.
    let chiefMark: ChiefMarkView
    let chiefRow: SidebarNavRow
    let needsYouRow = SidebarNavRow(symbol: "tray", title: "Needs you", id: SidebarID.needsYou, countID: SidebarID.needsYouCount)
    let newRow = SidebarNavRow(symbol: "plus", title: "New workspace", id: SidebarID.newWorkspace)
    let footer = SidebarFooter()
    private let scroll = NSScrollView()
    private let content = SidebarListView()
    /// The views of the list from the top, with their key (to keep the hover across a build), height and gap above.
    private var blocks: [(view: SidebarButton, key: String, height: CGFloat, gap: CGFloat)] = []
    private var needsRebuild = true
    /// The key of the row under the pointer, so a row made again under it keeps its hover.
    private(set) var hoveredKey: String?
    /// The menu of New workspace while it is open: a menu keeps its targets weakly.
    private var shownMenu: NSMenu?

    init() {
        let mark = ChiefMarkView(side: ChiefMetrics.rowGlyph)
        mark.identifier = NSUserInterfaceItemIdentifier(ChiefID.rowGlyph)
        chiefMark = mark
        chiefRow = SidebarNavRow(glyph: mark, title: ChiefText.title, id: ChiefID.row, countID: ChiefID.rowCount)
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(SidebarID.view)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Sidebar")

        searchRow.onClick = { [weak self] in self?.search() }
        homeRow.onClick = { [weak self] in self?.ask(#selector(HomeActions.showHome(_:))) }
        chiefRow.onClick = { [weak self] in self?.ask(#selector(ChiefActions.showChief(_:))) }
        chiefRow.toolTip = ChiefText.rowTip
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
        content.onLeave = { [weak self] in self?.hover(nil) }
        [searchRow, homeRow, chiefRow, needsYouRow, newRow, scroll, footer].forEach(addSubview)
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
        for part in [searchRow, homeRow, chiefRow, needsYouRow, newRow, footer] as [SidebarButton] {
            part.changed(animated: false)
        }
        invalidate()
    }

    // MARK: Home (CONTRACTS-22.md 6.1)

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: HomeEvents.didChange, object: nil)
        NotificationCenter.default.removeObserver(self, name: ChiefEvents.didChange, object: nil)
        guard let window else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(homeChanged(_:)), name: HomeEvents.didChange, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(chiefChanged(_:)), name: ChiefEvents.didChange, object: window)
    }

    /// Home on lights its row, and draws the selected workspace lighter: its tabs are still the ones open.
    @objc private func homeChanged(_ note: Notification) {
        guard let on = note.userInfo?[HomeEvents.onKey] as? Bool, on != isHomeOn else { return }
        isHomeOn = on
        homeRow.isActive = on
        invalidate()
    }

    /// Part 30, card A3001. Chief's place lights its row as Home does, and draws the selected workspace lighter:
    /// Chief's workspace is in front of it, and it comes back when the place goes.
    @objc private func chiefChanged(_ note: Notification) {
        guard let on = note.userInfo?[ChiefEvents.onKey] as? Bool, on != isChiefOn else { return }
        isChiefOn = on
        chiefRow.isActive = on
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
        let archive = NSMenuItem(title: "Archive Workspace…", action: #selector(archiveWorkspace(_:)), keyEquivalent: "")
        archive.target = self
        archive.representedObject = item.row.id
        menu.addItem(archive)
        return menu
    }

    /// Right click on a group heading: how the rows are ordered. One choice for every group.
    private func sortMenu() -> NSMenu {
        let menu = NSMenu()
        let header = NSMenuItem(title: "Sort by", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for sort in SidebarSort.allCases {
            let item = NSMenuItem(title: sort.title, action: #selector(chooseSort(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = sort.rawValue
            item.state = sort == SidebarFolds.current.sort ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    @objc private func chooseSort(_ item: NSMenuItem) {
        guard let sort = (item.representedObject as? String).flatMap(SidebarSort.init) else { return }
        SidebarFolds.current.sort = sort
        invalidate()
    }

    @objc private func archiveWorkspace(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        onAction?(.archive(workspaceID: id))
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
            heading.contextMenu = { [weak self] in self?.sortMenu() }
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
            for item in folds.sort.apply(groups[group] ?? []) {
                let id = item.row.id
                let moving = moveStates[id]
                let view = SidebarWorkspaceRow(
                    item: item, selected: id == selectedWorkspaceID, homeOn: isHomeOn || isChiefOn,
                    mark: WorkspaceListView.mark(of: item.row, dot: agentDots[id], moving: moving == .moving), readOnly: moving != nil,
                    retrying: retrying.contains(id), level: levels[id])
                view.onClick = { [weak self] in self?.pick(id) }
                view.onRetry = { [weak self] in self?.onAction?(.retry(workspaceID: id)) }
                view.onDiscard = { [weak self] in self?.onAction?(.discard(workspaceID: id)) }
                view.contextMenu = { [weak self] in self?.menu(forRow: item) }
                add(view, key: "r:" + id, height: SidebarWorkspaceRow.height(item.row), gap: M.rowGap)
            }
        }
        if let hoveredKey, !blocks.contains(where: { $0.key == hoveredKey }) { self.hoveredKey = nil }
    }

    private func add(_ view: SidebarButton, key: String, height: CGFloat, gap: CGFloat) {
        if !(view is SidebarHeading) {
            view.onHover = { [weak self] on in
                guard let self else { return }
                if on { self.hover(key) } else if self.hoveredKey == key { self.hoveredKey = nil }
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

    /// The row of `key` takes the hover, or none. A row made again under a still pointer gets no exit from AppKit,
    /// so the last one is let go here.
    private func hover(_ key: String?) {
        if let old = hoveredKey, old != key { block(old)?.setHovered(false, animated: false) }
        hoveredKey = key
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
        for row in [homeRow, chiefRow, needsYouRow, newRow] {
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

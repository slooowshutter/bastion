import AppKit
import BastionKit

// Part 22, card A2205 (CONTRACTS-22.md 5). The web's Sidebar (`testing-ui/app/variants/v11-sidebar.tsx`,
// `design/reference/part21/web-workspace.png`) in the dock's tab while the layout is Notion: the search, Home and
// Needs you, New workspace, then every workspace of the host picked by status, with its project's icon, the
// agent's state on the icon's corner (line counts in My groups only), and the footer with the organization and the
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
    static let manageProjects = "sidebar.manageProjects"
    static let list = "sidebar.list"
    static func group(_ id: String) -> String { "sidebar.group.\(id)" }
    static func groupCount(_ id: String) -> String { "sidebar.groupCount.\(id)" }
    static func row(_ workspaceID: String) -> String { "sidebar.row.\(workspaceID)" }
    static func conversations(_ workspaceID: String) -> String { "sidebar.conversations.\(workspaceID)" }
    static func chat(_ workspaceID: String, _ chatID: String) -> String { "sidebar.chat.\(workspaceID).\(chatID)" }
    static func project(_ projectID: String) -> String { "p:" + projectID }
    static func rowIcon(_ workspaceID: String) -> String { "sidebar.rowIcon.\(workspaceID)" }
    static func rowName(_ workspaceID: String) -> String { "sidebar.rowName.\(workspaceID)" }
    static func rowDetail(_ workspaceID: String) -> String { "sidebar.rowDetail.\(workspaceID)" }
    static func rowAdded(_ workspaceID: String) -> String { "sidebar.rowAdded.\(workspaceID)" }
    static func rowRemoved(_ workspaceID: String) -> String { "sidebar.rowRemoved.\(workspaceID)" }
    static func rowReview(_ workspaceID: String) -> String { "sidebar.rowReview.\(workspaceID)" }
    static func rowRetrying(_ workspaceID: String) -> String { "sidebar.rowRetrying.\(workspaceID)" }
    static func rowArchive(_ workspaceID: String) -> String { "sidebar.rowArchive.\(workspaceID)" }
    static func projectFace(_ projectID: String) -> String { "sidebar.projectFace.\(projectID)" }
    static func retry(_ workspaceID: String) -> String { "sidebar.retry.\(workspaceID)" }
    static func discard(_ workspaceID: String) -> String { "sidebar.discard.\(workspaceID)" }
    static func archived(_ workspaceID: String) -> String { "sidebar.archived.\(workspaceID)" }
    static func archivedName(_ workspaceID: String) -> String { "sidebar.archivedName.\(workspaceID)" }
    static func archivedMeta(_ workspaceID: String) -> String { "sidebar.archivedMeta.\(workspaceID)" }
    static func restore(_ workspaceID: String) -> String { "sidebar.restore.\(workspaceID)" }
    static func delete(_ workspaceID: String) -> String { "sidebar.delete.\(workspaceID)" }
    static let footer = "sidebar.footer"
    static let footerProject = "sidebar.footerProject"
    static let footerName = "sidebar.footerName"
    static let footerUsage = "sidebar.footerUsage"
    static let accountUsage = "sidebar.accountUsage"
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
    var groupLook: SidebarGroupLook?
    var hostID: String? {
        didSet {
            guard hostID != oldValue else { return }
            workspaceVisit += 1
            groupLook?.dismiss()
            projectFaces.removeAll()
            projectID = nil
            groupUndo.clear()
            foldedGroups.removeAll()
            expandedChats.removeAll()
            pinsFolded = false
            pinnedProjects = [:]
            createdWorkspaceID = nil
            revealingCreation = nil
            createdGroupID = nil
            creatingGroupID = nil
            progress = [:]
            ownerForm = nil
            ownerError = nil
            invalidate()
        }
    }

    /// Only the Sidebar's list is filtered. The host's workspace selection stays as it was.
    var onProjectChange: (() -> Void)?
    weak var agents: AgentsLink?
    var projectFaces: [String: ProjectFace] = [:] {
        didSet { if projectFaces != oldValue { needsLayout = true } }
    }

    var agentProject: AgentsProject.ID? {
        guard let hostID, !hostID.isEmpty, let projectID else { return nil }
        return AgentsProject.ID(hostID: hostID, projectID: projectID)
    }

    private func syncAgents(explicit: Bool) {
        if let model = (window?.windowController as? DockWindowController)?.dashboard?.model {
            guard model.needsYou.sidebar() === self else { return }
            agents = AgentsLink.of(model)
        }
        agents?.sidebarChanged(self, explicit: explicit)
    }

    var onManageProjects: (() -> Void)?
    private(set) var projectID: String? {
        didSet {
            guard projectID != oldValue else { return }
            workspaceVisit += 1
            groupLook?.dismiss()
            if ownerForm?.creationSource != nil { ownerForm = nil }
            createdGroupID = nil
            creatingGroupID = nil
            invalidate()
            (superview as? WorkPanelView)?.refreshUsageWarning()
            onProjectChange?()
            if projectID == nil { syncAgents(explicit: false) }
            if let model = (window?.windowController as? DockWindowController)?.dashboard?.model, model.page == .overview {
                model.objectWillChange.send()
            }
        }
    }

    var owner = SidebarOwnerGroups() {
        didSet {
            guard owner != oldValue else { return }
            groupLook?.refresh()
            if let source = ownerForm?.creationSource, !source.permitsCreation(now: owner, projectID: projectID) {
                ownerForm = nil
                ownerError = "Groups or workspace changed. Open the menu again."
            } else if ownerForm?.rename != nil, owner.groups != oldValue.groups || owner.hostID != oldValue.hostID {
                ownerForm = nil
                ownerError = "Groups changed. Open the menu again."
            }
            if let id = creatingGroupID, oldValue.groups.contains(where: { $0.groupID == id }),
               !owner.groups.contains(where: { $0.groupID == id }) { creatingGroupID = nil }
            foldedGroups.formIntersection(owner.groups.map(\.groupID) + [""])
            invalidate()
        }
    }
    private var foldedGroups = Set<String>()
    /// The quiet design: the projects the owner folded.
    private var foldedProjects = Set<String>()
    private var expandedChats = Set<String>()
    var creatingGroupID: String?
    var createdGroupID: String? {
        didSet {
            revealGroup = createdGroupID != nil
            needsLayout = true
        }
    }
    private var revealGroup = false

    func foldOwner(_ id: String) {
        guard byOwner, ownerForm == nil, !ownerBusy else { return }
        if !foldedGroups.insert(id).inserted { foldedGroups.remove(id) }
        invalidate()
    }

    var byOwner = false {
        didSet {
            guard byOwner != oldValue else { return }
            workspaceVisit += 1
            groupLook?.dismiss()
            ownerForm = nil
            ownerError = nil
            createdGroupID = nil
            creatingGroupID = nil
            if !byOwner { groupUndo.clear() }
            onGrouping?(byOwner)
            invalidate()
        }
    }
    var onGrouping: ((Bool) -> Void)?
    var onOwnerChange: ((SidebarOwnerGroups, BNCommand.OneOf_Body) -> Void)?
    var workspacePress: SidebarWorkspacePress? {
        didSet {
            if workspacePress == nil {
                content.dropFrame = nil
                content.insertion = nil
                needsLayout = true
            }
        }
    }
    var ownerBusy = false {
        didSet {
            if ownerBusy {
                cancelWorkspacePress()
                if ownerForm?.rename != nil { ownerForm = nil }
            }
            if ownerBusy != oldValue {
                groupLook?.refresh()
                needsLayout = true
            }
        }
    }
    var ownerForm: SidebarOwnerForm? {
        didSet {
            if ownerForm != nil {
                groupLook?.dismiss()
                cancelWorkspacePress()
            }
            oldValue?.rename?.detach()
            oldValue?.removeFromSuperview()
            if let ownerForm {
                if ownerForm.rename != nil { content.addSubview(ownerForm) }
                else { addSubview(ownerForm) }
            }
            needsLayout = true
        }
    }
    var ownerError: String? {
        didSet {
            if ownerError != oldValue { groupLook?.refresh() }
            ownerMessage.stringValue = ownerError ?? ""
            ownerMessage.toolTip = ownerError
            ownerMessage.isHidden = ownerError == nil
            needsLayout = true
        }
    }
    let groupUndo = SidebarGroupUndoView()
    let archiveUndo = SidebarUndoBar(title: "sidebar.archive.title", detail: "sidebar.archive.detail", action: "sidebar.archive.undo")
    private let grouping = SidebarOwnerHeading()
    private let ownerMessage = shellLabel("", font: SidebarColors.font(M.headingSize), color: SidebarColors.red)

    /// The workspaces of the host picked, as the old list has them, and the one selected.
    var sections: [OrganizationSection] = [] {
        didSet {
            guard sections != oldValue || faces != shownFaces else { return }
            if !sections.elementsEqual(oldValue, by: { current, previous in
                current.id == previous.id && current.name == previous.name &&
                    current.projects.elementsEqual(previous.projects) {
                        $0.id == $1.id && $0.name == $1.name && $0.isGit == $1.isGit
                    }
            }) { projectMenuVisit += 1 }
            if let id = projectID, !hasUniqueProject(id) { projectID = nil }
            invalidate()
        }
    }
    /// The command's reply and the host snapshot can arrive in either order.
    var createdWorkspaceID: String? {
        didSet { needsLayout = true }
    }
    private var revealingCreation: String?

    /// Show the new row without changing a saved fold. The host can publish it after the command returns.
    func showCreated(_ id: String, groupID: String = "") {
        createdWorkspaceID = id
        revealingCreation = id
        if byOwner { foldedGroups.remove(groupID) }
        invalidate()
    }

    var selectedWorkspaceID: String? {
        didSet {
            guard selectedWorkspaceID != oldValue else { return }
            workspaceVisit += 1
            if let revealingCreation, revealingCreation != selectedWorkspaceID {
                self.revealingCreation = nil
                invalidate()
            }
            if selectedWorkspaceID != createdWorkspaceID {
                createdWorkspaceID = nil
                if let selectedWorkspaceID { reveal(selectedWorkspaceID) }
            }
            updateSelection()
        }
    }
    /// The progress of the workspaces that show a stage (`WorkspaceStages.shown`): their group and their lines.
    var progress: [String: BNWorkspaceProgress] = [:] {
        didSet { if progress != oldValue { invalidate() } }
    }
    var pinnedProjects: [String: String] = [:] {
        didSet { if pinnedProjects != oldValue { invalidate() } }
    }
    private var pinsFolded = false
    /// The state of the agents of each workspace, the old list's marks.
    var agentDots: [String: AgentDot] = [:] {
        didSet { if agentDots != oldValue { invalidate() } }
    }
    /// The quiet design: the chats of each workspace, in the order of their tabs, and the one the workspace in front
    /// shows. A click on a chat calls `onChat` before the workspace is picked.
    var chats: [String: [SidebarChat]] = [:] {
        didSet {
            guard chats != oldValue else { return }
            expandedChats.formIntersection(chats.keys)
            invalidate()
        }
    }
    var shownChatID: String? {
        didSet { if shownChatID != oldValue { updateSelection() } }
    }
    var onChat: ((_ workspaceID: String, _ chatID: String) -> Void)?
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
    /// What opens the archive of a workspace. `nil`: it cannot be archived now, and its row shows no box.
    var archive: ((String) -> (@MainActor () -> Void)?)? {
        didSet { invalidate() }
    }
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
    /// The quiet design: Home's other pages, in a menu.
    let moreRow = SidebarNavRow(symbol: "ellipsis", title: "More", id: "sidebar.more")
    /// The page of Home in front, as its page says it.
    private var homeWord = DashboardPageFocus.page(.overview)
    let footer = SidebarFooter()
    private let scroll = NSScrollView()
    private let content = SidebarListView()
    private var dropSections: [String: CGRect] = [:]
    /// The views of the list from the top, with their key (to keep the hover across a build), height and gap above.
    private var blocks: [(view: SidebarButton, key: String, height: CGFloat, gap: CGFloat)] = []
    private var needsRebuild = true
    /// The faces of the projects as the rows were made.
    private var shownFaces: [String: ProjectFace] = [:]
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
        moreRow.onClick = { [weak self] in self.map { _ = $0.tryToPerform(#selector(HomePageActions.showHomePages(_:)), with: $0.moreRow) } }
        moreRow.toolTip = "Agents, Projects, Machines and the other pages"
        moreRow.isHidden = !Quiet.on
        newRow.toolTip = "New workspace in a project"
        footer.onClick = { [weak self] in self?.showProjectMenu() }
        grouping.contextMenu = { [weak self] in self?.groupingMenu() }
        ownerMessage.identifier = NSUserInterfaceItemIdentifier("sidebar.owner.error")
        ownerMessage.isHidden = true

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = content
        content.identifier = NSUserInterfaceItemIdentifier(SidebarID.list)
        content.setAccessibilityLabel("Workspaces")
        content.onLeave = { [weak self] in self?.hover(nil) }
        [searchRow, homeRow, chiefRow, needsYouRow, moreRow, newRow, grouping, ownerMessage, scroll, groupUndo, archiveUndo, footer].forEach(addSubview)
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SidebarView is made in code")
    }

    // MARK: What it shows

    /// The footer names the filtered project's organization. In All, follow the selected workspace as before.
    var organization: OrganizationSection? {
        if let projectID { return sections.first { $0.projects.contains { $0.id == projectID } } }
        return sections.first { section in section.projects.contains { project in project.rows.contains { $0.id == selectedWorkspaceID } } }
            ?? sections.first { !$0.projects.isEmpty } ?? sections.first
    }

    private var project: ProjectSection? {
        guard let projectID else { return nil }
        return organization?.projects.first { $0.id == projectID }
    }

    private func reveal(_ workspaceID: String) {
        if let project, !project.rows.contains(where: { $0.id == workspaceID }) {
            projectID = nil
        }
    }

    /// The faces of the projects of the list and of the archived rows, now.
    private var faces: [String: ProjectFace] {
        var faces: [String: ProjectFace] = [:]
        for id in sections.flatMap(\.projects).map(\.id) + archivedProjects.values {
            faces[id] = ProjectFaces.face(of: id)
        }
        return faces
    }

    /// Selection alone changes neither the order of the rows nor their controls.
    private func updateSelection() {
        guard !needsRebuild else { return }
        let covered = isHomeOn || isChiefOn
        for block in blocks {
            if let row = block.view as? SidebarWorkspaceRow {
                row.updateSelection(selected: row.item.row.id == selectedWorkspaceID, homeOn: covered)
            } else if let chat = block.view as? SidebarChatRow {
                chat.lit = !covered && chat.workspaceID == selectedWorkspaceID && chat.chatID == shownChatID
            }
        }
        needsLayout = true
    }

    /// The views are made again at the next layout.
    private func invalidate() {
        if let workspacePress, !canContinue(workspacePress) { cancelWorkspacePress() }
        needsRebuild = true
        needsLayout = true
    }

    /// The colors of the theme in front, after the window changed it.
    func applyColors() {
        layer?.backgroundColor = SidebarColors.frame.cgColor
        ownerMessage.textColor = SidebarColors.red
        for part in [searchRow, homeRow, chiefRow, needsYouRow, moreRow, newRow, grouping, footer] as [SidebarButton] {
            part.changed(animated: false)
        }
        invalidate()
    }

    // MARK: Home (CONTRACTS-22.md 6.1)

    @objc private func closeOwnerRename(_ note: Notification) {
        creatingGroupID = nil
        if ownerForm?.rename != nil { ownerForm = nil }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        cancelWorkspacePress()
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: HomeEvents.didChange, object: nil)
        NotificationCenter.default.removeObserver(self, name: ChiefEvents.didChange, object: nil)
        NotificationCenter.default.removeObserver(self, name: HomeEvents.pageDidChange, object: nil)
        guard let window else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(homePageChanged(_:)), name: HomeEvents.pageDidChange, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(closeOwnerRename(_:)), name: NSWindow.willCloseNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(cancelWorkspacePress(_:)), name: NSWindow.didResignKeyNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(homeChanged(_:)), name: HomeEvents.didChange, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(chiefChanged(_:)), name: ChiefEvents.didChange, object: window)
    }

    /// Home on lights its row, and draws the selected workspace lighter: its tabs are still the ones open.
    @objc private func homeChanged(_ note: Notification) {
        guard let on = note.userInfo?[HomeEvents.onKey] as? Bool, on != isHomeOn else { return }
        isHomeOn = on
        workspaceVisit += 1
        lightHome()
        updateSelection()
    }

    @objc private func homePageChanged(_ note: Notification) {
        guard let word = note.userInfo?[HomeEvents.pageKey] as? DashboardPageFocus else { return }
        homeWord = word
        lightHome()
    }

    /// Home's row is lit while Home is on. The quiet design has no row of pages, so there the row of the page in front
    /// is lit: Home on Overview, Needs you on its page, More on any other.
    private func lightHome() {
        let needs = Quiet.on && homeWord == .page(.needsYou)
        let more = Quiet.on && !needs && homeWord != .page(.overview)
        homeRow.isActive = isHomeOn && !needs && !more
        needsYouRow.isActive = isHomeOn && needs
        moreRow.isActive = isHomeOn && more
    }

    /// Part 30, card A3001. Chief's place lights its row as Home does, and draws the selected workspace lighter:
    /// Chief's workspace is in front of it, and it comes back when the place goes.
    @objc private func chiefChanged(_ note: Notification) {
        guard let on = note.userInfo?[ChiefEvents.onKey] as? Bool, on != isChiefOn else { return }
        isChiefOn = on
        workspaceVisit += 1
        chiefRow.isActive = on
        updateSelection()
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

    // MARK: Project switcher

    // Row progress can change while the menu is open. Replacing a project or its owner expires it.
    private var projectMenuVisit = 0
    var projectRecords: [String: SidebarProjectRecord] = [:] {
        didSet { if projectRecords != oldValue { projectMenuVisit += 1 } }
    }
    var projectIsCurrent: ((String?, Bool) -> Bool)?

    private struct ProjectChoice {
        let hostID: String?
        let projectID: String?
        let workspaceID: String?
        let visit: Int
        let menuVisit: Int
    }

    private func choice(_ id: String?, workspace: String? = nil) -> ProjectChoice {
        ProjectChoice(hostID: hostID, projectID: id, workspaceID: workspace, visit: workspaceVisit, menuVisit: projectMenuVisit)
    }

    private func currentChoice(_ item: NSMenuItem, filtering: Bool = false) -> ProjectChoice? {
        guard let choice = item.representedObject as? ProjectChoice, choice.hostID == hostID,
              choice.visit == workspaceVisit, choice.menuVisit == projectMenuVisit,
              projectIsCurrent?(choice.projectID, filtering) != false else { return nil }
        if let id = choice.projectID {
            guard hasUniqueProject(id), let owner = sections.first(where: { $0.projects.contains { $0.id == id } }),
                  sections.count(where: { $0.id == owner.id }) == 1 else { return nil }
            if let row = choice.workspaceID {
                guard owner.projects.first(where: { $0.id == id })?.rows.count(where: { $0.id == row }) == 1 else { return nil }
            }
        }
        return choice
    }

    func projectMenu() -> NSMenu {
        let menu = NSMenu()
        let archivedCounts = Dictionary(grouping: archived.compactMap { archivedProjects[$0.id] }, by: { $0 })
        let projects = sections.flatMap(\.projects)
        let total = projects.reduce(archived.count) { $0 + $1.rows.count }
        func add(_ name: String, count: Int, project: ProjectSection?) {
            let id = project?.id
            let item = NSMenuItem(title: "\(name) (\(count))", action: #selector(filterProject(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice(id)
            item.state = projectID == id ? .on : .off
            item.image = project.map { ProjectIconRender.image(of: switcherFace($0), side: M.glyph) }
                ?? NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
            menu.addItem(item)
        }
        add("All projects", count: total, project: nil)
        if !projects.isEmpty { menu.addItem(.separator()) }
        for section in sections {
            let names = Dictionary(grouping: section.projects, by: \.name)
            for project in section.projects {
                var name = project.name.isEmpty ? project.id : project.name
                if !project.name.isEmpty, names[project.name]?.count != 1 { name += " (\(project.id))" }
                let label = section.name.isEmpty ? name : "\(name) · \(section.name)"
                let count = project.rows.count + (archivedCounts[project.id]?.count ?? 0)
                add(label, count: count, project: project)
            }
        }
        let accounts = DockWorkShell.accountUsage(for: self)
        if !accounts.isEmpty {
            menu.addItem(.separator())
            menu.addItem(withTitle: "Accounts", action: nil, keyEquivalent: "").isEnabled = false
            let window = UsageSummary.label(of: UsageSummary.session)
            for title in accounts {
                let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
                item.identifier = NSUserInterfaceItemIdentifier(SidebarID.accountUsage)
                item.isEnabled = false
                item.toolTip = window
                item.setAccessibilityLabel("\(title), \(window)")
            }
        }
        if onManageProjects != nil {
            menu.addItem(.separator())
            let manage = menu.addItem(withTitle: "Manage projects", action: #selector(manageProjects(_:)), keyEquivalent: "")
            manage.target = self
            manage.representedObject = choice(projectID)
            manage.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
            manage.identifier = NSUserInterfaceItemIdentifier(SidebarID.manageProjects)
        }
        return menu
    }

    /// Do not move a project action under the pointer when the readings change.
    func checkAccountMenu() {
        guard let menu = shownMenu else { return }
        let displayed = menu.items.filter { $0.identifier?.rawValue == SidebarID.accountUsage }.map(\.title)
        if !displayed.isEmpty, displayed != DockWorkShell.accountUsage(for: self) { menu.cancelTracking() }
    }

    @objc private func manageProjects(_ item: NSMenuItem) {
        guard let choice = currentChoice(item), choice.projectID == projectID, !isHiddenOrHasHiddenAncestor else { return }
        onManageProjects?()
    }

    private func showProjectMenu() {
        let menu = projectMenu()
        shownMenu = menu
        menu.popUp(positioning: nil, at: NSPoint(x: M.rowPaddingX, y: -menu.size.height), in: footer)
        shownMenu = nil
    }

    @objc private func filterProject(_ item: NSMenuItem) {
        guard let choice = currentChoice(item, filtering: true) else { return }
        if choice.projectID == projectID { onProjectChange?() }
        filterProject(choice.projectID, on: choice.hostID)
    }

    func filterProject(_ id: String?, on host: String?) {
        guard host == hostID else { return }
        if let id, !hasUniqueProject(id) { return }
        projectID = id
        // Re-selecting a checkmarked item also ends an Agents-only override.
        syncAgents(explicit: true)
    }

    private func hasUniqueProject(_ id: String) -> Bool {
        !id.isEmpty && sections.flatMap(\.projects).count(where: { $0.id == id }) == 1
    }

    private func switcherFace(_ project: ProjectSection) -> ProjectFace {
        projectFaces[project.id] ?? ProjectFace.letter(of: project.name)
    }

    // MARK: New workspace

    /// A menu or a delayed reply expires even if the owner switches away and back.
    private(set) var workspaceVisit = 0
    var workspaceConnection: ObjectIdentifier? {
        didSet { if workspaceConnection != oldValue { workspaceVisit += 1 } }
    }
    var workspaceTarget: ((String) -> SidebarWorkspaceTarget?)?
    var addProjectTarget: (() -> SidebarProjectTarget?)?

    private final class NewWorkspaceMenu: NSMenu {
        var hostID: String?
        var organizationID: String?
        var visit = 0
        var targets: [String: SidebarWorkspaceTarget] = [:]
        var addition: SidebarProjectTarget?
    }

    private func offers(_ id: String, visit: Int, target: SidebarWorkspaceTarget?) -> Bool {
        guard !ownerBusy else { return false }
        guard visit == workspaceVisit, target == workspaceTarget?(id),
              newWorkspaceProjects.count(where: { $0.id == id }) == 1 else {
            ownerError = "The Mac, project or selection changed. Open New workspace again."
            return false
        }
        return true
    }

    var newWorkspaceProjects: [ProjectSection] {
        if let project { return project.isGit ? [project] : [] }
        return organization?.projects.filter(\.isGit) ?? []
    }

    /// The menu of New workspace: the git projects of `organization`, each with its face, then "Add a project…".
    /// A pick sends what the old list's "+" and "Add a project" send.
    func newWorkspaceMenu(in group: BNWorkspaceGroup? = nil) -> NSMenu {
        let menu = NewWorkspaceMenu()
        menu.hostID = hostID
        menu.organizationID = organization?.id
        menu.visit = workspaceVisit
        if let group {
            menu.autoenablesItems = false
            menu.title = "New workspace in " + group.name
            menu.addItem(withTitle: menu.title, action: nil, keyEquivalent: "").isEnabled = false
        }
        for project in newWorkspaceProjects {
            let item: NSMenuItem
            let target = workspaceTarget?(project.id)
            if let group {
                item = DockMenuAction.item(project.name) { [weak self, workspaceVisit, owner, id = project.id] in
                    guard let self, byOwner, owner.groups.contains(group),
                          offers(id, visit: workspaceVisit, target: target) else { return }
                    sendGroup(.createWorkspace(.with {
                        $0.projectID = id
                        $0.groupID = group.groupID
                    }), in: owner)
                }
                item.isEnabled = !ownerBusy && owner.groups.contains(group)
            } else {
                menu.targets[project.id] = target
                item = NSMenuItem(title: project.name, action: #selector(pickProject(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = project.id
            }
            item.image = ProjectIconRender.image(of: ProjectFaces.face(of: project.id) ?? ProjectFace.letter(of: project.name), side: M.glyph)
            item.identifier = NSUserInterfaceItemIdentifier(SidebarID.newWorkspaceItem(project.id))
            menu.addItem(item)
        }
        if group != nil {
            if newWorkspaceProjects.isEmpty {
                menu.addItem(withTitle: "No repositories", action: nil, keyEquivalent: "").isEnabled = false
            }
            return menu
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addition = addProjectTarget?()
        let add = NSMenuItem(title: "Add a project…", action: #selector(addProject(_:)), keyEquivalent: "")
        add.target = self
        add.representedObject = hostID
        add.identifier = NSUserInterfaceItemIdentifier(SidebarID.addProjectItem)
        menu.addItem(add)
        return menu
    }

    func showNewWorkspaceMenu(at screenPoint: NSPoint? = nil) {
        let menu = newWorkspaceMenu()
        shownMenu = menu
        if let screenPoint {
            menu.popUp(positioning: nil, at: screenPoint, in: nil)
        } else {
            menu.popUp(positioning: nil, at: NSPoint(x: M.rowPaddingX, y: newRow.bounds.height + 2), in: newRow)
        }
        shownMenu = nil
    }

    @objc private func pickProject(_ item: NSMenuItem) {
        guard let menu = item.menu as? NewWorkspaceMenu, menu.hostID == hostID,
              let projectID = item.representedObject as? String,
              offers(projectID, visit: menu.visit, target: menu.targets[projectID]) else { return }
        onAction?(.newWorkspace(projectID: projectID))
    }

    @objc private func addProject(_ item: NSMenuItem) {
        guard let menu = item.menu as? NewWorkspaceMenu, menu.visit == workspaceVisit,
              let hostID, !hostID.isEmpty, menu.hostID == hostID, item.representedObject as? String == hostID,
              menu.organizationID == organization?.id else { return }
        if let addProjectTarget {
            guard menu.addition == addProjectTarget() else {
                ownerError = "Check the Mac and organization, then open New workspace again."
                return
            }
        }
        onAction?(.addProject)
    }

    /// A row's menu: the old list's items (part 8's), its archive, then "Project settings…", which the old list has on
    /// the project's heading.
    func menu(forRow item: SidebarRow) -> NSMenu {
        let menu = rowMenu?(item.row.id) ?? NSMenu()
        // The menu of the workspace in front has its own (`WorkspaceMenuDetails`).
        if !menu.items.contains(where: { $0.title.hasPrefix("Archive") }), let archive = archive?(item.row.id) {
            let entry = DockMenuAction.item(ArchiveController.title) { archive() }
            entry.attributedTitle = NSAttributedString(string: entry.title, attributes: [.foregroundColor: SidebarColors.red])
            menu.addItem(entry)
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        addGroupMenu(to: menu, workspaceID: item.row.id, projectID: item.projectID)
        let settings = NSMenuItem(title: "Project settings…", action: #selector(projectSettings(_:)), keyEquivalent: "")
        settings.target = self
        settings.representedObject = choice(item.projectID, workspace: item.row.id)
        settings.identifier = NSUserInterfaceItemIdentifier(SidebarID.projectSettingsItem)
        settings.isEnabled = true
        menu.addItem(settings)
        return menu
    }

    @objc private func projectSettings(_ item: NSMenuItem) {
        guard let projectID = currentChoice(item)?.projectID else { return }
        onAction?(.projectSettings(projectID: projectID))
    }

    // MARK: The list

    /// The list made again: the groups that have a row, each under its heading, its rows unless it is folded.
    private func rebuild() {
        shownFaces = faces
        for block in blocks {
            block.view.removeFromSuperview()
        }
        blocks = []
        if let project, !archived.contains(where: { archivedProjects[$0.id] == project.id }),
           let link = emptyProjectLink(project) {
            add(link, key: "emptyProject", height: M.headingHeight * 2, gap: 0)
        }
        let entries = SidebarGroup.entries(sections, progress: progress, projectID: projectID)
        func pinned(_ item: SidebarRow) -> Bool { pinnedProjects[item.row.id] == item.projectID }
        let pins = pinnedProjects.isEmpty ? [] : entries.filter { pinned($0) }
        if !pins.isEmpty {
            let heading = SidebarHeading(key: "pinned", title: "Pinned", count: pins.count, open: !pinsFolded)
            heading.onClick = { [weak self] in
                self?.pinsFolded.toggle()
                self?.invalidate()
            }
            add(heading, key: "g:pinned", height: M.headingHeight, gap: 0)
            if !pinsFolded {
                for item in pins {
                    let groupID = owner.members[item.row.id]?.groupID
                    let name = owner.groups.first { $0.groupID == groupID }?.name ?? "No group"
                    addRow(item, group: byOwner ? name : nil)
                }
            }
        }
        let rows = pins.isEmpty ? entries : entries.filter { !pinned($0) }
        if byOwner {
            let buckets = Dictionary(grouping: rows) { owner.members[$0.row.id]?.groupID ?? "" }
            func addGroup(_ group: BNWorkspaceGroup?) {
                let id = group?.groupID ?? ""
                let items = buckets[id] ?? []
                let open = !foldedGroups.contains(id)
                let header = ownerHeading(group, count: items.count, open: open)
                add(header, key: "owner:" + id, height: header.height, gap: blocks.isEmpty ? 0 : M.groupGap)
                guard open else { return }
                let stages = Dictionary(grouping: items) { SidebarGroup.of($0.progress?.stage) }
                for stage in SidebarGroup.allCases {
                    for item in stages[stage] ?? [] { addRow(item, group: group?.name ?? "No group") }
                }
            }
            for group in owner.groups { addGroup(group) }
            let create = SidebarNavRow(symbol: "plus", title: "New group", id: "sidebar.group.new")
            create.onClick = { [weak self, owner, projectID] in
                guard let self, byOwner else { return }
                newOwnerGroup(in: owner, projectID: projectID)
            }
            add(create, key: "newGroup", height: M.rowHeight, gap: blocks.isEmpty ? 0 : M.rowGap)
            if buckets[""] != nil || !owner.groups.isEmpty { addGroup(nil) }
        }
        let byProject = Quiet.on && !byOwner
        if byProject { addProjects(rows) }
        let groups = byOwner ? [:] : Dictionary(grouping: rows) { SidebarGroup.of($0.progress?.stage) }
        let visibleArchive = archived.filter { projectID == nil || archivedProjects[$0.id] == projectID }
        let folds = SidebarFolds.current
        for group in SidebarGroup.allCases {
            let count = group == .archived ? visibleArchive.count : groups[group]?.count ?? 0
            guard count > 0, !byProject || group == .archived else { continue }
            let open = !folds.isFolded(group) || groups[group]?.contains(where: { $0.row.id == revealingCreation }) == true
            let heading = SidebarHeading(group: group, count: count, open: open)
            heading.onClick = { [weak self] in self?.fold(group) }
            add(heading, key: "g:" + group.rawValue, height: M.headingHeight, gap: blocks.isEmpty ? 0 : M.groupGap)
            guard open else { continue }
            if group == .archived {
                for row in visibleArchive {
                    let view = SidebarArchivedRow(row: row, projectID: archivedProjects[row.id])
                    view.onRestore = { [weak self] in self?.onArchivedAction?(.restore(row.id)) }
                    view.onDelete = { [weak self] in self?.onArchivedAction?(.delete(row.id)) }
                    view.contextMenu = { [weak self, hostID] in
                        guard let self, self.hostID == hostID else { return nil }
                        let menu = NSMenu()
                        self.addGroupMenu(to: menu, workspaceID: row.id, projectID: self.archivedProjects[row.id])
                        return menu.items.isEmpty ? nil : menu
                    }
                    add(view, key: "a:" + row.id, height: SidebarArchivedRow.height(row), gap: M.rowGap)
                }
                continue
            }
            for item in groups[group] ?? [] { addRow(item) }
        }
        if let hoveredKey, !blocks.contains(where: { $0.key == hoveredKey }) { self.hoveredKey = nil }
    }

    /// A project and each of its workspaces fold independently.
    private func addProjects(_ rows: [SidebarRow]) {
        let byProject = Dictionary(grouping: rows) { $0.projectID }
        for organization in sections {
            for project in organization.projects where projectID == nil || project.id == projectID {
                guard let items = byProject[project.id], !items.isEmpty else { continue }
                let key = SidebarID.project(project.id)
                // ponytail: a fold lasts until the app quits; save it beside `SidebarFolds` if that is missed.
                let open = !foldedProjects.contains(key) || items.contains { $0.row.id == revealingCreation }
                let title = project.name.isEmpty ? project.id : project.name
                let heading = SidebarHeading(key: key, title: title, count: items.count, open: open)
                heading.showFace(
                    ProjectFaces.face(of: project.id) ?? ProjectFace.letter(of: project.name), id: SidebarID.projectFace(project.id))
                heading.onClick = { [weak self] in
                    guard let self else { return }
                    if !foldedProjects.insert(key).inserted { foldedProjects.remove(key) }
                    invalidate()
                }
                add(heading, key: "g:" + key, height: M.headingHeight, gap: blocks.isEmpty ? 0 : M.groupGap)
                guard open else { continue }
                for item in items { addRow(item) }
            }
        }
    }

    private func addRow(_ item: SidebarRow, group: String? = nil) {
        let id = item.row.id
        let moving = moveStates[id]
        let view = SidebarWorkspaceRow(
            item: item, selected: id == selectedWorkspaceID, homeOn: isHomeOn || isChiefOn,
            mark: WorkspaceListView.mark(of: item.row, dot: agentDots[id], moving: moving == .moving), readOnly: moving != nil,
            retrying: retrying.contains(id), level: levels[id], byOwner: byOwner)
        view.onClick = { [weak self] in self?.pick(id) }
        if let group {
            view.dragSidebar = self
            view.toolTip = [view.toolTip, group].compactMap { $0 }.joined(separator: " · ")
        }
        view.onRetry = { [weak self] in self?.onAction?(.retry(workspaceID: id)) }
        view.onDiscard = { [weak self] in self?.onAction?(.discard(workspaceID: id)) }
        view.contextMenu = { [weak self, hostID] in
            guard let self, self.hostID == hostID else { return nil }
            return self.menu(forRow: item)
        }
        if let open = archive?(id) { view.showArchive(open) }
        add(view, key: "r:" + id, height: SidebarWorkspaceRow.height(item.row), gap: M.rowGap)
        guard let conversations = chats[id], !conversations.isEmpty else { return }
        let expanded = expandedChats.contains(id)
        view.showDisclosure(expanded: expanded) { [weak self, weak view] in
            guard let self, view?.superview === content else { return }
            if !expandedChats.insert(id).inserted { expandedChats.remove(id) }
            invalidate()
        }
        guard expanded else { return }
        for chat in conversations {
            let lit = id == selectedWorkspaceID && chat.id == shownChatID && !(isHomeOn || isChiefOn)
            let row = SidebarChatRow(chat: chat, workspaceID: id, lit: lit)
            row.onClick = { [weak self, weak row] in
                guard let self, row?.superview === content else { return }
                pick(id, chat: chat.id)
            }
            add(row, key: "c:" + id + "/" + chat.id, height: SidebarChatRow.height, gap: M.rowGap)
        }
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

    /// A workspace picked: Home goes first, then the workspace shows (CONTRACTS-22.md 5.1), on `chat` when one was
    /// picked. The workspace in front picked again shows its chat again, whose tab can be closed or behind a file.
    private func pick(_ workspaceID: String, chat: String? = nil) {
        if let chat = chat ?? (workspaceID == selectedWorkspaceID && !isChiefOn ? shownChatID : nil) { onChat?(workspaceID, chat) }
        // Selecting replaces Chief in one draw. Leaving first would reopen the workspace behind it.
        if !isChiefOn { leaveHome() }
        onAction?(.select(workspaceID: workspaceID))
        // A pending or failed Chief setup has no workspace to replace.
        if isChiefOn { leaveHome() }
    }

    private func fold(_ group: SidebarGroup) {
        if let id = revealingCreation, SidebarGroup.of(progress[id]?.stage) == group {
            revealingCreation = nil
            if SidebarFolds.current.isFolded(group) { invalidate(); return }
        }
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
        // A live update to a mark or a count must not take away the view
        // AppKit is sending the drag to. Structural changes cancel the press.
        if needsRebuild, workspacePress == nil, !isHiddenOrHasHiddenAncestor {
            needsRebuild = false
            rebuild()
        }
        footer.name = organization?.name
        footer.project = project.map { $0.name.isEmpty ? $0.id : $0.name } ?? "All projects"
        footer.face = project.map { switcherFace($0) }
        let inner = max(0, bounds.width - 2 * M.inset)
        var y = M.top
        // The quiet design has the search in the top row.
        searchRow.isHidden = Quiet.on
        if !Quiet.on {
            searchRow.frame = NSRect(x: M.inset, y: y, width: inner, height: M.searchHeight)
            y += M.searchHeight + M.navTop
        }
        for row in Quiet.on ? [homeRow, chiefRow, needsYouRow, moreRow, newRow] : [homeRow, chiefRow, needsYouRow, newRow] {
            row.frame = NSRect(x: M.inset, y: y, width: inner, height: M.rowHeight)
            y += M.rowHeight + M.rowGap
        }
        y += M.listTop - M.rowGap
        grouping.showGrouping(byOwner: byOwner, busy: ownerBusy)
        grouping.frame = NSRect(x: M.inset, y: y, width: inner, height: M.headingHeight)
        y += M.headingHeight
        if let ownerForm, ownerForm.rename == nil {
            ownerForm.frame = NSRect(x: M.inset, y: y, width: inner, height: ownerForm.height)
            y += ownerForm.height
        }
        if !ownerMessage.isHidden {
            ownerMessage.frame = NSRect(x: M.inset, y: y, width: inner, height: fittedSize(ownerMessage).height)
            y += M.headingHeight
        }
        footer.isHidden = footer.name == nil
        let footTop = footer.isHidden ? bounds.height : bounds.height - M.inset - M.footerHeight
        // The quiet design keeps the end of the foot for the window's Settings button.
        footer.frame = NSRect(x: M.inset, y: footTop, width: max(0, inner - (Quiet.on ? Quiet.button + 4 : 0)), height: M.footerHeight)
        var listEnd = footTop - (Quiet.on && !footer.isHidden ? M.inset : 0)
        for bar in [archiveUndo, groupUndo] where !bar.isHidden {
            listEnd -= bar.height
            bar.frame = NSRect(x: M.inset, y: listEnd, width: inner, height: bar.height)
        }
        scroll.frame = NSRect(x: 0, y: y, width: bounds.width, height: max(0, listEnd - y))
        placeList()
    }

    /// The workspace that was archived last, while its archive can be undone. `nil`: the line goes.
    func showArchiveUndo(_ held: ArchiveController.Held?, onUndo: @escaping @MainActor () -> Void) {
        guard let held else { return archiveUndo.clear() }
        let name = "“\(held.name)”", running = held.runningChats
        archiveUndo.show(
            "Archived \(name)", detail: running == 0 ? "Restore it from Archived" : "Stops \(running) running chat\(running == 1 ? "" : "s")",
            label: "Undo the archive of \(name)", onUndo: onUndo)
    }

    /// The list's views from the top, `px-2`, and the background on the row under the pointer.
    private func placeList() {
        let width = scroll.contentSize.width
        var y: CGFloat = 0
        let dragging = workspacePress?.dragging == true
        let movingRow = dragging && workspacePress?.row is SidebarWorkspaceRow
        dropSections.removeAll(keepingCapacity: true)
        var group: String?
        for block in blocks {
            if let heading = block.view as? SidebarOwnerHeading {
                let naming = ownerForm?.renameID == heading.groupID
                heading.isHidden = heading.count == 0 && !movingRow && !naming && heading.groupID != createdGroupID
                    && (heading.groupID.isEmpty || projectID != nil)
                if heading.isHidden { continue }
                heading.showDropHint(movingRow)
                group = heading.groupID
            } else if !(block.view is SidebarWorkspaceRow) {
                group = nil
            }
            y += block.gap
            block.view.frame = NSRect(x: M.inset, y: y, width: max(0, width - 2 * M.inset), height: block.height)
            if block.key == "newGroup" {
                block.view.isEnabled = !ownerBusy && owner.hostID != nil
                block.view.isHidden = ownerForm?.creationSource != nil
                if block.view.isHidden { ownerForm?.frame = block.view.frame }
            }
            if let heading = block.view as? SidebarOwnerHeading, let form = ownerForm, heading.groupID == form.renameID {
                heading.isHidden = true
                heading.frame.size.height = M.headingHeight
                form.frame = heading.frame
            }
            if dragging, let group {
                dropSections[group] = (dropSections[group] ?? .null).union(block.view.frame)
            }
            y += block.height
        }
        content.frame = NSRect(x: 0, y: 0, width: width, height: max(y + M.listBottom, scroll.contentSize.height))
        content.layoutSubtreeIfNeeded()
        if revealGroup, let id = createdGroupID, let heading = block("owner:" + id) {
            revealGroup = false
            heading.scrollToVisible(heading.bounds)
        }
        if let id = createdWorkspaceID, id == selectedWorkspaceID, let row = block("r:" + id) {
            createdWorkspaceID = nil
            row.scrollToVisible(row.bounds)
        }
        renamer.place(in: self)
    }

    func previewDrop(_ press: SidebarWorkspacePress, event: NSEvent) -> BNCommand.OneOf_Body? {
        content.dropFrame = nil
        content.insertion = nil
        if event.type == .leftMouseDragged { content.autoscroll(with: event) }
        guard let window, event.window === window,
            let hit = window.contentView?.superview?.hitTest(event.locationInWindow), hit.isDescendant(of: content)
        else { return nil }
        if let row = hit as? SidebarWorkspaceRow {
            guard SidebarGroup.of(progress[row.item.row.id]?.stage) != .done else { return nil }
        } else if !(hit is SidebarOwnerHeading) && hit !== content {
            return nil
        }
        let point = content.convert(event.locationInWindow, from: nil)
        guard let (id, frame) = dropSections.first(where: { $0.value.contains(point) }) else { return nil }
        if let source = press.row as? SidebarOwnerHeading {
            let original = press.owner.groups.map(\.groupID)
            guard id != source.groupID else { return nil }
            var ids = original.filter { $0 != source.groupID }
            let after = !id.isEmpty && point.y > frame.minY + min(frame.height / 2, M.headingHeight)
            guard let index = id.isEmpty ? ids.endIndex : ids.firstIndex(of: id) else { return nil }
            ids.insert(source.groupID, at: after ? index + 1 : index)
            guard ids != original else { return nil }
            let top = after ? frame.maxY : frame.minY - M.insertionLine
            content.insertion = NSRect(x: frame.minX, y: max(0, top), width: frame.width, height: M.insertionLine)
            return .reorderWorkspaceGroups(.with { $0.groupIds = ids })
        }
        guard let row = press.row as? SidebarWorkspaceRow, press.owner.members[row.item.row.id]?.groupID != id else { return nil }
        content.dropFrame = frame
        return .setWorkspaceGroup(.with {
            $0.workspaceID = row.item.row.id
            $0.groupID = id
        })
    }

    /// CONTRACTS-2.md 6.7: the field over the name of `workspaceID`'s row, with `title` selected.
    func beginRename(_ workspaceID: String, title: String) {
        cancelWorkspacePress()
        reveal(workspaceID)
        layoutSubtreeIfNeeded()
        renamer.begin(workspaceID, title: title, nameID: SidebarID.rowName(workspaceID), in: self)
    }
}

/// The list's content: it tells when the pointer leaves it (the web's `onPointerLeave` on the `nav`).
@MainActor
final class SidebarListView: FlippedView {
    var onLeave: (() -> Void)?
    var insertion: NSRect? { didSet { if insertion != oldValue { needsDisplay = true } } }
    var dropFrame: NSRect? { didSet { if dropFrame != oldValue { needsDisplay = true } } }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if let insertion {
            Theme.style.accent.color().setFill()
            insertion.fill()
        }
        guard let dropFrame else { return }
        let radius = SidebarColors.corner(M.rowHeight)
        let rect = dropFrame.insetBy(dx: M.ring / 2, dy: M.ring / 2)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        Theme.style.accent.color(M.dropFill).setFill()
        path.fill()
        Theme.style.accent.color(M.dropRing).setStroke()
        path.lineWidth = M.ring
        path.stroke()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseExited(with event: NSEvent) {
        onLeave?()
    }
}

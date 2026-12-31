import AppKit
import BastionKit

// Card A11. The full list of workspaces by organization, project and status.
// ARCHITECTURE.md section 20, PLAN.md section 4 (part 2: "a sidebar shows all
// workspaces by status and by organization").

/// What a click in the list asks for. The view changes nothing itself.
public enum WorkspaceListAction: Equatable, Sendable {
    case select(workspaceID: String)
    case newWorkspace(projectID: String)
    case addProject
    case retry(workspaceID: String)
    case discard(workspaceID: String)
    case projectSettings(projectID: String)
    case organizationSettings(organizationID: String)
}

/// The identifiers of the views of the list, for tests.
public enum WorkID {
    public static let addProject = "work.addProject"
    public static func organization(_ id: String) -> String { "work.organization.\(id)" }
    public static func organizationSettings(_ id: String) -> String { "work.organizationSettings.\(id)" }
    public static func project(_ id: String) -> String { "work.project.\(id)" }
    public static func projectSettings(_ id: String) -> String { "work.projectSettings.\(id)" }
    public static func newWorkspace(_ projectID: String) -> String { "work.newWorkspace.\(projectID)" }
    /// Card A1704. The row "New workspace" under the heading of a git project with no workspace.
    public static func firstWorkspace(_ projectID: String) -> String { "work.firstWorkspace.\(projectID)" }
    public static func row(_ workspaceID: String) -> String { "work.row.\(workspaceID)" }
    public static func rowDetail(_ workspaceID: String) -> String { "work.rowDetail.\(workspaceID)" }
    public static func retry(_ workspaceID: String) -> String { "work.retry.\(workspaceID)" }
    public static func discard(_ workspaceID: String) -> String { "work.discard.\(workspaceID)" }
    /// Card A914, the web's look: the name of a row, the mark of its agent,
    /// the chip of its machine, and the footer with the organization.
    public static func rowName(_ workspaceID: String) -> String { "work.rowName.\(workspaceID)" }
    public static func mark(_ workspaceID: String) -> String { "work.mark.\(workspaceID)" }
    public static func rowMachine(_ workspaceID: String) -> String { "work.rowMachine.\(workspaceID)" }
    /// Card A1901. "retrying" of a row whose agent retries a request.
    public static func rowRetrying(_ workspaceID: String) -> String { "work.rowRetrying.\(workspaceID)" }
    public static let footer = "work.footer"
    public static let footerName = "work.footerName"
    /// Card A1704b. The line of a machine that does not answer at the top of
    /// the list, its text, its button "Connect again" and its "x".
    public static func unanswered(_ hostID: String) -> String { "work.unanswered.\(hostID)" }
    public static func unansweredText(_ hostID: String) -> String { "work.unansweredText.\(hostID)" }
    public static func connectAgain(_ hostID: String) -> String { "work.connectAgain.\(hostID)" }
    public static func unansweredClose(_ hostID: String) -> String { "work.unansweredClose.\(hostID)" }
}

/// The color of a workspace's status, as the header of a failed or setting
/// up workspace shows it (design 15's rail was made from it).
public enum RailBuilder {
    /// The color of a status, as "#rrggbb": `failed` is `Theme.Color.del`,
    /// `settingUp` is `Theme.Color.amber`, `ready` is `Theme.Color.add`,
    /// `other` is `Theme.Color.mute`.
    public static func colorHex(_ status: WorkspaceStatus) -> String {
        hex(color(for: status))
    }

    /// The theme color that stands for a status.
    private static func color(for status: WorkspaceStatus) -> NSColor {
        switch status {
        case .failed: Theme.Color.del
        case .settingUp: Theme.Color.amber
        case .ready: Theme.Color.add
        case .other: Theme.Color.mute
        }
    }

    /// The text "#rrggbb" of a color of `Theme`, so a status keeps the exact
    /// color of the theme instead of a second copy of it.
    private static func hex(_ color: NSColor) -> String {
        guard let srgb = color.usingColorSpace(.sRGB) else { return "#000000" }
        let red = Int((srgb.redComponent * 255).rounded())
        let green = Int((srgb.greenComponent * 255).rounded())
        let blue = Int((srgb.blueComponent * 255).rounded())
        return String(format: "#%02x%02x%02x", red, green, blue)
    }
}

/// The full list. A flipped view that scrolls when it is taller than its place.
@MainActor
public final class WorkspaceListView: NSView {
    private let scrollView = NSScrollView()
    private let content = FlippedView()
    private var blocks: [(view: NSView, height: CGFloat, gapBefore: CGFloat, inset: CGFloat)] = []

    /// What the list shows. Setting it draws the list again.
    public var sections: [OrganizationSection] {
        didSet { rebuild() }
    }

    public var selectedWorkspaceID: String? {
        didSet {
            guard selectedWorkspaceID != oldValue else { return }
            for case let row as ListRow in content.subviews {
                row.selected = row.workspaceID == selectedWorkspaceID
            }
        }
    }

    var pinnedProjects: [String: String] = [:] {
        didSet { if pinnedProjects != oldValue { rebuild() } }
    }

    public var onAction: ((WorkspaceListAction) -> Void)?

    /// Card A914. The state of the agents of each workspace, as design 15's
    /// rail shows it: the mark of its row in the web's look. A workspace
    /// that is not here has none, or the mark of its own state (setting up,
    /// failed).
    var agentDots: [String: AgentDot] = [:] {
        didSet { if agentDots != oldValue { rebuild() } }
    }

    /// Card A1901. The workspaces with a chat whose agent retries a request
    /// (CONTRACTS-3.md 5.11): their row keeps its mark, with a small
    /// "retrying" beside its name.
    var retrying: Set<String> = [] {
        didSet { if retrying != oldValue { rebuild() } }
    }

    /// Card A914. The machine of the list when it is not the usual one (the
    /// first host): each row then shows its short name, as the web's row
    /// on another machine. `nil`: none.
    var machine: HostChip? {
        didSet { if machine != oldValue { rebuild() } }
    }

    /// Card A919. The archived workspaces, the group "Archived" at the end
    /// of the list in the web's look, and what its buttons send.
    var archived: [ArchivedRow] = [] {
        didSet { if archived != oldValue { rebuild() } }
    }
    var onArchivedAction: ((ArchivedListAction) -> Void)?

    /// Card A926. The state of each workspace of the list that moves or
    /// moved (`MOVING`, `MOVED`): its row is read-only, its name in
    /// `faint`; one that moves has the turning arc in its mark's slot.
    var moveStates: [String: BNWorkspaceState] = [:] {
        didSet { if moveStates != oldValue { rebuild() } }
    }
    /// Card A926. The menu of a row, on its right click: part 8's items for
    /// its workspace. `nil`: none.
    var rowMenu: ((String) -> NSMenu?)?
    /// CONTRACTS-2.md 6.7: the field of a workspace renamed from its row.
    let renamer = WorkspaceRenamer()

    /// Card A1704b (CONTRACTS-17.md 4.3 rule 3). The notices of the machines
    /// that do not answer that no chat was in front to show (a first run):
    /// at the top of the list, above what scrolls, the line that shows above
    /// a chat's composer, with its button "Connect again" and its "x". The
    /// app takes one away when its machine answers.
    var unanswered: [UnansweredNotice] = [] {
        didSet { if unanswered != oldValue { showUnanswered() } }
    }
    /// "Connect again" of a line: its machine.
    var onConnectAgain: (@MainActor (String) -> Void)?
    /// The "x" of a line: its machine.
    var onCloseUnanswered: (@MainActor (String) -> Void)?
    private var unansweredLines: [UnansweredLine] = []

    /// Card A1711 (CONTRACTS-17.md 9.1). The progress of each workspace of
    /// the list that shows a stage (`WorkspaceStages.shown`): its row has the
    /// chip of its stage after its name, and its tooltip says what is next.
    /// A workspace that is not here has no chip.
    var progress: [String: BNWorkspaceProgress] = [:] {
        didSet { if progress != oldValue { rebuild() } }
    }
    /// Card A1711. The clock of the amber of an Idle row. A test gives its own.
    var now: @MainActor () -> Date = { Date() }
    /// The moment the next Idle row turns amber, when the list is drawn again.
    private(set) var lateAt: Date?
    private var lateTimer: Timer?

    /// Card A914. The groups folded by their heading, in the web's look:
    /// "o:" or "p:" and the ID of the organization or the project.
    private var folded: Set<String> = []
    /// Card A919. The group "Archived" is folded until its heading opens it.
    private var archivedOpen = false
    /// The heading or row under the pointer, so that it keeps its hover
    /// when the list is made again under it.
    private var hovered: String?

    public init(sections: [OrganizationSection], selectedWorkspaceID: String?) {
        self.sections = sections
        self.selectedWorkspaceID = selectedWorkspaceID
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.bg.cgColor

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.documentView = content
        addSubview(scrollView)

        rebuild()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("this view is made in code")
    }

    override public var isFlipped: Bool { true }

    /// Card A910. The colors of `Theme` again, after the dock's window
    /// changed its theme: the rows take theirs when they are made, so they
    /// are made again.
    func applyColors() {
        layer?.backgroundColor = Theme.Color.bg.cgColor
        for line in unansweredLines { line.applyColors() }
        rebuild()
    }

    override public func layout() {
        super.layout()
        // Card A1704b: the lines of the machines that do not answer stay at the top while the list scrolls.
        var below: CGFloat = 0
        for line in unansweredLines {
            let lineWidth = max(0, bounds.width - 2 * Theme.List.inset)
            line.frame = NSRect(x: Theme.List.inset, y: below + Theme.List.top, width: lineWidth, height: line.height(for: lineWidth))
            below = line.frame.maxY
        }
        scrollView.frame = NSRect(x: 0, y: below, width: bounds.width, height: max(0, bounds.height - below))
        let width = bounds.width
        content.frame = NSRect(x: 0, y: 0, width: width, height: max(contentHeight(), scrollView.frame.height))

        var y = Theme.List.top
        for block in blocks {
            y += block.gapBefore
            block.view.frame = NSRect(
                x: block.inset, y: y, width: max(0, width - 2 * block.inset), height: block.height)
            y += block.height
        }
        content.layoutSubtreeIfNeeded()
        renamer.place(in: self)
    }

    /// CONTRACTS-2.md 6.7: the field over the name of `workspaceID`'s row, with `title` selected.
    func beginRename(_ workspaceID: String, title: String) {
        layoutSubtreeIfNeeded()
        renamer.begin(workspaceID, title: title, nameID: WorkID.rowName(workspaceID), in: self)
    }

    // MARK: - Build

    private func rebuild() {
        for view in content.subviews {
            view.removeFromSuperview()
        }
        blocks = []
        rebuildWeb()
        scheduleLate()
        needsLayout = true
    }

    /// Card A1711. The rows again, at the clock's moment: an Idle row whose
    /// time came turns amber. The timer of `scheduleLate` calls it.
    func refreshStages() {
        rebuild()
    }

    /// Card A1711. An Idle row turns amber `IDLE_AMBER_AFTER` after its
    /// idle time began, with no event from the host: the list is drawn again
    /// then.
    private func scheduleLate() {
        lateTimer?.invalidate()
        lateTimer = nil
        lateAt = WorkspaceStages.nextLate(progress.values, now: now())
        guard let lateAt else { return }
        let timer = Timer(fire: lateAt, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshStages() }
        }
        RunLoop.main.add(timer, forMode: .common)
        lateTimer = timer
    }

    private func contentHeight() -> CGFloat {
        var height = Theme.List.top + Theme.List.bottom
        for block in blocks {
            height += block.gapBefore + block.height
        }
        return height
    }

    private func send(_ action: WorkspaceListAction) {
        onAction?(action)
    }

    /// Card A1704b. A line for each machine of `unanswered`, in its order:
    /// the same machines keep their lines, which take their new state.
    private func showUnanswered() {
        if unansweredLines.map(\.notice.hostID) == unanswered.map(\.hostID) {
            for (line, notice) in zip(unansweredLines, unanswered) { line.notice = notice }
        } else {
            for line in unansweredLines { line.removeFromSuperview() }
            unansweredLines = unanswered.map { notice in
                let line = UnansweredLine(notice: notice)
                line.onConnectAgain = { [weak self] hostID in self?.onConnectAgain?(hostID) }
                line.onClose = { [weak self] hostID in self?.onCloseUnanswered?(hostID) }
                addSubview(line)
                return line
            }
        }
        needsLayout = true
    }

    // MARK: - The web's look (card A914)

    /// The list as the web's `WorkspacesPanel`: by organization, then by
    /// project, each under a heading that folds it, the rows with the mark
    /// of their agent, and "Add a project" as a last quiet row. Every
    /// button sends what design 15's sends.
    private func rebuildWeb() {
        var gap: CGFloat = 0
        if !pinnedProjects.isEmpty {
            let pins = sections.flatMap(\.projects).flatMap { project in
                project.rows.filter { pinnedProjects[$0.id] == project.id }
            }
            if !pins.isEmpty {
                let open = !folded.contains("pinned")
                let heading = ListHeading(id: "work.pinned", name: "Pinned", count: pins.count, open: open, isProject: false)
                heading.onClick = { [weak self] in self?.fold("pinned") }
                addWeb(heading, key: "pinned", height: Theme.List.headingHeight, gap: gap)
                if open { addRows(pins) }
                gap = Theme.List.groupGap
            }
        }
        for organization in sections {
            let key = "o:" + organization.id
            let open = !folded.contains(key)
            let projects = organization.projects.map { project in
                let rows = pinnedProjects.isEmpty ? project.rows : project.rows.filter { pinnedProjects[$0.id] != project.id }
                return (project: project, rows: rows)
            }
            let count = projects.reduce(0) { $0 + $1.rows.count }
            let heading = ListHeading(
                id: WorkID.organization(organization.id), name: organization.name, count: count, open: open, isProject: false)
            heading.addButton(symbol: "gearshape", id: WorkID.organizationSettings(organization.id), tip: "Organization settings") { [weak self] in
                self?.send(.organizationSettings(organizationID: organization.id))
            }
            heading.onClick = { [weak self] in self?.fold(key) }
            addWeb(heading, key: key, height: Theme.List.headingHeight, gap: gap)
            gap = Theme.List.groupGap
            guard open else { continue }

            for (index, group) in projects.enumerated() {
                let project = group.project
                let key = "p:" + project.id
                let open = !folded.contains(key)
                let heading = ListHeading(id: WorkID.project(project.id), name: project.name, count: group.rows.count, open: open, isProject: true)
                if project.isGit {
                    heading.addButton(symbol: "plus", id: WorkID.newWorkspace(project.id), tip: "New workspace") { [weak self] in
                        self?.send(.newWorkspace(projectID: project.id))
                    }
                }
                heading.addButton(symbol: "gearshape", id: WorkID.projectSettings(project.id), tip: "Project settings") { [weak self] in
                    self?.send(.projectSettings(projectID: project.id))
                }
                heading.onClick = { [weak self] in self?.fold(key) }
                addWeb(heading, key: key, height: Theme.List.headingHeight, gap: index == 0 ? 0 : Theme.List.projectGap)
                guard open else { continue }

                // Card A1704 (CONTRACTS-17.md 4.3 rule 2). A git project with no workspace says what comes next
                // with a row that is always there, not only the heading's "+" under the pointer.
                if project.rows.isEmpty, project.isGit {
                    let first = PlusRow(title: "New workspace", id: WorkID.firstWorkspace(project.id), label: "New workspace in \(project.name)")
                    first.onClick = { [weak self] in self?.send(.newWorkspace(projectID: project.id)) }
                    addWeb(first, key: "f:" + project.id, height: Theme.List.rowHeight, gap: Theme.List.rowGap)
                }
                addRows(group.rows)
            }
        }

        let add = PlusRow(title: "Add a project", id: WorkID.addProject, label: "Add a project")
        add.onClick = { [weak self] in self?.send(.addProject) }
        addWeb(add, key: "add", height: Theme.List.rowHeight, gap: sections.isEmpty ? 0 : Theme.List.groupGap)
        rebuildArchived()
    }

    private func addRows(_ rows: [WorkspaceRow]) {
        let moment = now()
        for row in rows {
            let moving = moveStates[row.id]
            let view = ListRow(
                row: row, selected: row.id == selectedWorkspaceID, mark: Self.mark(of: row, dot: agentDots[row.id], moving: moving == .moving),
                machine: machine, readOnly: moving != nil, progress: progress[row.id], now: moment,
                retrying: retrying.contains(row.id))
            view.onClick = { [weak self] in self?.send(.select(workspaceID: row.id)) }
            view.contextMenu = { [weak self] in self?.rowMenu?(row.id) }
            view.onRetry = { [weak self] in self?.send(.retry(workspaceID: row.id)) }
            view.onDiscard = { [weak self] in self?.send(.discard(workspaceID: row.id)) }
            addWeb(view, key: "r:" + row.id, height: ListRow.height(for: row), gap: Theme.List.rowGap)
        }
    }

    /// Card A919. The group "Archived" at the end of the list, as design 15
    /// has it at the foot of its panel: a heading like an organization's,
    /// folded until a click, and a row for each archived workspace, the
    /// newest archive first.
    private func rebuildArchived() {
        guard !archived.isEmpty else { return }
        let heading = ListHeading(id: ArchivedListID.head, name: "Archived", count: archived.count, open: archivedOpen, isProject: false)
        heading.onClick = { [weak self] in
            guard let self else { return }
            self.archivedOpen.toggle()
            self.rebuild()
            // The group opens at the foot of the list: its rows come into view.
            guard self.archivedOpen, let last = self.blocks.last?.view,
                let head = self.blocks.first(where: { $0.view.identifier?.rawValue == ArchivedListID.head })?.view
            else { return }
            self.layoutSubtreeIfNeeded()
            self.content.scrollToVisible(head.frame.union(last.frame))
        }
        addWeb(heading, key: "archived", height: Theme.List.headingHeight, gap: Theme.List.groupGap)
        guard archivedOpen else { return }
        for row in archived {
            let view = ArchivedListRow(row: row)
            view.onRestore = { [weak self] in self?.onArchivedAction?(.restore(row.id)) }
            view.onDelete = { [weak self] in self?.onArchivedAction?(.delete(row.id)) }
            addWeb(view, key: "a:" + row.id, height: ArchivedListRow.height(for: row), gap: Theme.List.rowGap)
        }
    }

    /// Puts a view of the web's look into the list, inside its side
    /// padding, and keeps its hover across the next build.
    private func addWeb(_ view: HoverButton, key: String, height: CGFloat, gap: CGFloat) {
        view.isHovered = hovered == key
        view.onHover = { [weak self] on in
            guard let self else { return }
            if on {
                self.hovered = key
            } else if self.hovered == key {
                self.hovered = nil
            }
        }
        content.addSubview(view)
        blocks.append((view, height, gap, Theme.List.inset))
    }

    /// A heading folds its group, or unfolds it.
    private func fold(_ key: String) {
        if folded.contains(key) {
            folded.remove(key)
        } else {
            folded.insert(key)
        }
        rebuild()
    }

    /// The mark of a row: its own state while it is setting up or failed,
    /// else the state of its agent, as design 15's rail chooses its dot.
    /// Card A926: a workspace that moves (`moving`) has the turning arc.
    static func mark(of row: WorkspaceRow, dot: AgentDot?, moving: Bool = false) -> AgentDot {
        if moving { return .working }
        switch row.status {
        case .failed: return .error
        case .settingUp: return .working
        case .ready, .other: return dot ?? .idle
        }
    }
}

/// Card A914. A button of the web's list that knows when the pointer is
/// over it. A click calls `onClick` and changes nothing.
@MainActor
private class HoverButton: NSButton {
    var onClick: (() -> Void)?
    var onHover: ((Bool) -> Void)?

    /// Set by the pointer; the list sets it when it makes the view again
    /// under the pointer.
    var isHovered = false {
        didSet {
            guard isHovered != oldValue else { return }
            hoverChanged()
        }
    }

    init() {
        super.init(frame: .zero)
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
        wantsLayer = true
        focusRingType = .none
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("HoverButton is made in code")
    }

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        onHover?(false)
    }

    /// Draws the hover. Each kind of view says how.
    func hoverChanged() {}

    @objc private func fire() {
        onClick?()
    }
}

/// Card A914. A one-line label whose end fades out over `Theme.List.fade`
/// when its text is wider than its room, as the web's `fadeRight`, in place
/// of "…".
@MainActor
final class FadingLabel: NSTextField {
    static func make(_ text: String, font: NSFont, color: NSColor) -> FadingLabel {
        let field = FadingLabel(labelWithString: text)
        field.font = font
        field.textColor = color
        field.lineBreakMode = .byClipping
        field.maximumNumberOfLines = 1
        return field
    }

    /// True when the text is wider than the label: its end fades.
    var fades: Bool { fittedSize(self).width > bounds.width + 0.5 }

    override func draw(_ dirtyRect: NSRect) {
        guard fades, let context = NSGraphicsContext.current?.cgContext,
            let gradient = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                colors: [NSColor.black.withAlphaComponent(0).cgColor, NSColor.black.cgColor] as CFArray, locations: [0, 1])
        else {
            super.draw(dirtyRect)
            return
        }
        // The text, then its end taken away more and more to the right.
        let fade = min(Theme.List.fade, bounds.width)
        context.saveGState()
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        super.draw(dirtyRect)
        context.setBlendMode(.destinationOut)
        context.clip(to: CGRect(x: bounds.maxX - fade, y: bounds.minY, width: fade, height: bounds.height))
        context.drawLinearGradient(gradient, start: CGPoint(x: bounds.maxX - fade, y: 0), end: CGPoint(x: bounds.maxX, y: 0), options: [])
        context.endTransparencyLayer()
        context.restoreGState()
    }
}

/// Card A914. The heading of an organization or of a project: its name in
/// `mute` and its count in `faint`; under the pointer the name is `text`,
/// its buttons show, and the chevron that folds the group. A click folds
/// or unfolds the group (`onClick`); a button sends its own.
@MainActor
private final class ListHeading: HoverButton {
    private let nameField: NSTextField
    private let countField: NSTextField
    private let chevron = NSImageView()
    private var buttons: [IconButton] = []
    private let open: Bool
    /// A project's name stands over the names of its rows.
    private let indent: CGFloat

    init(id: String, name: String, count: Int, open: Bool, isProject: Bool) {
        self.open = open
        indent = isProject ? Theme.List.rowPaddingX + Theme.List.markSlot + Theme.List.rowInnerGap : Theme.List.headingPaddingX
        nameField = shellLabel(name, font: Theme.Font.ui(Theme.List.headingSize, isProject ? .regular : .medium), color: Theme.List.mute)
        countField = shellLabel("\(count)", font: NSFont.monospacedDigitSystemFont(ofSize: Theme.List.headingSize, weight: .regular), color: Theme.List.faint)
        super.init()
        identifier = NSUserInterfaceItemIdentifier(id)
        toolTip = open ? "Fold \(name)" : "Unfold \(name)"
        setAccessibilityLabel("\(name), \(count)")
        layer?.cornerRadius = 8
        let symbol = open ? "chevron.down" : "chevron.right"
        chevron.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold))
        chevron.contentTintColor = Theme.List.mute
        chevron.imageScaling = .scaleNone
        addSubview(nameField)
        addSubview(countField)
        addSubview(chevron)
        hoverChanged()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ListHeading is made in code")
    }

    /// A button at the right of the heading, before the chevron.
    func addButton(symbol: String, id: String, tip: String, action: @escaping @MainActor () -> Void) {
        let button = IconButton(frame: .zero)
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.toolTip = tip
        button.configure(symbol: symbol, size: Theme.List.headingIcon, color: Theme.List.mute)
        button.onClick = action
        button.layer?.cornerRadius = 6
        addSubview(button)
        buttons.append(button)
        hoverChanged()
    }

    override func hoverChanged() {
        nameField.textColor = isHovered ? Theme.Color.text : Theme.List.mute
        // The chevron of an open group shows only under the pointer; a
        // folded group always shows its own.
        chevron.alphaValue = isHovered || !open ? 1 : 0
        for button in buttons {
            button.alphaValue = isHovered ? 1 : 0
        }
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        let side = Theme.List.chevron
        var right = bounds.width - Theme.List.headingPaddingX
        chevron.frame = NSRect(x: right - side, y: ((height - side) / 2).rounded(), width: side, height: side)
        right -= side + Theme.List.headingButtonGap
        let button = Theme.List.headingButton
        for view in buttons.reversed() {
            view.frame = NSRect(x: right - button, y: ((height - button) / 2).rounded(), width: button, height: button)
            right -= button + Theme.List.headingButtonGap
        }
        let name = fittedSize(nameField)
        let count = fittedSize(countField)
        let nameWidth = max(0, min(name.width, right - Theme.List.headingGap - count.width - indent))
        nameField.frame = NSRect(x: indent, y: ((height - name.height) / 2).rounded(), width: nameWidth, height: name.height)
        countField.frame = NSRect(
            x: indent + nameWidth + Theme.List.headingGap, y: ((height - count.height) / 2).rounded(), width: count.width, height: count.height)
    }
}

/// Card A914. One workspace as the web's row: the mark of its agent in a
/// slot of its own, its name fading out at the right, and the chip of its
/// machine when it is not the usual one. A workspace setting up or failed
/// has its step on a second line. A failed one shows "Try again" and
/// "Discard" at the end of its first line under the pointer, in place of
/// the chip (the bar under the list shows them for the selected workspace
/// at all times). Card A1711: the chip of its stage right after its name,
/// and its `next` line under the name in its tooltip.
@MainActor
private final class ListRow: HoverButton {
    static func height(for row: WorkspaceRow) -> CGFloat {
        row.detail.isEmpty ? Theme.List.rowHeight : Theme.List.detailRowHeight
    }

    var onRetry: (() -> Void)?
    var onDiscard: (() -> Void)?
    /// Card A926. The menu of the row, on its right click.
    var contextMenu: (() -> NSMenu?)?
    /// The menu while it is open: a menu keeps its targets weakly.
    private var shownMenu: NSMenu?

    let workspaceID: String
    private let fixedNameColor: NSColor?
    var selected: Bool {
        didSet {
            guard selected != oldValue else { return }
            nameField.font = Theme.Font.ui(Theme.List.nameSize, selected ? .medium : .regular)
            if fixedNameColor == nil { nameField.textColor = selected ? Theme.Color.text : Theme.Color.soft }
            setAccessibilitySelected(selected)
            hoverChanged()
        }
    }
    private let markView: MarkView?
    private let nameField: FadingLabel
    private let detailField: FadingLabel?
    private let chip: NSView?
    private let chipField: NSTextField?
    /// Card A1901. "retrying", in the warning color on a wash of it, as
    /// the machine's chip, when an agent of the workspace retries a request.
    private static let retryWash: CGFloat = 0.14
    private let retryChip: NSView?
    private let retryField: NSTextField?
    private var actions: [QuietButton] = []
    /// Card A1711. The chip of the workspace's stage, right after its name.
    private let stageChip: StageChipView?

    /// `readOnly`: card A926, a workspace that moves or moved (part 8,
    /// 7.12): its name is in `faint`, selected or not. `progress`: card
    /// A1711, the workspace's progress at `now`, for the chip of its stage
    /// and the `next` line in its tooltip.
    init(
        row: WorkspaceRow, selected: Bool, mark: AgentDot, machine: HostChip?, readOnly: Bool = false, progress: BNWorkspaceProgress? = nil,
        now: Date = Date(), retrying: Bool = false
    ) {
        workspaceID = row.id
        self.selected = selected
        let stage = StageChip.of(progress, now: now)
        stageChip = stage.map { StageChipView(chip: $0, id: StageID.chip(row.id)) }
        // The web's `speaks`: an agent that waits, failed or wrote unseen.
        let speaks = mark == .needsYou || mark == .error || mark == .unread
        fixedNameColor = readOnly ? Theme.List.faint : (speaks ? Theme.Color.text : nil)
        nameField = FadingLabel.make(
            row.name, font: Theme.Font.ui(Theme.List.nameSize, selected ? .medium : .regular),
            color: fixedNameColor ?? (selected ? Theme.Color.text : Theme.Color.soft))
        nameField.identifier = NSUserInterfaceItemIdentifier(WorkID.rowName(row.id))
        detailField = row.detail.isEmpty ? nil : FadingLabel.make(row.detail, font: Theme.Font.ui(Theme.List.detailSize), color: Theme.List.mute)
        detailField?.identifier = NSUserInterfaceItemIdentifier(WorkID.rowDetail(row.id))
        markView = mark == .idle ? nil : MarkView(dot: mark)
        markView?.identifier = NSUserInterfaceItemIdentifier(WorkID.mark(row.id))
        if let machine {
            let field = shellLabel(machine.shortName, font: Theme.Font.ui(Theme.List.chipSize), color: Theme.Color.soft)
            field.identifier = NSUserInterfaceItemIdentifier(WorkID.rowMachine(row.id))
            let box = FlippedView()
            box.wantsLayer = true
            box.layer?.backgroundColor = Theme.Color.hoverWash.cgColor
            box.layer?.cornerRadius = Theme.List.chipRadius
            box.addSubview(field)
            chip = box
            chipField = field
        } else {
            chip = nil
            chipField = nil
        }
        if retrying {
            let field = shellLabel("retrying", font: Theme.Font.ui(Theme.List.chipSize), color: Theme.Color.amber)
            field.identifier = NSUserInterfaceItemIdentifier(WorkID.rowRetrying(row.id))
            let box = FlippedView()
            box.wantsLayer = true
            box.layer?.backgroundColor = Theme.Color.amber.withAlphaComponent(Self.retryWash).cgColor
            box.layer?.cornerRadius = Theme.List.chipRadius
            box.addSubview(field)
            box.toolTip = "An agent of this workspace retries a request"
            retryChip = box
            retryField = field
        } else {
            retryChip = nil
            retryField = nil
        }
        super.init()
        identifier = NSUserInterfaceItemIdentifier(WorkID.row(row.id))
        setAccessibilitySelected(selected)
        // Card A1711: the tooltip says what is next under the name.
        let named = machine.map { "\(row.name), on \($0.name)" } ?? row.name
        let next = stage == nil ? "" : progress?.next ?? ""
        toolTip = next.isEmpty ? named : "\(named)\n\(next)"
        let spoken = [row.name, stage?.spoken ?? "", mark == .idle ? "" : mark.label.lowercased(), retrying ? "retrying" : ""]
            .filter { !$0.isEmpty }
        setAccessibilityLabel(spoken.joined(separator: ", "))
        if !next.isEmpty { setAccessibilityHelp(next) }
        layer?.cornerRadius = Theme.List.rowRadius
        if let markView { addSubview(markView) }
        addSubview(nameField)
        if let stageChip { addSubview(stageChip) }
        if let detailField { addSubview(detailField) }
        if let chip { addSubview(chip) }
        if let retryChip { addSubview(retryChip) }
        if row.status == .failed {
            let retry = QuietButton(title: "Try again", id: WorkID.retry(row.id))
            retry.onClick = { [weak self] in self?.onRetry?() }
            let discard = QuietButton(title: "Discard", id: WorkID.discard(row.id))
            discard.onClick = { [weak self] in self?.onDiscard?() }
            actions = [retry, discard]
            actions.forEach(addSubview)
        }
        hoverChanged()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ListRow is made in code")
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        shownMenu = contextMenu?()
        return shownMenu
    }

    override func hoverChanged() {
        // The selected row is on `press`; another under the pointer on `tint`.
        layer?.backgroundColor = selected ? Theme.Color.hover.cgColor : (isHovered ? Theme.Color.hoverWash.cgColor : nil)
        for button in actions {
            button.alphaValue = isHovered ? 1 : 0
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // The name in the middle of the first 32 points; with a step under
        // it, a point higher, so the two lines sit in the middle together.
        let nameMiddle = Theme.List.rowHeight / 2 - (detailField == nil ? 0 : 1)
        let left = Theme.List.rowPaddingX + Theme.List.markSlot + Theme.List.rowInnerGap
        var right = bounds.width - Theme.List.rowPaddingX
        let showsActions = isHovered && !actions.isEmpty
        for button in actions.reversed() {
            let width = button.measuredWidth()
            button.frame = NSRect(
                x: right - width, y: (nameMiddle - Theme.List.buttonHeight / 2).rounded(), width: width, height: Theme.List.buttonHeight)
            right -= width + Theme.List.buttonGap
        }
        right = showsActions ? right - Theme.List.rowInnerGap + Theme.List.buttonGap : bounds.width - Theme.List.rowPaddingX
        chip?.isHidden = showsActions
        if let chip, let chipField, !showsActions {
            let size = fittedSize(chipField)
            let width = size.width + 2 * Theme.List.chipPaddingX
            chip.frame = NSRect(
                x: right - width, y: (nameMiddle - Theme.List.chipHeight / 2).rounded(), width: width, height: Theme.List.chipHeight)
            chipField.frame = NSRect(x: Theme.List.chipPaddingX, y: ((Theme.List.chipHeight - size.height) / 2).rounded(), width: size.width, height: size.height)
            right -= width + Theme.List.rowInnerGap
        }
        retryChip?.isHidden = showsActions
        if let retryChip, let retryField, !showsActions {
            let size = fittedSize(retryField)
            let width = size.width + 2 * Theme.List.chipPaddingX
            retryChip.frame = NSRect(
                x: right - width, y: (nameMiddle - Theme.List.chipHeight / 2).rounded(), width: width, height: Theme.List.chipHeight)
            retryField.frame = NSRect(x: Theme.List.chipPaddingX, y: ((Theme.List.chipHeight - size.height) / 2).rounded(), width: size.width, height: size.height)
            right -= width + Theme.List.rowInnerGap
        }
        if let markView {
            let side = markView.side
            markView.frame = NSRect(
                x: Theme.List.rowPaddingX + (Theme.List.markSlot - side) / 2, y: nameMiddle - side / 2, width: side, height: side)
        }
        let name = fittedSize(nameField)
        // Card A1711. The chip follows the name; a long name gives way and fades, the chip is never cut.
        var nameWidth = max(0, right - left)
        if let stageChip {
            let width = stageChip.width
            nameWidth = max(0, min(name.width, right - left - Theme.Stage.chipGap - width))
            stageChip.frame = NSRect(
                x: left + nameWidth + Theme.Stage.chipGap, y: (nameMiddle - Theme.List.chipHeight / 2).rounded(), width: width,
                height: Theme.List.chipHeight)
        }
        nameField.frame = NSRect(x: left, y: (nameMiddle - name.height / 2).rounded(), width: nameWidth, height: name.height)
        if let detailField {
            let detail = fittedSize(detailField)
            detailField.frame = NSRect(
                x: left, y: nameField.frame.maxY + 2, width: max(0, bounds.width - Theme.List.rowPaddingX - left), height: detail.height)
        }
    }
}

/// Card A914. The mark of an agent in a row (the web's `StateMark`):
/// nothing when idle, the turning arc while it works, else a dot in
/// apricot (needs the owner, with its ring), red (error) or `text`
/// (unread). Its tooltip and accessibility label say the state.
@MainActor
private final class MarkView: NSView {
    let dot: AgentDot
    /// The side of the view: the ring of the apricot dot is wider than the slot.
    let side: CGFloat

    init(dot: AgentDot) {
        self.dot = dot
        side = dot == .working ? Theme.List.arc : Theme.List.dot + 2 * Theme.List.dotRing
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        wantsLayer = true
        toolTip = dot.label
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(dot.label)
        if dot == .working { addArc() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MarkView is made in code")
    }

    override var isFlipped: Bool { true }

    /// The web's `Working`: a ring at 28 percent with a quarter in `soft`
    /// that turns, and stands still when the person asked for less motion.
    private func addArc() {
        let line = Theme.List.arcLine
        let path = CGPath(ellipseIn: bounds.insetBy(dx: line / 2, dy: line / 2), transform: nil)
        let track = CAShapeLayer()
        track.frame = bounds
        track.path = path
        track.fillColor = nil
        track.lineWidth = line
        track.strokeColor = Theme.Color.soft.withAlphaComponent(Theme.List.arcTrackAlpha).cgColor
        let head = CAShapeLayer()
        head.frame = bounds
        head.path = path
        head.fillColor = nil
        head.lineWidth = line
        head.strokeColor = Theme.Color.soft.cgColor
        head.strokeStart = 0
        head.strokeEnd = 0.25
        head.lineCap = .round
        if Motion.moves {
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = -2 * CGFloat.pi
            turn.duration = Theme.List.arcTurn
            turn.repeatCount = .infinity
            head.add(turn, forKey: "turn")
        }
        layer?.addSublayer(track)
        layer?.addSublayer(head)
    }

    override func draw(_ dirtyRect: NSRect) {
        let color: NSColor
        switch dot {
        case .needsYou: color = Theme.Chat.approvalWarm
        case .error: color = Theme.Color.del
        case .unread: color = Theme.Color.text
        case .working, .idle: return
        }
        let middle = NSRect(x: (side - Theme.List.dot) / 2, y: (side - Theme.List.dot) / 2, width: Theme.List.dot, height: Theme.List.dot)
        if dot == .needsYou {
            color.withAlphaComponent(Theme.List.dotRingAlpha).setFill()
            NSBezierPath(ovalIn: bounds).fill()
        }
        color.setFill()
        NSBezierPath(ovalIn: middle).fill()
    }
}

/// Card A914. "Try again" and "Discard" of a failed row: 12 in `soft` on
/// `tint`; under the pointer `text` on `press`.
@MainActor
private final class QuietButton: HoverButton {
    private let titleFont = Theme.Font.ui(Theme.List.buttonSize)

    init(title: String, id: String) {
        super.init()
        identifier = NSUserInterfaceItemIdentifier(id)
        self.title = title
        layer?.cornerRadius = Theme.List.buttonRadius
        hoverChanged()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("QuietButton is made in code")
    }

    func measuredWidth() -> CGFloat {
        shellTextSize(title, font: titleFont).width + 2 * Theme.List.buttonPaddingX
    }

    override func hoverChanged() {
        layer?.backgroundColor = (isHovered ? Theme.Color.hover : Theme.Color.hoverWash).cgColor
        attributedTitle = NSAttributedString(
            string: title, attributes: [.font: titleFont, .foregroundColor: isHovered ? Theme.Color.text : Theme.Color.soft])
    }
}

/// Card A919. One archived workspace as the web's row: 32 high, its name
/// fading out in `soft` where the names of the other rows start (their
/// slot of the marks is empty here), the day of its archive at the right in
/// `mute`. Under the pointer "Restore" and "Delete" take the place of the
/// day, as "Try again" and "Discard" do on a failed row. While a restore or
/// a delete runs, the row says so and has no button. A failure is a second
/// line in `del`, with the whole text as its tooltip, and both buttons.
@MainActor
private final class ArchivedListRow: HoverButton {
    static func height(for row: ArchivedRow) -> CGFloat {
        if case .failed = row.state { return Theme.List.detailRowHeight }
        return Theme.List.rowHeight
    }

    var onRestore: (() -> Void)?
    var onDelete: (() -> Void)?

    private let nameField: FadingLabel
    /// The day of the archive, "Restoring…" or "Deleting…" on the first
    /// line; a failure on the second. `nil`: nothing to say.
    private let metaField: NSTextField?
    private let failed: Bool
    private var actions: [QuietButton] = []

    init(row: ArchivedRow) {
        nameField = FadingLabel.make(row.name.isEmpty ? "New workspace" : row.name, font: Theme.Font.ui(Theme.List.nameSize), color: Theme.Color.soft)
        nameField.identifier = NSUserInterfaceItemIdentifier(ArchivedListID.name(row.id))
        let meta: String
        switch row.state {
        case .archived: meta = row.date
        case .restoring: meta = "Restoring…"
        case .deleting: meta = "Deleting…"
        case .failed(let text): meta = text
        }
        if case .failed = row.state {
            failed = true
            metaField = FadingLabel.make(meta, font: Theme.Font.ui(Theme.List.detailSize), color: Theme.Color.del)
            metaField?.toolTip = meta
        } else {
            failed = false
            metaField = meta.isEmpty ? nil : shellLabel(meta, font: Theme.Font.ui(Theme.List.detailSize), color: Theme.List.mute)
        }
        metaField?.identifier = NSUserInterfaceItemIdentifier(ArchivedListID.meta(row.id))
        super.init()
        identifier = NSUserInterfaceItemIdentifier(ArchivedListID.row(row.id))
        toolTip = row.name
        setAccessibilityLabel(meta.isEmpty ? row.name : "\(row.name), \(meta)")
        layer?.cornerRadius = Theme.List.rowRadius
        addSubview(nameField)
        if let metaField { addSubview(metaField) }
        switch row.state {
        case .archived, .failed:
            let restore = QuietButton(title: "Restore", id: ArchivedListID.restore(row.id))
            restore.onClick = { [weak self] in self?.onRestore?() }
            let delete = QuietButton(title: "Delete", id: ArchivedListID.delete(row.id))
            delete.onClick = { [weak self] in self?.onDelete?() }
            actions = [restore, delete]
            actions.forEach(addSubview)
        case .restoring, .deleting:
            break
        }
        hoverChanged()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ArchivedListRow is made in code")
    }

    override func hoverChanged() {
        layer?.backgroundColor = isHovered ? Theme.Color.hoverWash.cgColor : nil
        for button in actions {
            button.alphaValue = isHovered ? 1 : 0
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let nameMiddle = Theme.List.rowHeight / 2 - (failed ? 1 : 0)
        let left = Theme.List.rowPaddingX + Theme.List.markSlot + Theme.List.rowInnerGap
        var right = bounds.width - Theme.List.rowPaddingX
        let showsActions = isHovered && !actions.isEmpty
        for button in actions.reversed() {
            let width = button.measuredWidth()
            button.frame = NSRect(
                x: right - width, y: (nameMiddle - Theme.List.buttonHeight / 2).rounded(), width: width, height: Theme.List.buttonHeight)
            right -= width + Theme.List.buttonGap
        }
        right = showsActions ? right - Theme.List.rowInnerGap + Theme.List.buttonGap : bounds.width - Theme.List.rowPaddingX
        // The day, or what runs, at the end of the first line.
        if let metaField, !failed {
            metaField.isHidden = showsActions
            if !showsActions {
                let size = fittedSize(metaField)
                metaField.frame = NSRect(x: right - size.width, y: (nameMiddle - size.height / 2).rounded(), width: size.width, height: size.height)
                right -= size.width + Theme.List.rowInnerGap
            }
        }
        let name = fittedSize(nameField)
        nameField.frame = NSRect(x: left, y: (nameMiddle - name.height / 2).rounded(), width: max(0, right - left), height: name.height)
        // A failure under the name, as the step of a failed workspace.
        if let metaField, failed {
            metaField.frame = NSRect(
                x: left, y: nameField.frame.maxY + 2, width: max(0, bounds.width - Theme.List.rowPaddingX - left), height: fittedSize(metaField).height)
        }
    }
}

/// Card A914. "Add a project" as the last row of the list: a "+" in the
/// slot of the marks and the words in `mute`; under the pointer on `tint`,
/// in `text`. Card A1704: the same row says "New workspace" under the
/// heading of a git project that has no workspace.
@MainActor
private final class PlusRow: HoverButton {
    private let plus = NSImageView()
    private let label: NSTextField

    init(title: String, id: String, label accessibility: String) {
        label = shellLabel(title, font: Theme.Font.ui(Theme.List.nameSize), color: Theme.List.mute)
        super.init()
        identifier = NSUserInterfaceItemIdentifier(id)
        // "New workspace in fitfight": the tooltip names the project when the words do not.
        if accessibility != title { toolTip = accessibility }
        setAccessibilityLabel(accessibility)
        layer?.cornerRadius = Theme.List.rowRadius
        plus.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium))
        plus.imageScaling = .scaleNone
        addSubview(plus)
        addSubview(label)
        hoverChanged()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PlusRow is made in code")
    }

    override func hoverChanged() {
        layer?.backgroundColor = isHovered ? Theme.Color.hoverWash.cgColor : nil
        let color = isHovered ? Theme.Color.text : Theme.List.mute
        label.textColor = color
        plus.contentTintColor = color
    }

    override func layout() {
        super.layout()
        let slot = Theme.List.markSlot + 4
        plus.frame = NSRect(x: Theme.List.rowPaddingX - 2, y: ((bounds.height - slot) / 2).rounded(), width: slot, height: slot)
        let left = Theme.List.rowPaddingX + Theme.List.markSlot + Theme.List.rowInnerGap
        let size = fittedSize(label)
        label.frame = NSRect(x: left, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }
}

/// Card A1704b. The notice of a machine that does not answer at the top of
/// the list: the line that shows above a chat's composer (its text in `del`,
/// the button "Connect again", the "x"), here in a box with the corners of a
/// row and the border of a floating panel (`lineStrong`), so the button keeps
/// its fill (`raised`) as above a chat; its text wraps in the width of the
/// list, its button under it.
@MainActor
private final class UnansweredLine: FlippedView {
    var notice: UnansweredNotice {
        didSet { if notice != oldValue { show() } }
    }
    var onConnectAgain: (@MainActor (String) -> Void)?
    var onClose: (@MainActor (String) -> Void)?

    private let field = NSTextField(wrappingLabelWithString: "")
    private let button: ConnectAgainButton
    private let close = IconButton(frame: .zero)
    private let textFont = Theme.Font.ui(Theme.Chat.noticeSize)

    init(notice: UnansweredNotice) {
        self.notice = notice
        button = ConnectAgainButton(id: WorkID.connectAgain(notice.hostID))
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(WorkID.unanswered(notice.hostID))
        wantsLayer = true
        layer?.cornerRadius = Theme.List.rowRadius
        layer?.borderWidth = 1
        field.identifier = NSUserInterfaceItemIdentifier(WorkID.unansweredText(notice.hostID))
        field.font = textFont
        field.isSelectable = false
        button.onClick = { [weak self] in
            guard let self else { return }
            self.onConnectAgain?(self.notice.hostID)
        }
        close.identifier = NSUserInterfaceItemIdentifier(WorkID.unansweredClose(notice.hostID))
        close.toolTip = "Hide this message"
        close.onClick = { [weak self] in
            guard let self else { return }
            self.onClose?(self.notice.hostID)
        }
        addSubview(field)
        addSubview(button)
        addSubview(close)
        applyColors()
        show()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("UnansweredLine is made in code")
    }

    func applyColors() {
        layer?.borderColor = Theme.Color.lineStrong.cgColor
        field.textColor = Theme.Color.del
        close.configure(symbol: "xmark", size: Theme.Chat.queueCancelIcon, color: Theme.Color.mute)
        button.applyColors()
    }

    private func show() {
        field.stringValue = notice.text
        button.connecting = notice.connecting
        needsLayout = true
    }

    /// Its height at `width`: the padding of a row, the text wrapped, the
    /// button under it as under a notice of the chat, and the padding again.
    func height(for width: CGFloat) -> CGFloat {
        let padding = Theme.List.rowPaddingX
        return padding + textHeight(textWidth(width)) + Theme.Chat.noticeButtonsTop + Theme.Chat.noticeButtonHeight + padding
    }

    /// The room of the text: from the padding of a row to the "x", which
    /// stands at the right in half that padding.
    private func textWidth(_ width: CGFloat) -> CGFloat {
        max(0, closeX(width) - Theme.List.buttonGap - Theme.List.rowPaddingX)
    }

    private func closeX(_ width: CGFloat) -> CGFloat {
        width - Theme.List.rowPaddingX / 2 - Theme.List.headingButton
    }

    private func textHeight(_ width: CGFloat) -> CGFloat {
        ceil(field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10_000)).height ?? 0)
    }

    override func layout() {
        super.layout()
        let padding = Theme.List.rowPaddingX
        let width = textWidth(bounds.width)
        field.frame = NSRect(x: padding, y: padding, width: width, height: textHeight(width))
        // The "x" in the middle of the first line of the text.
        let line = shellTextSize(" ", font: textFont).height
        let side = Theme.List.headingButton
        close.frame = NSRect(x: closeX(bounds.width), y: padding + ((line - side) / 2).rounded(), width: side, height: side)
        button.frame = NSRect(
            x: padding, y: field.frame.maxY + Theme.Chat.noticeButtonsTop, width: button.measuredWidth, height: Theme.Chat.noticeButtonHeight)
    }
}

// MARK: - Part 8 (card A805)

/// The rows of workspaces that move or moved (CONTRACTS-8.md section 9).
/// `WorkspaceList` (BastionKit) gives them the status `other`; these give
/// them their line, their menu, and say that they are read-only.
public enum WorkspaceMoveRows {
    /// The line of a row: for `MOVED`, "On <name>" with the name of the
    /// record whose `Welcome.host_id` is `moved_to_host_id` (`hostName`),
    /// else "On another host"; for `MOVING`, "Moving"; `nil` for any other
    /// state.
    public static func detail(_ workspace: BNWorkspace, hostName: (String) -> String?) -> String? {
        switch workspace.state {
        case .moved:
            if let name = hostName(workspace.movedToHostID) { return "On \(name)" }
            return "On another host"
        case .moving: return "Moving"
        default: return nil
        }
    }

    /// True for a workspace in `MOVING` or `MOVED`: no chat, no terminal, no
    /// file change from the app (7.12). It is dim in the rail (the color of
    /// `other`).
    public static func isReadOnly(_ workspace: BNWorkspace) -> Bool {
        workspace.state == .moving || workspace.state == .moved
    }

    /// `sections` with the line of each row of a workspace in `MOVING` or
    /// `MOVED` (`detail`). Nothing else changes.
    public static func apply(_ sections: [OrganizationSection], workspaces: [BNWorkspace], hostName: (String) -> String?) -> [OrganizationSection] {
        var lines: [String: String] = [:]
        for workspace in workspaces {
            if let line = detail(workspace, hostName: hostName) { lines[workspace.workspaceID] = line }
        }
        guard !lines.isEmpty else { return sections }
        return sections.map { section in
            var section = section
            section.projects = section.projects.map { project in
                var project = project
                project.rows = project.rows.map { row in
                    var row = row
                    if let line = lines[row.id] { row.detail = line }
                    return row
                }
                return project
            }
            return section
        }
    }

    /// The menu of a `MOVED` row: "Show on <name>" (`.showOn`, on when the
    /// record of `moved_to_host_id` is known and connected, the title "Show
    /// on another host" and off when it is not known), and "Remove the old
    /// copy…" (`.removeOldCopy`, always on).
    public static func movedItems(_ workspace: BNWorkspace, hostName: String?, connected: Bool) -> [MovedRowItem] {
        [
            MovedRowItem(
                kind: .showOn, title: hostName.map { "Show on \($0)" } ?? "Show on another host",
                isOn: hostName != nil && connected),
            MovedRowItem(kind: .removeOldCopy, title: "Remove the old copy…", isOn: true),
        ]
    }
}

/// One item of the menu of a `MOVED` row.
public struct MovedRowItem: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case showOn
        case removeOldCopy
    }

    public var kind: Kind
    public var title: String
    public var isOn: Bool

    public init(kind: Kind, title: String, isOn: Bool) {
        self.kind = kind
        self.title = title
        self.isOn = isOn
    }
}

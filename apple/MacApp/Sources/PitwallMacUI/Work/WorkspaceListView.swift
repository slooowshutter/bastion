import AppKit
import PitwallKit

// Card A11. The full list of workspaces by organization, project and status,
// and the rail of the shell made from the same data. ARCHITECTURE.md section
// 20, PLAN.md section 4 (part 2: "a sidebar shows all workspaces by status
// and by organization").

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
    public static func row(_ workspaceID: String) -> String { "work.row.\(workspaceID)" }
    public static func rowDetail(_ workspaceID: String) -> String { "work.rowDetail.\(workspaceID)" }
    public static func retry(_ workspaceID: String) -> String { "work.retry.\(workspaceID)" }
    public static func discard(_ workspaceID: String) -> String { "work.discard.\(workspaceID)" }
    /// Card A914, the web's look: the name of a row, the mark of its agent,
    /// the chip of its machine, and the footer with the organization.
    public static func rowName(_ workspaceID: String) -> String { "work.rowName.\(workspaceID)" }
    public static func mark(_ workspaceID: String) -> String { "work.mark.\(workspaceID)" }
    public static func rowMachine(_ workspaceID: String) -> String { "work.rowMachine.\(workspaceID)" }
    public static let footer = "work.footer"
    public static let footerName = "work.footerName"
}

public enum RailBuilder {
    /// The color of a status, as "#rrggbb": `failed` is `Theme.Color.del`,
    /// `settingUp` is `Theme.Color.amber`, `ready` is `Theme.Color.add`,
    /// `other` is `Theme.Color.mute`.
    public static func colorHex(_ status: WorkspaceStatus) -> String {
        hex(color(for: status))
    }

    /// The rail of the shell: one group for each organization that has a
    /// workspace, in the order of the sections. One item for each workspace,
    /// in the order of the projects and of their rows: its ID is the
    /// workspace ID, its label is the name of the workspace, its color is
    /// the color of its status, it pulses while it is `settingUp`, and it is
    /// selected when its ID is `selected`.
    public static func groups(_ sections: [OrganizationSection], selected: String?) -> [RailGroup] {
        sections.compactMap { organization in
            let items = organization.projects.flatMap { project in
                project.rows.map { row in
                    RailItem(
                        id: row.id,
                        label: row.name,
                        colorHex: colorHex(row.status),
                        selected: row.id == selected,
                        pulses: row.status == .settingUp)
                }
            }
            return items.isEmpty ? nil : RailGroup(items: items)
        }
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
        didSet { rebuild() }
    }

    public var onAction: ((WorkspaceListAction) -> Void)?

    /// Card A914. The state of the agents of each workspace, as design 15's
    /// rail shows it: the mark of its row in the web's look. A workspace
    /// that is not here has none, or the mark of its own state (setting up,
    /// failed).
    var agentDots: [String: AgentDot] = [:] {
        didSet { if agentDots != oldValue, Theme.List.webLook { rebuild() } }
    }

    /// Card A914. The machine of the list when it is not the usual one (the
    /// first host): each row then shows its short name, as the web's row
    /// on another machine. `nil`: none.
    var machine: HostChip? {
        didSet { if machine != oldValue, Theme.List.webLook { rebuild() } }
    }

    /// Card A919. The archived workspaces, the group "Archived" at the end
    /// of the list in the web's look (design 15 shows them under the list,
    /// in its own view), and what its buttons send.
    var archived: [ArchivedRow] = [] {
        didSet { if archived != oldValue, Theme.List.webLook { rebuild() } }
    }
    var onArchivedAction: ((ArchivedListAction) -> Void)?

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
        rebuild()
    }

    override public func layout() {
        super.layout()
        scrollView.frame = bounds
        let width = bounds.width
        content.frame = NSRect(x: 0, y: 0, width: width, height: max(contentHeight(), bounds.height))

        var y = Theme.List.webLook ? Theme.List.top : Layout.topPadding
        for block in blocks {
            y += block.gapBefore
            block.view.frame = NSRect(
                x: block.inset, y: y, width: max(0, width - 2 * block.inset), height: block.height)
            y += block.height
        }
        content.layoutSubtreeIfNeeded()
    }

    // MARK: - Build

    private func rebuild() {
        for view in content.subviews {
            view.removeFromSuperview()
        }
        blocks = []
        if Theme.List.webLook {
            rebuildWeb()
            needsLayout = true
            return
        }

        var firstOrganization = true
        for organization in sections {
            let header = OrganizationHeaderView(frame: .zero)
            header.configure(organization: organization)
            header.settingsButton.onClick = { [weak self] in
                self?.send(.organizationSettings(organizationID: organization.id))
            }
            content.addSubview(header)
            blocks.append((header, OrganizationHeaderView.height, firstOrganization ? 0 : 8, 0))
            firstOrganization = false

            var firstProject = true
            for project in organization.projects {
                let projectHeader = ProjectHeaderView(frame: .zero)
                projectHeader.configure(project: project)
                projectHeader.settingsButton.onClick = { [weak self] in
                    self?.send(.projectSettings(projectID: project.id))
                }
                projectHeader.newButton?.onClick = { [weak self] in
                    self?.send(.newWorkspace(projectID: project.id))
                }
                content.addSubview(projectHeader)
                blocks.append((projectHeader, ProjectHeaderView.height, firstProject ? 2 : 6, 0))
                firstProject = false

                for row in project.rows {
                    let rowView = WorkspaceRowButton(frame: .zero)
                    rowView.configure(row: row, selected: row.id == selectedWorkspaceID)
                    rowView.onSelect = { [weak self] in self?.send(.select(workspaceID: row.id)) }
                    rowView.onRetry = { [weak self] in self?.send(.retry(workspaceID: row.id)) }
                    rowView.onDiscard = { [weak self] in self?.send(.discard(workspaceID: row.id)) }
                    content.addSubview(rowView)
                    blocks.append((rowView, WorkspaceRowButton.height(for: row), 0, 0))
                }
            }
        }

        let addButton = FlatButton(
            title: "Add a project",
            identifier: WorkID.addProject,
            font: Theme.Font.ui(Theme.Metric.headerTitleSize, .medium),
            color: Theme.Color.text,
            background: Theme.Color.raised,
            radius: 8)
        addButton.onClick = { [weak self] in self?.send(.addProject) }
        content.addSubview(addButton)
        blocks.append((addButton, 40, 8, Layout.horizontalPadding))

        needsLayout = true
    }

    private func contentHeight() -> CGFloat {
        var height = Theme.List.webLook ? Theme.List.top + Theme.List.bottom : Layout.topPadding + Layout.bottomPadding
        for block in blocks {
            height += block.gapBefore + block.height
        }
        return height
    }

    private func send(_ action: WorkspaceListAction) {
        onAction?(action)
    }

    // MARK: - The web's look (card A914)

    /// The list as the web's `WorkspacesPanel`: by organization, then by
    /// project, each under a heading that folds it, the rows with the mark
    /// of their agent, and "Add a project" as a last quiet row. Every
    /// button sends what design 15's sends.
    private func rebuildWeb() {
        var gap: CGFloat = 0
        for organization in sections {
            let key = "o:" + organization.id
            let open = !folded.contains(key)
            let count = organization.projects.reduce(0) { $0 + $1.rows.count }
            let heading = ListHeading(
                id: WorkID.organization(organization.id), name: organization.name, count: count, open: open, isProject: false)
            heading.addButton(symbol: "gearshape", id: WorkID.organizationSettings(organization.id), tip: "Organization settings") { [weak self] in
                self?.send(.organizationSettings(organizationID: organization.id))
            }
            heading.onClick = { [weak self] in self?.fold(key) }
            addWeb(heading, key: key, height: Theme.List.headingHeight, gap: gap)
            gap = Theme.List.groupGap
            guard open else { continue }

            for (index, project) in organization.projects.enumerated() {
                let key = "p:" + project.id
                let open = !folded.contains(key)
                let heading = ListHeading(id: WorkID.project(project.id), name: project.name, count: project.rows.count, open: open, isProject: true)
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

                for row in project.rows {
                    let view = ListRow(row: row, selected: row.id == selectedWorkspaceID, mark: Self.mark(of: row, dot: agentDots[row.id]), machine: machine)
                    view.onClick = { [weak self] in self?.send(.select(workspaceID: row.id)) }
                    view.onRetry = { [weak self] in self?.send(.retry(workspaceID: row.id)) }
                    view.onDiscard = { [weak self] in self?.send(.discard(workspaceID: row.id)) }
                    addWeb(view, key: "r:" + row.id, height: ListRow.height(for: row), gap: Theme.List.rowGap)
                }
            }
        }

        let add = AddProjectRow()
        add.onClick = { [weak self] in self?.send(.addProject) }
        addWeb(add, key: "add", height: Theme.List.rowHeight, gap: sections.isEmpty ? 0 : Theme.List.groupGap)
        rebuildArchived()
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
    static func mark(of row: WorkspaceRow, dot: AgentDot?) -> AgentDot {
        switch row.status {
        case .failed: .error
        case .settingUp: .working
        case .ready, .other: dot ?? .idle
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
/// at all times).
@MainActor
private final class ListRow: HoverButton {
    static func height(for row: WorkspaceRow) -> CGFloat {
        row.detail.isEmpty ? Theme.List.rowHeight : Theme.List.detailRowHeight
    }

    var onRetry: (() -> Void)?
    var onDiscard: (() -> Void)?

    private let selected: Bool
    private let markView: MarkView?
    private let nameField: FadingLabel
    private let detailField: FadingLabel?
    private let chip: NSView?
    private let chipField: NSTextField?
    private var actions: [QuietButton] = []

    init(row: WorkspaceRow, selected: Bool, mark: AgentDot, machine: HostChip?) {
        self.selected = selected
        // The web's `speaks`: an agent that waits, failed or wrote unseen.
        let speaks = mark == .needsYou || mark == .error || mark == .unread
        nameField = FadingLabel.make(
            row.name, font: Theme.Font.ui(Theme.List.nameSize, selected ? .medium : .regular),
            color: selected || speaks ? Theme.Color.text : Theme.Color.soft)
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
        super.init()
        identifier = NSUserInterfaceItemIdentifier(WorkID.row(row.id))
        toolTip = machine.map { "\(row.name), on \($0.name)" } ?? row.name
        setAccessibilityLabel(mark == .idle ? row.name : "\(row.name), \(mark.label.lowercased())")
        layer?.cornerRadius = Theme.List.rowRadius
        if let markView { addSubview(markView) }
        addSubview(nameField)
        if let detailField { addSubview(detailField) }
        if let chip { addSubview(chip) }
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
        if let markView {
            let side = markView.side
            markView.frame = NSRect(
                x: Theme.List.rowPaddingX + (Theme.List.markSlot - side) / 2, y: nameMiddle - side / 2, width: side, height: side)
        }
        let name = fittedSize(nameField)
        nameField.frame = NSRect(x: left, y: (nameMiddle - name.height / 2).rounded(), width: max(0, right - left), height: name.height)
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
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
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
/// in `text`.
@MainActor
private final class AddProjectRow: HoverButton {
    private let plus = NSImageView()
    private let label = shellLabel("Add a project", font: Theme.Font.ui(Theme.List.nameSize), color: Theme.List.mute)

    override init() {
        super.init()
        identifier = NSUserInterfaceItemIdentifier(WorkID.addProject)
        setAccessibilityLabel("Add a project")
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
        fatalError("AddProjectRow is made in code")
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

/// The numbers of the list. They are not in `Theme.Metric` because the list
/// is not part of the shell.
private enum Layout {
    static let topPadding: CGFloat = 8
    static let bottomPadding: CGFloat = 12
    static let horizontalPadding: CGFloat = 16
    static let smallButton: CGFloat = 22
    static let iconButton: CGFloat = 20
    static let gap: CGFloat = 6
}

/// The name of an organization, and its settings button to the right.
@MainActor
private final class OrganizationHeaderView: FlippedView {
    static let height: CGFloat = 30

    let settingsButton = IconButton(frame: .zero)
    private let nameField = shellLabel("", font: Theme.Font.ui(Theme.Metric.headerMetaSize, .semibold), color: Theme.Color.soft)

    func configure(organization: OrganizationSection) {
        identifier = NSUserInterfaceItemIdentifier(WorkID.organization(organization.id))
        nameField.stringValue = organization.name
        if nameField.superview == nil { addSubview(nameField) }

        settingsButton.identifier = NSUserInterfaceItemIdentifier(WorkID.organizationSettings(organization.id))
        settingsButton.toolTip = "Organization settings"
        settingsButton.configure(symbol: "gearshape", size: 12, color: Theme.Color.mute)
        if settingsButton.superview == nil { addSubview(settingsButton) }
    }

    override func layout() {
        super.layout()
        let side = Layout.iconButton
        let padding = Layout.horizontalPadding
        let size = fittedSize(nameField)
        nameField.frame = NSRect(
            x: padding, y: (bounds.height - size.height) / 2, width: max(0, bounds.width - 2 * padding - side - Layout.gap), height: size.height)
        settingsButton.frame = NSRect(
            x: bounds.width - padding - side, y: (bounds.height - side) / 2, width: side, height: side)
    }
}

/// The name of a project, its settings button, and for a git project its "+".
@MainActor
private final class ProjectHeaderView: FlippedView {
    static let height: CGFloat = 28

    let settingsButton = IconButton(frame: .zero)
    private(set) var newButton: IconButton?
    private let nameField = shellLabel("", font: Theme.Font.ui(Theme.Metric.headerTitleSize, .medium), color: Theme.Color.body)

    func configure(project: ProjectSection) {
        identifier = NSUserInterfaceItemIdentifier(WorkID.project(project.id))
        nameField.stringValue = project.name
        if nameField.superview == nil { addSubview(nameField) }

        settingsButton.identifier = NSUserInterfaceItemIdentifier(WorkID.projectSettings(project.id))
        settingsButton.toolTip = "Project settings"
        settingsButton.configure(symbol: "gearshape", size: 12, color: Theme.Color.mute)
        if settingsButton.superview == nil { addSubview(settingsButton) }

        if project.isGit {
            let button = newButton ?? IconButton(frame: .zero)
            button.identifier = NSUserInterfaceItemIdentifier(WorkID.newWorkspace(project.id))
            button.toolTip = "New workspace"
            button.configure(symbol: "plus", size: 12, color: Theme.Color.mute)
            if button.superview == nil { addSubview(button) }
            newButton = button
        } else {
            newButton?.removeFromSuperview()
            newButton = nil
        }
    }

    override func layout() {
        super.layout()
        let side = Layout.iconButton
        let padding = Layout.horizontalPadding
        let indent: CGFloat = 28
        let size = fittedSize(nameField)

        var right = bounds.width - padding
        settingsButton.frame = NSRect(x: right - side, y: (bounds.height - side) / 2, width: side, height: side)
        right -= side
        if let newButton {
            right -= Layout.gap
            newButton.frame = NSRect(x: right - side, y: (bounds.height - side) / 2, width: side, height: side)
            right -= side
        }

        nameField.frame = NSRect(
            x: indent, y: (bounds.height - size.height) / 2, width: max(0, right - Layout.gap - indent), height: size.height)
    }
}

/// One workspace: a dot in the color of its status, its name, and under it its
/// detail when it has one. A failed row also has "Try again" and "Discard".
@MainActor
private final class WorkspaceRowButton: NSButton {
    static func height(for row: WorkspaceRow) -> CGFloat {
        row.detail.isEmpty ? 32 : 46
    }

    var onSelect: (() -> Void)?
    var onRetry: (() -> Void)?
    var onDiscard: (() -> Void)?

    private let dotView = NSView()
    private let nameField = shellLabel("", font: Theme.Font.ui(Theme.Metric.headerTitleSize), color: Theme.Color.body)
    private var detailField: NSTextField?
    private var retryButton: FlatButton?
    private var discardButton: FlatButton?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
        wantsLayer = true
        focusRingType = .none
        target = self
        action = #selector(selectSelf)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("WorkspaceRowButton is made in code")
    }

    override var isFlipped: Bool { true }

    func configure(row: WorkspaceRow, selected: Bool) {
        for view in subviews {
            view.removeFromSuperview()
        }
        identifier = NSUserInterfaceItemIdentifier(WorkID.row(row.id))
        toolTip = row.name
        layer?.cornerRadius = 6
        layer?.backgroundColor = selected ? Theme.Color.hover.cgColor : nil

        let color = NSColor(hexString: RailBuilder.colorHex(row.status)) ?? Theme.Color.mute
        dotView.wantsLayer = true
        dotView.layer?.backgroundColor = color.cgColor
        dotView.layer?.cornerRadius = Theme.Metric.railDot / 2
        addSubview(dotView)

        nameField.stringValue = row.name
        nameField.textColor = selected ? Theme.Color.text : Theme.Color.body
        addSubview(nameField)

        if !row.detail.isEmpty {
            let field = shellLabel(row.detail, font: Theme.Font.ui(Theme.Metric.headerMetaSize), color: Theme.Color.soft)
            field.identifier = NSUserInterfaceItemIdentifier(WorkID.rowDetail(row.id))
            addSubview(field)
            detailField = field
        } else {
            detailField = nil
        }

        if row.status == .failed {
            let retry = FlatButton(
                title: "Try again", identifier: WorkID.retry(row.id),
                font: Theme.Font.ui(Theme.Metric.headerMetaSize), color: Theme.Color.soft,
                background: Theme.Color.raised, radius: 6)
            retry.onClick = { [weak self] in self?.onRetry?() }
            addSubview(retry)
            retryButton = retry

            let discard = FlatButton(
                title: "Discard", identifier: WorkID.discard(row.id),
                font: Theme.Font.ui(Theme.Metric.headerMetaSize), color: Theme.Color.soft,
                background: Theme.Color.raised, radius: 6)
            discard.onClick = { [weak self] in self?.onDiscard?() }
            addSubview(discard)
            discardButton = discard
        } else {
            retryButton = nil
            discardButton = nil
        }
    }

    override func layout() {
        super.layout()
        let dot = Theme.Metric.railDot
        let left: CGFloat = 28
        let textLeft = left + dot + 8

        var right = bounds.width - Layout.horizontalPadding
        if let discardButton {
            let size = buttonSize(discardButton)
            discardButton.frame = NSRect(
                x: right - size.width, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
            right -= size.width + Layout.gap
        }
        if let retryButton {
            let size = buttonSize(retryButton)
            retryButton.frame = NSRect(
                x: right - size.width, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
            right -= size.width + Layout.gap
        }

        let textWidth = max(0, right - textLeft)
        if let detailField {
            let nameSize = fittedSize(nameField)
            let detailSize = fittedSize(detailField)
            nameField.frame = NSRect(x: textLeft, y: 7, width: min(textWidth, nameSize.width), height: nameSize.height)
            detailField.frame = NSRect(x: textLeft, y: 26, width: min(textWidth, detailSize.width), height: detailSize.height)
            dotView.frame = NSRect(x: left, y: (bounds.height - dot) / 2, width: dot, height: dot)
        } else {
            let nameSize = fittedSize(nameField)
            nameField.frame = NSRect(
                x: textLeft, y: (bounds.height - nameSize.height) / 2, width: min(textWidth, nameSize.width), height: nameSize.height)
            dotView.frame = NSRect(x: left, y: (bounds.height - dot) / 2, width: dot, height: dot)
        }
    }

    private func buttonSize(_ button: NSButton) -> NSSize {
        let width = shellTextSize(button.title, font: button.font ?? Theme.Font.ui(Theme.Metric.headerMetaSize)).width
        return NSSize(width: width + 16, height: Layout.smallButton)
    }

    @objc private func selectSelf() {
        onSelect?()
    }
}

/// A borderless button with a title and a plain background. A click reports
/// through `onClick` and changes nothing.
@MainActor
private final class FlatButton: NSButton {
    var onClick: (() -> Void)?

    init(title: String, identifier: String, font: NSFont, color: NSColor, background: NSColor?, radius: CGFloat) {
        super.init(frame: .zero)
        self.identifier = NSUserInterfaceItemIdentifier(identifier)
        isBordered = false
        wantsLayer = true
        focusRingType = .none
        attributedTitle = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: color])
        layer?.backgroundColor = background?.cgColor
        layer?.cornerRadius = radius
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("FlatButton is made in code")
    }

    @objc private func fire() {
        onClick?()
    }
}

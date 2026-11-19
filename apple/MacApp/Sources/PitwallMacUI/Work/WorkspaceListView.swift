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

    override public func layout() {
        super.layout()
        scrollView.frame = bounds
        let width = bounds.width
        content.frame = NSRect(x: 0, y: 0, width: width, height: max(contentHeight(), bounds.height))

        var y = Layout.topPadding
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
        var height = Layout.topPadding + Layout.bottomPadding
        for block in blocks {
            height += block.gapBefore + block.height
        }
        return height
    }

    private func send(_ action: WorkspaceListAction) {
        onAction?(action)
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

// MARK: - Part 8 (card A805)

/// The rows of workspaces that move or moved (CONTRACTS-8.md section 9).
/// `WorkspaceList` (PitwallKit) gives them the status `other`; these give
/// them their line, their menu, and say that they are read-only.
public enum WorkspaceMoveRows {
    /// The line of a row: for `MOVED`, "On <name>" with the name of the
    /// record whose `Welcome.host_id` is `moved_to_host_id` (`hostName`),
    /// else "On another host"; for `MOVING`, "Moving"; `nil` for any other
    /// state.
    public static func detail(_ workspace: PWWorkspace, hostName: (String) -> String?) -> String? {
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
    public static func isReadOnly(_ workspace: PWWorkspace) -> Bool {
        workspace.state == .moving || workspace.state == .moved
    }

    /// `sections` with the line of each row of a workspace in `MOVING` or
    /// `MOVED` (`detail`). Nothing else changes.
    public static func apply(_ sections: [OrganizationSection], workspaces: [PWWorkspace], hostName: (String) -> String?) -> [OrganizationSection] {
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
    public static func movedItems(_ workspace: PWWorkspace, hostName: String?, connected: Bool) -> [MovedRowItem] {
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

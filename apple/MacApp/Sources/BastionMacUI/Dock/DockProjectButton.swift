import AppKit
import BastionKit

/// The workspace shown in the title, independent of the Sidebar's machine and project filters.
@MainActor
final class DockProjectButton: HoverControl {
    struct Destination: Equatable {
        let id: AgentsProject.ID
        let workspaceID: String
        let name: String
        let port: String
        let face: ProjectFace
    }

    private let style: StyleModel
    private(set) var project: Destination?
    private var pressed: Destination?
    private var showsMark = false
    private(set) var leadingWidth: CGFloat = 0
    private var portX: CGFloat = 0

    init(style: StyleModel) {
        self.style = style
        super.init()
        identifier = NSUserInterfaceItemIdentifier("dock.project")
        focusRingType = .exterior
        isHidden = true
        onPress = { [weak self] in _ = self?.open() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func destination(_ root: DockRootView) -> Destination? {
        guard let owner = window?.windowController as? DockWindowController, owner.dashboard != nil,
              root.isBranch, let selection = owner.work?.selected, !selection.hostID.isEmpty,
              let project = selection.project, !project.projectID.isEmpty, !project.name.isEmpty, !project.chief,
              !selection.workspace.workspaceID.isEmpty, selection.workspace.projectID == project.projectID,
              NeedsYouWorkState.counts(selection.workspace),
              root.title == WorkspaceHeader.title(selection.workspace), root.branch == selection.workspace.branch,
              root.detail == DockRootView.detail(of: selection) else { return nil }
        let port = selection.workspace.portBase
        return Destination(id: .init(hostID: selection.hostID, projectID: project.projectID),
                           workspaceID: selection.workspace.workspaceID, name: project.name, port: port == 0 ? "" : ":\(port)",
                           face: ProjectFace.of(project) ?? ProjectFace.letter(of: project.name))
    }

    func follow(_ root: DockRootView) {
        let next = destination(root)
        guard project != next else { return }
        retireLink()
        project = next
        toolTip = next.map { "\($0.name): its repositories and tools" }
        setAccessibilityLabel(next.map { "Open project \($0.name) in Home" })
        needsDisplay = true
        root.needsLayout = true
        root.needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        // A host update during button tracking must not retarget the mouse-up.
        guard let project, (window?.firstResponder as? NSTextView)?.isFieldEditor != true else { return }
        pressed = project
        defer { pressed = nil }
        super.mouseDown(with: event)
    }

    override func accessibilityPerformPress() -> Bool { open() }

    private func retireLink() {
        guard let owner = window?.windowController as? DockWindowController else { return }
        let center = owner.root.commandCenter
        if center.linkHighlight?.superview === self || owner.palette.isOpen { center.endLink() }
    }

    override func viewDidHide() {
        super.viewDidHide()
        retireLink()
    }

    override var isEnabled: Bool {
        didSet { if oldValue && !isEnabled { retireLink() } }
    }

    func linkProject(in owner: DockWindowController) -> Destination? {
        guard let window, owner.window === window, !window.isMiniaturized, NSApp.modalWindow == nil,
              window.contentView === owner.root, superview === owner.root, owner.root.projectButton === self,
              alphaValue > 0, !bounds.isEmpty, owner.root.bounds.contains(frame), isCurrent(in: owner),
              !PageCover.isCovered(self) else { return nil }
        return project
    }

    private func isCurrent(in owner: DockWindowController) -> Bool {
        guard !isHiddenOrHasHiddenAncestor, isEnabled, let project, pressed == nil || pressed == project,
              let window, window.windowController === owner, let dashboard = owner.dashboard,
              !owner.root.isHome, owner.root.chiefHost == nil, !owner.chief.isOn,
              window.attachedSheet == nil, !owner.root.hasSheet,
              owner.dock.draggedPanel == nil, owner.dock.renaming == nil,
              destination(owner.root) == project, let work = NeedsYouWork.of(dashboard.model) else { return false }
        if let panel = owner.workShell?.view.list as? WorkPanelView,
           panel.sidebar.workspacePress != nil || panel.sidebar.ownerForm != nil ||
           panel.sidebar.renamer.field != nil || panel.list.renamer.field != nil { return false }
        let hosts = work.source.hosts().filter { $0.chip.id == project.id.hostID }
        guard hosts.count == 1, let host = hosts.first,
              !HomeProjectSummary.unavailable(host: project.id.hostID, machines: work.source.machines()) else { return false }
        let state = WorkController.withoutChief(host.work)
        let spaces = state.workspaces.filter { $0.workspaceID == project.workspaceID }
        let projects = state.projects.filter { $0.projectID == project.id.projectID }
        guard projects.count == 1, projects.first?.name == project.name,
              spaces.count == 1, let space = spaces.first, space.projectID == project.id.projectID,
              NeedsYouWorkState.counts(space) else { return false }

        return true
    }

    private func open() -> Bool {
        guard let project, let owner = window?.windowController as? DockWindowController,
              !owner.palette.isOpen, (window?.firstResponder as? NSTextView)?.isFieldEditor != true,
              isCurrent(in: owner) else { return false }
        owner.showProjectInHome(project.id)
        return owner.home.isOn
    }

    private func line(_ value: String) -> NSAttributedString {
        PaletteText.line(value, style.tokens.font(DockMetrics.branchFont), Theme.List.mute)
    }

    var portWidth: CGFloat {
        guard let project, !project.port.isEmpty else { return 0 }
        return PaletteText.width(line(project.port))
    }

    /// Keep the port separate from the button. Drop the mark before shortening a name that already fits.
    func place(detail: CGRect?, end: CGFloat) {
        leadingWidth = 0
        guard let detail, let project else {
            frame = .zero
            isHidden = true
            return
        }
        let gap = DockMetrics.branchSpacing
        let port = portWidth
        let room = end - detail.minX - port - (port == 0 ? 0 : gap)
        let name = PaletteText.width(line(project.name))
        let mark = SidebarMetrics.iconBox + gap
        let prefix = name + mark + gap + PaletteText.width(line("/")) + gap
        if detail.minX + prefix + port <= end {
            leadingWidth = prefix
        }
        showsMark = leadingWidth > 0 || room >= name + mark
        let width = min(room, name + (showsMark ? mark : 0))
        let side = DockMetrics.headerButton
        isHidden = width < min(name, side)
        let x = leadingWidth > 0 ? DockMetrics.titleLead : detail.minX
        frame = isHidden ? .zero : CGRect(x: x, y: (DockMetrics.titleBar - side) / 2, width: width, height: side)
        portX = leadingWidth > 0 ? detail.minX + leadingWidth : frame.maxX + gap
    }

    /// Drawn in the title's coordinates, beyond the button's hit area.
    func drawSeparators(portOffset: CGFloat = 0) {
        if leadingWidth > 0 {
            PaletteText.draw(line("/"), x: frame.maxX + DockMetrics.branchSpacing, midY: frame.midY)
        }
        guard let project, !project.port.isEmpty else { return }
        PaletteText.draw(line(project.port), x: portX + portOffset, midY: frame.midY)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let project else { return }
        let tokens = style.tokens
        let active = isHovered || isHighlighted
        if active {
            tokens.text.color(isHighlighted ? tokens.pressAlpha : tokens.tintAlpha).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: DockMetrics.headerButtonRadius, yRadius: DockMetrics.headerButtonRadius).fill()
        }
        var x = bounds.minX
        if showsMark {
            let image = ProjectIconRender.image(of: project.face, side: SidebarMetrics.glyph)
            let rect = CGRect(x: (SidebarMetrics.iconBox - image.size.width) / 2, y: (bounds.height - image.size.height) / 2,
                              width: image.size.width, height: image.size.height)
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            x += SidebarMetrics.iconBox + DockMetrics.branchSpacing
        }
        let label = PaletteText.line(project.name, tokens.font(DockMetrics.branchFont), active ? tokens.text.color() : Theme.List.mute)
        PaletteText.draw(label, x: x, midY: bounds.midY, width: bounds.maxX - x)
    }
}

extension DockWindowController {
    func showProjectInHome(_ id: AgentsProject.ID) {
        guard let dashboard, !root.hasSheet else { return }
        dashboard.model.titleProject = id
        if dashboard.model.page != .overview { dashboard.model.page = .overview }
        home.show(page: nil)
    }
}

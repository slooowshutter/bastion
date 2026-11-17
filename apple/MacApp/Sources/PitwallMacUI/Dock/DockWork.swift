import AppKit
import PitwallKit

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

    /// The tab Workspaces. A tool: it sits back on `frame`, as design 15's
    /// panel sits on its `surface`.
    var panel: DockPanel {
        DockPanel(id: Self.panelID, title: "Workspaces", view: view)
    }

    /// Joins the dock, its title bar and the controller: each change of the
    /// work draws here (`render`), and it draws once now.
    func join(_ dock: DockView, root: DockRootView, work: WorkController) {
        self.dock = dock
        self.root = root
        self.work = work
        work.changed = { [weak self] in self?.render() }
        render()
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
        root?.show(title: selected.map(WorkspaceHeader.title) ?? "", branch: selected?.branch ?? "")
        work.render()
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
    func setPanel(_ view: NSView?, width: CGFloat) {
        self.view.setList(view)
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
/// whole tab, and at its foot, under a line, the bar of the selected
/// workspace while it is not ready (setting up, failed, archiving).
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
            if let view { addSubview(view) }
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
        let foot = bar == nil ? 0 : barHeight + DockMetrics.line
        list?.frame = CGRect(x: 0, y: 0, width: bounds.width + Self.panelEdge, height: max(0, bounds.height - foot))
        bar?.frame = CGRect(x: 0, y: bounds.height - barHeight, width: bounds.width, height: barHeight)
    }

    /// The line between the list and the bar.
    override func draw(_ dirtyRect: NSRect) {
        guard bar != nil else { return }
        Theme.Color.line.setFill()
        CGRect(x: 0, y: bounds.height - barHeight - DockMetrics.line, width: bounds.width, height: DockMetrics.line).fill(using: .sourceOver)
    }
}

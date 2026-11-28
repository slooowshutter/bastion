import AppKit
import PitwallKit

// Part 22, card A2206 (CONTRACTS-22.md 6.2). Home's place in the window, the
// web's `v11-graphite-dock.tsx` 1708-1733: everything right of the Sidebar's
// group (left of it when the owner moved the Sidebar to the right), over the
// dock, from the top of the groups to their bottom; the whole room of the
// groups with no Sidebar on the screen. The workspace's tabs, tools and
// terminals wait behind it as they were. It holds the Dashboard's one view
// while Home is on, so a page never shows twice and the page picked here is
// the page of the tab.

/// The sizes of Home, with the web's values.
enum HomeMetrics {
    /// The house in the title bar (`House size={15}`), before "Home" (`gap-2`).
    static let glyph: CGFloat = 15
    static let titleGap: CGFloat = 8
    /// The page row in the Notion layout (`shell.tsx`, `pl-6 pr-[9px]`): its first word 24 from the left edge, the pill
    /// at its right 9 from the right one, as far as from the top of the row.
    static let pageRowLead: CGFloat = 24
    static let pageRowTrail: CGFloat = 9
}

/// The words of Home.
enum HomeText {
    static let title = "Home"
    static let needsYou = "Home: Needs you"

    /// What the house button says: "Home", or the way back to the workspace while Home is on (the web's label).
    static func button(homeOn: Bool, workspace: String) -> String {
        homeOn && !workspace.isEmpty ? "Back to \(workspace)" : title
    }
}

/// Home on the screen: a panel beside the Sidebar, over the dock, under the window's sheets and the command bar.
@MainActor
final class HomeStage: NSView, DockRootOverlay {
    static let id = "home.stage"

    private weak var dock: DockView?
    private let style: StyleModel
    private let edges = DockGroupEdges()
    /// The Dashboard's view while Home holds it.
    private(set) weak var content: NSView?
    /// Called once Home moved or changed its size in the window: the cards of "Needs you" wait their delay anew.
    var onMove: (() -> Void)?

    init(dock: DockView, style: StyleModel) {
        self.dock = dock
        self.style = style
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
        // Its corners cut the page, as a group's do.
        wantsLayer = true
        layer?.masksToBounds = true
        addSubview(edges)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(HomeText.title)
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    /// The keyboard comes here when Home shows: none of it goes to a view Home covers.
    override var acceptsFirstResponder: Bool { true }

    @objc private func styleChanged(_ note: Notification) {
        applyColors()
        place()
    }

    /// Takes the Dashboard's view out of its tab, if it is there, and shows it.
    func hold(_ view: NSView) {
        view.removeFromSuperview()
        view.frame = bounds
        addSubview(view, positioned: .below, relativeTo: edges)
        content = view
        applyColors()
        needsLayout = true
    }

    /// Lets the Dashboard's view go: its tab, when it is open, takes it back at the dock's next placing.
    func release() {
        content?.removeFromSuperview()
        content = nil
    }

    func place(in bounds: CGRect) {
        place()
    }

    /// Its frame beside the Sidebar, as the dock places its groups now.
    func place() {
        guard let dock, let parent = superview else { return }
        let rect = dock.convert(Self.rect(in: dock), to: parent)
        guard rect != frame else { return }
        let moved = !frame.isEmpty
        frame = rect
        if moved { onMove?() }
    }

    /// Where Home goes in `dock`: the room of the groups (`rootRect`) right of the Sidebar's group, past the space
    /// between groups, or left of it when the Sidebar is nearer the right edge. With no Sidebar on the screen (its tab
    /// closed, behind another tab of its group, or behind a maximized group) and with no room beside it (its group
    /// maximized), the whole room.
    static func rect(in dock: DockView) -> CGRect {
        let room = dock.rootRect
        guard let side = sidebarRect(in: dock) else { return room }
        let gap = dock.tokens.groupGap
        let rect =
            side.minX - room.minX < room.maxX - side.maxX
            ? CGRect(x: side.maxX + gap, y: room.minY, width: room.maxX - side.maxX - gap, height: room.height)
            : CGRect(x: room.minX, y: room.minY, width: side.minX - gap - room.minX, height: room.height)
        return rect.width > 0 ? rect : room
    }

    /// The group of the Sidebar, in `dock`, while the Sidebar is the tab in front there and the group shows.
    static func sidebarRect(in dock: DockView) -> CGRect? {
        guard let id = sidebarGroup(in: dock) else { return nil }
        return dock.placement.rect(of: id)
    }

    /// The id of the group whose tab in front is the Sidebar (the Classic list in that layout).
    static func sidebarGroup(in dock: DockView) -> String? {
        guard let group = dock.model.group(holding: DockWorkShell.panelID), group.active == DockWorkShell.panelID else { return nil }
        return group.id
    }

    private func applyColors() {
        let tokens = style.tokens
        layer?.cornerRadius = tokens.flush ? 0 : tokens.panelRadius
        edges.tokens = tokens
        edges.needsDisplay = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        content?.frame = bounds
        edges.frame = bounds
    }

    override func draw(_ dirtyRect: NSRect) {
        // The pages' own ground, until the page draws over it.
        style.tokens.work.color().setFill()
        bounds.fill()
    }
}

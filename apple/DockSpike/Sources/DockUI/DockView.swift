import AppKit
import DockModel
import PitwallKit

/// Where a dragged tab would land.
public enum DropTarget: Equatable, Sendable {
    /// Into the tab bar of a group, at this index.
    case tabs(group: String, index: Int)
    /// Into a group, at the end of its tabs.
    case center(String)
    /// Into a new group on this side of a group.
    case edge(String, Edge)
}

/// The dock: the layout drawn as groups, the sashes between them, and the
/// drag of a tab from one place to another. It draws what `model` holds and
/// changes it only through the model's operations.
@MainActor
public final class DockView: NSView {
    private struct TabDrag {
        let panel: String
        let source: String
        /// Where the pointer holds the tab, from the tab's top left.
        let grab: CGPoint
        let size: CGSize
        var pointer: CGPoint
        var target: DropTarget?
    }

    public private(set) var model: Layout
    public var style: StyleTokens {
        didSet { place() }
    }
    /// Called after each change that the person made, so it can be saved.
    public var onChange: ((Layout) -> Void)?
    public private(set) var placement = Placement()
    private var groupViews: [String: GroupView] = [:]
    private let overlay = DropOverlay()
    private var drag: TabDrag?
    private var sashDrag: (sash: Sash, start: Layout, from: CGPoint)?

    public init(layout: Layout, style: StyleTokens) {
        self.model = layout
        self.style = style
        super.init(frame: .zero)
        addSubview(overlay)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override public var isFlipped: Bool { true }

    /// The room of the groups: apart, they keep the gap from the window's
    /// edges too; flush, they meet the title bar on a line (as the web does).
    public var rootRect: CGRect {
        style.flush
            ? CGRect(x: 0, y: Metrics.line, width: bounds.width, height: bounds.height - Metrics.line)
            : CGRect(x: style.gap, y: 0, width: bounds.width - style.gap * 2, height: bounds.height - style.gap)
    }

    /// The panel being dragged, if a drag is on.
    public var draggedPanel: String? { drag?.panel }
    /// Where the dragged tab would land now.
    public var dropTarget: DropTarget? { drag?.target }

    // MARK: Changes

    /// Applies one operation of the model, then draws and reports the result.
    public func change(_ body: (inout Layout) -> Void) {
        var next = model
        body(&next)
        guard next != model else { return }
        model = next
        place()
        onChange?(model)
    }

    /// Goes back to the default layout.
    public func reset() {
        change { $0 = Panels.standard(size: rootRect.size, gap: style.groupGap) }
    }

    func toggleMaximize(_ group: String) {
        change { layout in
            if layout.maximized == nil { layout.maximize(group) } else { layout.restore() }
        }
    }

    // MARK: Placing

    override public func layout() {
        super.layout()
        place()
    }

    private func place() {
        placement = model.placement(in: rootRect, gap: style.groupGap)
        let shown = Set(placement.groups.map(\.id))
        for (id, view) in groupViews where !shown.contains(id) {
            view.removeFromSuperview()
            groupViews[id] = nil
        }
        for placed in placement.groups {
            guard let group = model.group(placed.id) else { continue }
            let view = groupViews[placed.id] ?? {
                let view = GroupView(group: group, style: style)
                view.dock = self
                addSubview(view, positioned: .below, relativeTo: overlay)
                groupViews[placed.id] = view
                return view
            }()
            view.frame = placed.rect
            view.update(group, style: style)
        }
        overlay.frame = bounds
        overlay.style = style
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    /// The tabs of the group `id`, in this view.
    public func tabRects(of id: String) -> [CGRect] {
        guard let view = groupViews[id] else { return [] }
        return view.tabRects.map { view.convert($0, to: self) }
    }

    // MARK: Drawing

    override public func draw(_ dirtyRect: NSRect) {
        if style.flush {
            // The 1-point spaces between flush groups show the line.
            style.frame.color().setFill()
            bounds.fill()
            style.lineColor.setFill()
            bounds.fill(using: .sourceOver)
            return
        }
        style.window.color().setFill()
        bounds.fill()
        // The shadows under groups apart (the outer items of `panelShadow`).
        for placed in placement.groups {
            Depth.outer(style.panelShadow, of: placed.rect, radius: style.panelRadius, fill: style.window.color())
        }
    }

    // MARK: Sashes

    private func grabRect(_ sash: Sash) -> CGRect {
        let row = sash.axis == .row
        let thin = row ? sash.rect.width : sash.rect.height
        let grow = max(0, Metrics.sashGrab - thin) / 2
        return sash.rect.insetBy(dx: row ? -grow : 0, dy: row ? 0 : -grow)
    }

    private func sash(at point: CGPoint) -> Sash? {
        placement.sashes.first { grabRect($0).contains(point) }
    }

    override public func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if bounds.contains(local), sash(at: local) != nil { return self }
        return super.hitTest(point)
    }

    override public func resetCursorRects() {
        for sash in placement.sashes {
            addCursorRect(grabRect(sash), cursor: sash.axis == .row ? .resizeLeftRight : .resizeUpDown)
        }
    }

    override public func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let sash = sash(at: point) else { return }
        sashDrag = (sash, model, point)
    }

    override public func mouseDragged(with event: NSEvent) {
        guard let (sash, start, from) = sashDrag else { return }
        let point = convert(event.locationInWindow, from: nil)
        let moved = sash.axis == .row ? point.x - from.x : point.y - from.y
        var next = start
        next.resize(at: sash.path, sash: sash.index, by: moved / sash.length, minimum: Metrics.minGroup / sash.length)
        model = next
        place()
    }

    override public func mouseUp(with event: NSEvent) {
        guard sashDrag != nil else { return }
        sashDrag = nil
        onChange?(model)
    }

    // MARK: Dragging a tab

    func beginDrag(panel: String, from group: String, grab: CGPoint, size: CGSize, at point: CGPoint) {
        drag = TabDrag(panel: panel, source: group, grab: grab, size: size, pointer: point, target: nil)
        groupViews[group]?.needsDisplay = true
        moveDrag(to: point)
    }

    func moveDrag(to point: CGPoint) {
        guard var current = drag else { return }
        current.pointer = point
        current.target = target(at: point, source: current.source)
        drag = current
        overlay.highlight = current.target.flatMap(highlight)
        overlay.ghost = (Panels.named(current.panel), CGRect(origin: CGPoint(x: point.x - current.grab.x, y: point.y - current.grab.y), size: current.size))
        overlay.needsDisplay = true
    }

    func endDrag(at point: CGPoint) {
        moveDrag(to: point)
        guard let done = drag else { return }
        cancelDrag()
        switch done.target {
        case .tabs(let group, let index): change { $0.move(done.panel, to: group, at: index) }
        case .center(let group): change { $0.move(done.panel, to: group, at: Int.max) }
        case .edge(let group, let edge): change { $0.move(done.panel, to: group, edge: edge) }
        case nil: return
        }
    }

    func cancelDrag() {
        if let source = drag?.source { groupViews[source]?.needsDisplay = true }
        drag = nil
        overlay.highlight = nil
        overlay.ghost = nil
        overlay.needsDisplay = true
    }

    /// Over a tab bar: into it, before the tab under the pointer, or at the
    /// end past the last one. Over a group: an edge zone splits it, the middle joins it.
    /// A group's own middle, or any of its edges when the dragged tab is its
    /// only one, is no target: dropping there would change nothing.
    private func target(at point: CGPoint, source: String) -> DropTarget? {
        guard let placed = placement.groups.first(where: { $0.rect.contains(point) }), let group = model.group(placed.id) else { return nil }
        let rect = placed.rect
        if point.y < rect.minY + style.tabBar {
            let index = tabRects(of: placed.id).firstIndex { point.x < $0.maxX } ?? group.tabs.count
            return .tabs(group: placed.id, index: index)
        }
        let own = placed.id == source
        let content = CGRect(x: rect.minX, y: rect.minY + style.tabBar, width: rect.width, height: rect.height - style.tabBar)
        let across = (point.x - content.minX) / content.width
        let down = (point.y - content.minY) / content.height
        let near = [(Edge.left, across), (.right, 1 - across), (.top, down), (.bottom, 1 - down)]
            .filter { $0.1 < Metrics.edgeZone }
            .min { $0.1 < $1.1 }
        if let edge = near?.0 { return own && group.tabs.count == 1 ? nil : .edge(placed.id, edge) }
        return own ? nil : .center(placed.id)
    }

    /// What lights up for a target, as Dockview shows it: the whole group to
    /// join it, the half on the side of an edge, or the tab it goes before.
    public func highlight(for target: DropTarget) -> CGRect? {
        switch target {
        case .center(let id):
            return placement.rect(of: id)
        case .edge(let id, let edge):
            guard let rect = placement.rect(of: id) else { return nil }
            let half = CGSize(width: (rect.width / 2).rounded(), height: (rect.height / 2).rounded())
            switch edge {
            case .left: return CGRect(x: rect.minX, y: rect.minY, width: half.width, height: rect.height)
            case .right: return CGRect(x: rect.maxX - half.width, y: rect.minY, width: half.width, height: rect.height)
            case .top: return CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: half.height)
            case .bottom: return CGRect(x: rect.minX, y: rect.maxY - half.height, width: rect.width, height: half.height)
            }
        case .tabs(let id, let index):
            let tabs = tabRects(of: id)
            if tabs.indices.contains(index) { return tabs[index] }
            guard let rect = placement.rect(of: id), let last = tabs.last else { return nil }
            // After the last tab: the rest of the bar.
            return CGRect(x: last.maxX, y: last.minY, width: max(0, rect.maxX - last.maxX - style.spec.tabMarginBlock), height: last.height)
        }
    }
}

/// Drawn over the groups and never hit: the drop target and the dragged tab.
@MainActor
final class DropOverlay: NSView {
    var style = StyleTokens.of("graphite")
    var highlight: CGRect?
    var ghost: (panel: Panel, rect: CGRect)?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        if let highlight {
            let radius = min(Metrics.dropRadius, style.panelRadius)
            let shape = NSBezierPath(roundedRect: highlight.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
            style.text.color(Metrics.dropFillAlpha).setFill()
            shape.fill()
            style.text.color(Metrics.dropBorderAlpha).setStroke()
            shape.lineWidth = Metrics.line
            shape.stroke()
        }
        guard let ghost else { return }
        let context = NSGraphicsContext.current?.cgContext
        context?.saveGState()
        context?.setAlpha(Metrics.ghostAlpha)
        context?.beginTransparencyLayer(auxiliaryInfo: nil)
        // It lifts off the dock as a card does (`cardShadow`).
        let radius = style.corner(style.spec.tabRadius, height: ghost.rect.height)
        Depth.outer(style.cardShadow, of: ghost.rect, radius: radius, fill: style.raised.color())
        TabArt(style: style).draw(ghost.panel, in: ghost.rect, front: true, hover: false, close: false, closeHover: false, surface: style.raised.color())
        Depth.inner(style.cardShadow, of: ghost.rect, radius: radius)
        context?.endTransparencyLayer()
        context?.restoreGState()
    }
}

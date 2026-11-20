import AppKit
import PitwallKit

/// One group: its tab bar, and the view of the panel in front under it. A
/// click on a tab brings it to the front; a press that moves starts a drag,
/// which the dock runs, and leaves the tab in front as it was (as Dockview
/// does). A double click on a tab maximizes the group, or restores it.
@MainActor
final class DockGroupView: NSView {
    private enum Spot: Equatable {
        case tab(Int), close(Int), plus
    }

    private enum Press {
        case tab(panel: String, at: CGPoint, rect: CGRect)
        case close(String)
        case plus
    }

    private(set) var group: DockGroup
    private var tokens: StyleTokens
    weak var dock: DockView?
    /// Each tab's room, in this view.
    private(set) var tabRects: [CGRect] = []
    private(set) var plusRect = CGRect.zero
    /// The view of the panel in front, while it is in this group.
    private(set) weak var shown: NSView?
    private let edges = DockGroupEdges()
    private var hover: Spot? { didSet { if hover != oldValue { needsDisplay = true } } }
    private var press: Press?
    /// Card A925. The turning arc of each tab whose chat's agent works, by panel.
    private var spinners: [String: DockTabSpinner] = [:]

    init(group: DockGroup, tokens: StyleTokens) {
        self.group = group
        self.tokens = tokens
        super.init(frame: .zero)
        // The corners of the group also cut the panel's view on the screen.
        wantsLayer = true
        layer?.masksToBounds = true
        addSubview(edges)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The room of the panel's view: all of the group under the tab bar.
    var contentRect: CGRect {
        CGRect(x: 0, y: tokens.tabBar, width: bounds.width, height: max(0, bounds.height - tokens.tabBar))
    }

    /// Card A918. The room that a terminal in this group has: the content
    /// under the paddings of a terminal (`DockSurfaceView.place`).
    var terminalRoom: CGSize? {
        let room = CGSize(
            width: contentRect.width - 2 * Theme.Metric.terminalPaddingX,
            height: contentRect.height - Theme.Metric.terminalPaddingTop - Theme.Metric.terminalPaddingBottom)
        return room.width > 0 && room.height > 0 ? room : nil
    }

    /// Takes the group and the tokens as they are now, and shows `front`,
    /// the view of the tab in front.
    func update(_ group: DockGroup, tokens: StyleTokens, front: NSView?) {
        self.group = group
        self.tokens = tokens
        guard let dock else { return }
        let art = DockTabArt(tokens: tokens)
        let spec = tokens.spec
        let block = tokens.tabBlock
        let height = tokens.tabBar - DockMetrics.line - block * 2
        var x = block
        tabRects = group.tabs.map { id in
            x += spec.tabMarginInline
            let width = dock.panel(id).map { art.width(of: $0, front: id == group.active) } ?? 0
            let rect = CGRect(x: x, y: block, width: width, height: height)
            x = rect.maxX + spec.tabMarginInline
            return rect
        }
        // Tabs that do not fit run under the "+", which stays in the bar.
        let side = DockMetrics.plusButton
        let plusX = min(x + DockMetrics.plusLead, bounds.width - side - DockMetrics.plusLead)
        plusRect = CGRect(x: plusX, y: ((tokens.tabBar - DockMetrics.line - side) / 2).rounded(), width: side, height: side)
        show(front)
        layer?.cornerRadius = tokens.panelRadius
        edges.frame = bounds
        edges.tokens = tokens
        edges.needsDisplay = true
        needsDisplay = true
        placeSpinners()
    }

    /// Card A925. Where the arc of the tab at `index` turns, as a view over
    /// the tab. `nil` when its chat's agent does not work, and where the
    /// tab cannot show a view: its close button covers its mark (a hovered
    /// tab not in front), or the "+" cuts it. The art draws a still arc in
    /// the second case.
    private func turningRect(_ index: Int) -> CGRect? {
        guard let dock, tabRects.indices.contains(index), let panel = dock.panel(group.tabs[index]), panel.mark == .working,
            let box = DockTabArt(tokens: tokens).markRect(of: panel, in: tabRects[index])
        else { return nil }
        let front = group.tabs[index] == group.active
        let covered = !front && (hover == .tab(index) || hover == .close(index))
        let cut = (tabRects.last?.maxX ?? 0) > tabsEnd ? tabsEnd - DockMetrics.fade : tabsEnd
        return covered || box.maxX > cut ? nil : box
    }

    /// Card A925. An arc for each tab whose chat's agent works, none for
    /// the others.
    private func placeSpinners() {
        var working: Set<String> = []
        for (index, id) in group.tabs.enumerated() where tabRects.indices.contains(index) && dock?.panel(id)?.mark == .working {
            working.insert(id)
            guard spinners[id] == nil else { continue }
            let spinner = DockTabSpinner(tokens: tokens)
            spinners[id] = spinner
            addSubview(spinner, positioned: .below, relativeTo: edges)
        }
        for (id, spinner) in spinners where !working.contains(id) {
            spinner.removeFromSuperview()
            spinners[id] = nil
        }
        showSpinners()
    }

    /// Card A925. Each arc over its tab where it can turn (`turningRect`),
    /// as quiet as its tab while it is dragged; hidden elsewhere.
    private func showSpinners() {
        for (index, id) in group.tabs.enumerated() {
            guard let spinner = spinners[id] else { continue }
            let box = turningRect(index)
            spinner.isHidden = box == nil
            if let box { spinner.frame = box }
            spinner.tokens = tokens
            spinner.alphaValue = id == dock?.draggedPanel ? DockMetrics.draggedTabAlpha : 1
        }
    }

    /// The arcs follow the pointer and a drag, which draw the bar again.
    override func viewWillDraw() {
        showSpinners()
        super.viewWillDraw()
    }

    /// Puts `view` under the tab bar, and takes the view shown before out
    /// of the window. That one stays alive: the dock holds it. A field being
    /// edited in it ends its editing and keeps its text (AppKit does that).
    func show(_ view: NSView?) {
        if let shown, shown !== view, shown.superview === self { shown.removeFromSuperview() }
        if let view {
            if view.superview !== self { addSubview(view, positioned: .below, relativeTo: edges) }
            view.frame = contentRect
        }
        shown = view
    }

    /// The color of what the panel in front shows: the work is lit, the tools sit back.
    private var surface: NSColor {
        (dock?.panel(group.active)?.isWork == true ? tokens.work : tokens.frame).color()
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let radius = tokens.panelRadius
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).addClip()
        surface.setFill()
        bounds.fill()
        tokens.frame.color().setFill()
        CGRect(x: 0, y: 0, width: bounds.width, height: tokens.tabBar).fill()
        if tokens.tabLine {
            tokens.lineColor.setFill()
            CGRect(x: 0, y: tokens.tabBar - DockMetrics.line, width: bounds.width, height: DockMetrics.line).fill(using: .sourceOver)
        }
        drawTabs()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawTabs() {
        guard let dock else { return }
        let art = DockTabArt(tokens: tokens)
        let dragged = dock.draggedPanel
        let surface = surface
        NSGraphicsContext.saveGraphicsState()
        // The underline of a tab in front lies on the line of the bar.
        CGRect(x: 0, y: 0, width: tabsEnd, height: tokens.tabBar).clip()
        for (index, rect) in tabRects.enumerated() where rect.minX < tabsEnd {
            let id = group.tabs[index]
            guard let panel = dock.panel(id) else { continue }
            let front = id == group.active
            let hovered = hover == .tab(index) || hover == .close(index)
            NSGraphicsContext.saveGraphicsState()
            // The tab on its way elsewhere stays, quieter, until it lands.
            if id == dragged { NSGraphicsContext.current?.cgContext.setAlpha(DockMetrics.draggedTabAlpha) }
            art.draw(
                panel, in: rect, front: front, hover: hovered, close: front || hovered, closeHover: hover == .close(index), surface: surface,
                turning: turningRect(index) != nil)
            NSGraphicsContext.restoreGraphicsState()
        }
        // Tabs cut by the "+" dissolve into the bar, as long text does on the web.
        if let last = tabRects.last, last.maxX > tabsEnd {
            let frame = tokens.frame.color()
            NSGradient(starting: frame.withAlphaComponent(0), ending: frame)?
                .draw(in: CGRect(x: tabsEnd - DockMetrics.fade, y: 0, width: DockMetrics.fade, height: tokens.tabBar - DockMetrics.line), angle: 0)
        }
        NSGraphicsContext.restoreGraphicsState()
        if hover == .plus {
            let corner = tokens.corner(tokens.spec.buttonRadius, height: plusRect.height)
            tokens.text.color(tokens.tintAlpha).setFill()
            NSBezierPath(roundedRect: plusRect, xRadius: corner, yRadius: corner).fill()
        }
        DockGlyph.plus.draw(in: plusRect, size: DockMetrics.plusGlyph, color: (hover == .plus ? tokens.text : tokens.soft).color())
    }

    // MARK: The pointer

    /// Where the visible tabs end: before the "+".
    private var tabsEnd: CGFloat { plusRect.minX - DockMetrics.plusLead }

    /// The place in the tab bar for a tab dropped at `point`: before the tab
    /// under it, or at the end over the "+". Nil off the tabs and the "+".
    func tabSlot(at point: CGPoint) -> Int? {
        guard point.y >= 0, point.y < tokens.tabBar else { return nil }
        if plusRect.contains(point) { return group.tabs.count }
        guard point.x < tabsEnd else { return nil }
        return tabRects.firstIndex { point.x < $0.maxX }
    }

    /// What is under `point`. The close button of a tab counts only where it
    /// shows: on the tab in front and on the hovered one. `hovering` is for
    /// the pointer that moves, which hovers the tab it is on.
    private func spot(at point: CGPoint, hovering: Bool = false) -> Spot? {
        if plusRect.contains(point) { return .plus }
        guard point.x < tabsEnd, let index = tabRects.firstIndex(where: { $0.contains(point) }) else { return nil }
        let shows = hovering || group.tabs[index] == group.active || hover == .tab(index) || hover == .close(index)
        return shows && DockTabArt(tokens: tokens).closeRect(in: tabRects[index]).contains(point) ? .close(index) : .tab(index)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        hover = dock?.draggedPanel == nil ? spot(at: convert(event.locationInWindow, from: nil), hovering: true) : nil
    }

    override func mouseExited(with event: NSEvent) {
        hover = nil
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        window?.makeFirstResponder(self)
        press = nil
        switch spot(at: point) {
        case .plus:
            press = .plus
        case .close(let index):
            press = .close(group.tabs[index])
        case .tab(let index):
            if event.clickCount == 2 {
                dock?.toggleMaximize(group.id)
                return
            }
            press = .tab(panel: group.tabs[index], at: point, rect: tabRects[index])
        case nil:
            return
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dock else { return }
        let point = convert(event.locationInWindow, from: nil)
        if dock.draggedPanel != nil {
            dock.moveDrag(to: convert(point, to: dock))
            return
        }
        guard case .tab(let panel, let start, let rect) = press, hypot(point.x - start.x, point.y - start.y) >= DockMetrics.dragThreshold else { return }
        // The press is a drag now, not a click: a release after Escape does nothing.
        press = nil
        dock.beginDrag(panel: panel, from: group.id, grab: CGPoint(x: start.x - rect.minX, y: start.y - rect.minY), size: rect.size, at: convert(point, to: dock))
    }

    override func mouseUp(with event: NSEvent) {
        guard let dock else { return }
        let point = convert(event.locationInWindow, from: nil)
        let pressed = press
        press = nil
        if dock.draggedPanel != nil {
            dock.endDrag(at: convert(point, to: dock))
            return
        }
        switch pressed {
        case .close(let panel) where spot(at: point) == .close(group.tabs.firstIndex(of: panel) ?? -1):
            dock.change { $0.close(panel) }
        case .tab(let panel, _, _):
            dock.change(using: panel) { $0.activate(panel) }
        case .plus where plusRect.contains(point):
            showMenu()
        default:
            return
        }
    }

    override func keyDown(with event: NSEvent) {
        // Escape cancels a drag, as in Dockview and VS Code.
        if event.keyCode == 53, let dock, dock.draggedPanel != nil {
            dock.cancelDrag()
        } else {
            super.keyDown(with: event)
        }
    }

    /// The menu of the "+" (card A913): a new chat, a new terminal, the closed
    /// tabs, and the reset. A new tab opens in this group, in front.
    func plusMenu() -> NSMenu {
        guard let dock else { return NSMenu() }
        let id = group.id
        let source = dock.plusSource
        // Card A955. "Dashboard", in a window that has one.
        var dashboard: (@MainActor () -> Void)?
        if dock.openDashboard != nil {
            dashboard = { [weak dock] in dock?.openDashboard?(id) }
        }
        return DockPlusMenu.make(
            tokens: tokens, closed: dock.closedPanels, agents: source?.agents(), machines: source?.machines(),
            newChat: { [weak dock] agent in
                dock?.expectTab(in: id)
                source?.newChat(agent)
            },
            newTerminal: { [weak dock, weak self] machine in
                dock?.expectTab(in: id)
                if let sized = source?.newTerminalSized, let room = self?.terminalRoom {
                    sized(machine, room)
                } else {
                    source?.newTerminal(machine)
                }
            },
            reopen: { [weak dock] panel in dock?.change(using: panel.id) { $0.add(panel.id, to: id) } },
            reset: { [weak dock] in dock?.reset() },
            dashboard: dashboard)
    }

    private func showMenu() {
        plusMenu().popUp(positioning: nil, at: CGPoint(x: plusRect.minX, y: plusRect.maxY + DockMetrics.plusLead), in: self)
    }

    /// Card A919. The menu of a tab: "Rename…" on a chat's, which shows
    /// the field over its title. `nil` for a tab that has none.
    func tabMenu(for panel: String) -> NSMenu? {
        guard let dock, dock.canRename(panel) else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let rename = DockMenuAction.item("Rename…") { [weak dock] in dock?.beginRename(panel) }
        rename.identifier = DockTabMenuID.rename
        menu.addItem(rename)
        return menu
    }

    /// A right click (or a click with Control) on a tab opens its menu.
    override func menu(for event: NSEvent) -> NSMenu? {
        switch spot(at: convert(event.locationInWindow, from: nil), hovering: true) {
        case .tab(let index), .close(let index): tabMenu(for: group.tabs[index])
        case .plus, nil: nil
        }
    }
}

/// Drawn over the panel's view and never hit: the outline of a group apart
/// and its lit top edge (the inset items of `panelShadow`).
@MainActor
final class DockGroupEdges: NSView {
    var tokens = StyleTokens.of(Themes.all[0].id)

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard !tokens.flush else { return }
        let radius = tokens.panelRadius
        Depth.inner(tokens.panelShadow, of: bounds, radius: radius)
        Depth.band(of: bounds, radius: radius, inset: DockMetrics.line, color: tokens.lineColor)
    }
}

/// A menu item that runs a closure. The item keeps it alive.
@MainActor
final class DockMenuAction: NSObject {
    private let run: () -> Void

    private init(_ run: @escaping () -> Void) {
        self.run = run
    }

    @objc private func runAction() {
        run()
    }

    static func item(_ title: String, run: @escaping () -> Void) -> NSMenuItem {
        let action = DockMenuAction(run)
        let item = NSMenuItem(title: title, action: #selector(runAction), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        return item
    }
}

import AppKit
import DockModel
import PitwallKit

/// One group: its tab bar and the placeholder of the panel in front. A click
/// on a tab brings it to the front; a press that moves starts a drag, which
/// the dock runs, and leaves the tab in front as it was (as Dockview does).
@MainActor
final class GroupView: NSView {
    private enum Spot: Equatable {
        case tab(Int), close(Int), plus
    }

    private enum Press {
        case tab(panel: String, at: CGPoint, rect: CGRect)
        case close(String)
        case plus
    }

    private(set) var group: Group
    private var style: StyleTokens
    weak var dock: DockView?
    /// Each tab's room, in this view.
    private(set) var tabRects: [CGRect] = []
    private(set) var plusRect = CGRect.zero
    private var hover: Spot? { didSet { if hover != oldValue { needsDisplay = true } } }
    private var press: Press?

    init(group: Group, style: StyleTokens) {
        self.group = group
        self.style = style
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func update(_ group: Group, style: StyleTokens) {
        self.group = group
        self.style = style
        let art = TabArt(style: style)
        let spec = style.spec
        let height = style.tabBar - Metrics.line - spec.tabMarginBlock * 2
        var x = spec.tabMarginBlock
        tabRects = group.tabs.map { id in
            x += spec.tabMarginInline
            let rect = CGRect(x: x, y: spec.tabMarginBlock, width: art.width(of: Panels.named(id), front: id == group.active), height: height)
            x = rect.maxX + spec.tabMarginInline
            return rect
        }
        // Tabs that do not fit run under the "+", which stays in the bar.
        let side = Metrics.plusButton
        let plusX = min(x + Metrics.plusLead, bounds.width - side - Metrics.plusLead)
        plusRect = CGRect(x: plusX, y: ((style.tabBar - Metrics.line - side) / 2).rounded(), width: side, height: side)
        needsDisplay = true
    }

    /// The color of what the panel in front shows: the work is lit, the tools sit back.
    private var surface: NSColor {
        (Panels.named(group.active).kind == .work ? style.work : style.frame).color()
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let radius = style.panelRadius
        let outline = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        outline.addClip()
        surface.setFill()
        bounds.fill()
        style.frame.color().setFill()
        CGRect(x: 0, y: 0, width: bounds.width, height: style.tabBar).fill()
        if style.tabLine {
            style.lineColor.setFill()
            CGRect(x: 0, y: style.tabBar - Metrics.line, width: bounds.width, height: Metrics.line).fill(using: .sourceOver)
        }
        drawTabs()
        drawPlaceholder()
        if !style.flush { drawInsetEdges(radius: radius) }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawTabs() {
        let art = TabArt(style: style)
        let dragged = dock?.draggedPanel
        NSGraphicsContext.saveGraphicsState()
        CGRect(x: 0, y: 0, width: tabsEnd, height: style.tabBar).clip()
        for (index, rect) in tabRects.enumerated() where rect.minX < tabsEnd {
            let id = group.tabs[index]
            let front = id == group.active
            let hovered = hover == .tab(index) || hover == .close(index)
            NSGraphicsContext.saveGraphicsState()
            // The tab on its way elsewhere stays, quieter, until it lands.
            if id == dragged { NSGraphicsContext.current?.cgContext.setAlpha(Metrics.draggedTabAlpha) }
            art.draw(Panels.named(id), in: rect, front: front, hover: hovered, close: front || hovered, closeHover: hover == .close(index), surface: surface)
            NSGraphicsContext.restoreGraphicsState()
        }
        // Tabs cut by the "+" dissolve into the bar, as long text does on the web.
        if let last = tabRects.last, last.maxX > tabsEnd {
            let frame = style.frame.color()
            NSGradient(starting: frame.withAlphaComponent(0), ending: frame)?
                .draw(in: CGRect(x: tabsEnd - Metrics.fade, y: 0, width: Metrics.fade, height: style.tabBar - Metrics.line), angle: 0)
        }
        NSGraphicsContext.restoreGraphicsState()
        if hover == .plus {
            let corner = style.corner(style.spec.buttonRadius, height: plusRect.height)
            style.text.color(style.tintAlpha).setFill()
            NSBezierPath(roundedRect: plusRect, xRadius: corner, yRadius: corner).fill()
        }
        Glyph.plus.draw(in: plusRect, size: Metrics.plusGlyph, color: (hover == .plus ? style.text : style.soft).color())
    }

    private func drawPlaceholder() {
        let panel = Panels.named(group.active)
        let mono = panel.kind == .terminal
        let inset = Metrics.contentInset
        let room = CGRect(x: inset, y: style.tabBar + inset, width: bounds.width - inset * 2, height: bounds.height - style.tabBar - inset * 2)
        guard room.width > 0, room.height > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        room.clip()
        var y = room.minY
        if !mono {
            let title = NSAttributedString(string: panel.title, attributes: [.font: style.font(Metrics.contentTitle, .semibold), .foregroundColor: style.text.color()])
            title.draw(at: CGPoint(x: room.minX, y: y))
            y += Metrics.contentLeading + Metrics.contentTitleGap
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        for line in panel.lines {
            let text = NSAttributedString(string: line, attributes: [
                .font: style.font(mono ? Metrics.monoTabFont : Metrics.contentText, mono: mono),
                .foregroundColor: (mono ? style.text : style.soft).color(),
                .paragraphStyle: paragraph,
            ])
            text.draw(with: CGRect(x: room.minX, y: y, width: room.width, height: Metrics.contentLeading), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            y += Metrics.contentLeading
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Groups apart float on the window: an outline in the line color and a
    /// lit top edge, both inside (the inset items of `panelShadow`).
    private func drawInsetEdges(radius: CGFloat) {
        Depth.inner(style.panelShadow, of: bounds, radius: radius)
        Depth.band(of: bounds, radius: radius, inset: Metrics.line, color: style.lineColor)
    }

    // MARK: The pointer

    /// Where the visible tabs end: before the "+".
    private var tabsEnd: CGFloat { plusRect.minX - Metrics.plusLead }

    /// What is under `point`. The close button of a tab counts only where it
    /// shows: on the tab in front and on the hovered one. `hovering` is for
    /// the pointer that moves, which hovers the tab it is on.
    private func spot(at point: CGPoint, hovering: Bool = false) -> Spot? {
        if plusRect.contains(point) { return .plus }
        guard point.x < tabsEnd, let index = tabRects.firstIndex(where: { $0.contains(point) }) else { return nil }
        let shows = hovering || group.tabs[index] == group.active || hover == .tab(index) || hover == .close(index)
        return shows && TabArt(style: style).closeRect(in: tabRects[index]).contains(point) ? .close(index) : .tab(index)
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
            let panel = group.tabs[index]
            if event.clickCount == 2 {
                dock?.toggleMaximize(group.id)
                return
            }
            press = .tab(panel: panel, at: point, rect: tabRects[index])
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
        guard case .tab(let panel, let start, let rect) = press, hypot(point.x - start.x, point.y - start.y) >= Metrics.dragThreshold else { return }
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
            dock.change { $0.activate(panel) }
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

    /// The "+" lists every panel that is closed, to open it here, and the reset.
    private func showMenu() {
        guard let dock else { return }
        let menu = NSMenu()
        let open = Set(dock.model.panels)
        let closed = Panels.all.filter { !open.contains($0.id) }
        let header = NSMenuItem(title: closed.isEmpty ? "Every panel is open" : "Open again", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        let id = group.id
        for panel in closed {
            menu.addItem(MenuAction.item(panel.title) { [weak dock] in dock?.change { $0.add(panel.id, to: id) } })
        }
        menu.addItem(.separator())
        menu.addItem(MenuAction.item("Reset the layout") { [weak dock] in dock?.reset() })
        menu.popUp(positioning: nil, at: CGPoint(x: plusRect.minX, y: plusRect.maxY + Metrics.plusLead), in: self)
    }
}

/// A menu item that runs a closure. The item keeps it alive.
@MainActor
public final class MenuAction: NSObject {
    private let run: () -> Void

    private init(_ run: @escaping () -> Void) {
        self.run = run
    }

    @objc private func runAction() {
        run()
    }

    public static func item(_ title: String, key: String = "", run: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(run)
        let item = NSMenuItem(title: title, action: #selector(runAction), keyEquivalent: key)
        item.target = action
        item.representedObject = action
        return item
    }
}

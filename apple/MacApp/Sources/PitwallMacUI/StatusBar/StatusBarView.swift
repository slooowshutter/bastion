import AppKit
import PitwallKit

// Card A932. The status bar along the bottom of the dock window, in the look
// "Classic" (testing-ui/app/variants/statusbar/v01-classic.tsx) with the
// parts of `items.tsx` that it uses: `Hit` (each item a button) and `Spread`
// (how the two sides give way).

/// The bar: the theme's accent end to end, the Mac on its darker block at
/// the left edge, the rest of the left side after it, and the right side up
/// to the right edge. When the window is too narrow for every item, both
/// sides give way from the middle in proportion to their length, each faded
/// where it is cut; the Mac and the item at the right edge stay.
@MainActor
final class StatusBarView: NSView {
    static let id = "dock.statusBar"

    let source: any StatusBarSource
    /// The Mac at the left edge, on its block, outside the two sides.
    private(set) var edge: StatusBarItemView?
    let left = StatusBarSideView(side: .left)
    let right = StatusBarSideView(side: .right)
    /// The view of each item drawn, kept across changes so an item under the
    /// pointer keeps its hover.
    private var views: [StatusBarItem.ID: StatusBarItemView] = [:]

    init(source: any StatusBarSource) {
        self.source = source
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Status bar")
        addSubview(left)
        addSubview(right)
        source.changed = { [weak self] in self?.reload() }
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// The items drawn, from the left edge to the right edge.
    var shown: [StatusBarItemView] {
        (edge.map { [$0] } ?? []) + left.items + right.items
    }

    /// Takes the source's items again: one view for each item with words,
    /// in the order of `StatusBarItem.ID.allCases`.
    func reload() {
        let given = source.items
        let drawn = StatusBarItem.ID.allCases.compactMap { id in given.first { $0.id == id } }.filter { !$0.text.isEmpty }
        var next: [StatusBarItem.ID: StatusBarItemView] = [:]
        for item in drawn {
            let view = views[item.id] ?? StatusBarItemView(item: item)
            view.item = item
            next[item.id] = view
        }
        for (id, view) in views where next[id] == nil { view.removeFromSuperview() }
        views = next

        let lefts = drawn.filter { $0.id.side == .left }.compactMap { next[$0.id] }
        let host = lefts.first.flatMap { $0.item.id == .host ? $0 : nil }
        if edge !== host { edge?.isEdge = false }
        edge = host
        if let host {
            host.isEdge = true
            if host.superview !== self { addSubview(host) }
        }
        left.items = host == nil ? lefts : Array(lefts.dropFirst())
        right.items = drawn.filter { $0.id.side == .right }.compactMap { next[$0.id] }
        needsLayout = true
        needsDisplay = true
    }

    /// The colors and the face of a new theme, which `Theme.style` holds
    /// already.
    func applyColors() {
        for view in shown { view.invalidateText() }
        left.applyColors()
        right.applyColors()
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        let edgeWidth = edge?.naturalWidth ?? 0
        edge?.frame = CGRect(x: 0, y: 0, width: edgeWidth, height: height)
        let widths = Self.spread(left: left.naturalWidth, right: right.naturalWidth, room: bounds.width - edgeWidth)
        left.frame = CGRect(x: edgeWidth, y: 0, width: widths.left, height: height)
        right.frame = CGRect(x: bounds.width - widths.right, y: 0, width: widths.right, height: height)
    }

    /// The widths of the two sides in `room`: their own when both fit;
    /// else each gives way in proportion to its length, as the web's two
    /// `shrink` boxes do, so the room between them is never below 0.
    static func spread(left: CGFloat, right: CGFloat, room: CGFloat) -> (left: CGFloat, right: CGFloat) {
        let total = left + right
        let over = total - max(0, room)
        guard over > 0, total > 0 else { return (left, right) }
        return ((left - over * left / total).rounded(.down), (right - over * right / total).rounded(.down))
    }

    override func draw(_ dirtyRect: NSRect) {
        StatusBarLook.background.setFill()
        bounds.fill()
    }
}

/// One side of the bar. Its items sit from its outer edge: the left side's
/// from its left, the right side's up to its right. It keeps `fade` of room
/// at its inner edge; when it is narrower than its items, what passes its
/// inner edge is cut and fades there.
@MainActor
final class StatusBarSideView: NSView {
    let side: StatusBarItem.Side
    private let fadeView: StatusBarFadeView

    var items: [StatusBarItemView] = [] {
        didSet {
            for view in oldValue where !items.contains(where: { $0 === view }) && view.superview === self { view.removeFromSuperview() }
            for view in items where view.superview !== self { addSubview(view, positioned: .below, relativeTo: fadeView) }
            needsLayout = true
        }
    }

    init(side: StatusBarItem.Side) {
        self.side = side
        fadeView = StatusBarFadeView(side: side)
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(fadeView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// Its items side by side, and the room for the fade.
    var naturalWidth: CGFloat {
        items.reduce(StatusBarLook.fade) { $0 + $1.naturalWidth }
    }

    override func layout() {
        super.layout()
        let widths = items.map(\.naturalWidth)
        var x = side == .left ? 0 : bounds.width - widths.reduce(0, +)
        for (view, width) in zip(items, widths) {
            view.frame = CGRect(x: x, y: 0, width: width, height: bounds.height)
            // An item wholly cut away is not under the pointer nor read aloud.
            view.isHidden = view.frame.maxX <= 0 || view.frame.minX >= bounds.width
            x += width
        }
        let fade = StatusBarLook.fade
        fadeView.frame = CGRect(x: side == .left ? bounds.width - fade : 0, y: 0, width: fade, height: bounds.height)
    }

    /// The accent of a new theme on the fade.
    func applyColors() {
        fadeView.needsDisplay = true
    }
}

/// The fade at the inner edge of a side: the bar's accent from clear to
/// whole toward the middle of the bar. Over the bar's plain accent it reads
/// as the web's mask, which makes the cut items clear over the same accent.
@MainActor
final class StatusBarFadeView: NSView {
    private let side: StatusBarItem.Side

    init(side: StatusBarItem.Side) {
        self.side = side
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// The pointer goes through to the item under the fade.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let accent = StatusBarLook.background
        let clear = accent.withAlphaComponent(0)
        let gradient = side == .left ? NSGradient(starting: clear, ending: accent) : NSGradient(starting: accent, ending: clear)
        gradient?.draw(in: bounds, angle: 0)
    }
}

/// One item: its icon and its words on the bar, a button when it has a
/// click (the web's `Hit`): the wash of `hoverAlpha` under the pointer and
/// of `pressedAlpha` while pressed. A warning or an error stands on its
/// plate; the Mac at the left edge on its block.
@MainActor
final class StatusBarItemView: NSView {
    var item: StatusBarItem {
        didSet { apply() }
    }
    /// The Mac at the left edge: on its block, with more room at each side.
    var isEdge = false {
        didSet {
            guard isEdge != oldValue else { return }
            needsDisplay = true
            superview?.needsLayout = true
        }
    }
    private(set) var hovered = false {
        didSet { if hovered != oldValue { needsDisplay = true } }
    }
    private(set) var pressed = false {
        didSet { if pressed != oldValue { needsDisplay = true } }
    }
    /// The words and their size, made once for each value and each theme.
    private var measured: (text: NSAttributedString, size: CGSize)?

    init(item: StatusBarItem) {
        self.item = item
        super.init(frame: .zero)
        setAccessibilityElement(true)
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// The tooltip, the name for VoiceOver and the words of `item`.
    private func apply() {
        toolTip = item.tooltip
        identifier = NSUserInterfaceItemIdentifier("statusBar.\(item.id.rawValue)")
        setAccessibilityLabel(item.tooltip)
        setAccessibilityRole(item.click == nil ? .staticText : .button)
        if item.click == nil { pressed = false }
        invalidateText()
    }

    private var paddingX: CGFloat { isEdge ? StatusBarLook.edgePaddingX : StatusBarLook.paddingX }

    var text: NSAttributedString { measure().text }

    private func measure() -> (text: NSAttributedString, size: CGSize) {
        if let measured { return measured }
        let text = NSAttributedString(
            string: item.text, attributes: [.font: StatusBarLook.font(loud: item.isLoud), .foregroundColor: StatusBarLook.ink])
        let size = text.size()
        let made = (text, CGSize(width: ceil(size.width), height: ceil(size.height)))
        measured = made
        return made
    }

    /// The words or the theme changed: measure and draw again.
    func invalidateText() {
        measured = nil
        needsDisplay = true
        superview?.needsLayout = true
    }

    /// The width the item takes with its words whole.
    var naturalWidth: CGFloat {
        2 * paddingX + iconWidth + StatusBarLook.gap + measure().size.width
    }

    /// The symbol of the item, in the template's black: `drawIcon` tints it.
    private var symbol: NSImage? {
        if let image = Self.symbols[item.id] { return image }
        let configuration = NSImage.SymbolConfiguration(pointSize: StatusBarLook.symbolSize, weight: StatusBarLook.symbolWeight)
            .applying(.preferringMonochrome())
        let image = NSImage(systemSymbolName: item.id.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        Self.symbols[item.id] = image
        return image
    }

    /// The symbols, made once: their size does not follow the theme.
    private static var symbols: [StatusBarItem.ID: NSImage] = [:]

    /// The icon's box: `icon` wide, or the symbol's width when it is wider.
    private var iconWidth: CGFloat {
        max(StatusBarLook.icon, ceil(symbol?.size.width ?? 0))
    }

    /// Where the icon and the words are drawn.
    var iconRect: CGRect {
        CGRect(x: paddingX, y: ((bounds.height - StatusBarLook.icon) / 2).rounded(), width: iconWidth, height: StatusBarLook.icon)
    }

    var textRect: CGRect {
        let size = measure().size
        return CGRect(x: paddingX + iconWidth + StatusBarLook.gap, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let shade = StatusBarLook.shade
        if isEdge {
            shade.color(StatusBarLook.edgeAlpha).setFill()
            bounds.fill(using: .sourceOver)
        } else if item.isLoud {
            shade.color(StatusBarLook.plateAlpha).setFill()
            bounds.fill(using: .sourceOver)
        }
        if item.click != nil, pressed || hovered {
            shade.color(pressed ? StatusBarLook.pressedAlpha : StatusBarLook.hoverAlpha).setFill()
            bounds.fill(using: .sourceOver)
        }
        drawIcon(in: iconRect)
        text.draw(at: textRect.origin)
    }

    /// The symbol in the ink, centred in its box. It is drawn in one
    /// colour, as Lucide's line icons are: a symbol's second layer (the
    /// screen of a computer) is a line too, not a fill.
    private func drawIcon(in box: CGRect) {
        guard let image = symbol, let context = NSGraphicsContext.current?.cgContext else { return }
        let size = image.size
        let rect = CGRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height)
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        StatusBarLook.ink.setFill()
        rect.fill(using: .sourceAtop)
        context.endTransparencyLayer()
    }

    // The pointer.

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
    }

    override func mouseDown(with event: NSEvent) {
        guard item.click != nil else { return super.mouseDown(with: event) }
        pressed = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard item.click != nil else { return super.mouseDragged(with: event) }
        pressed = bounds.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        guard let click = item.click else { return super.mouseUp(with: event) }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { click(self) }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let click = item.click else { return false }
        click(self)
        return true
    }
}

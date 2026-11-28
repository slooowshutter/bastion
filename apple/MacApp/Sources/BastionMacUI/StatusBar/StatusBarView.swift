import AppKit
import BastionKit

// Card A932. The status bar along the bottom of the dock window, in the look
// "Classic" (testing-ui/app/variants/statusbar/v01-classic.tsx) with the
// parts of `items.tsx` that it uses: `Hit` (each item a button) and `Spread`
// (how the two sides give way). Card A933: only the items the settings
// turn on, a click on an item with a menu opens it above the item, and a
// right click opens the bar's own menu (`StatusBarMenuView`).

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
    /// Card A933. The menu open now: an item's, or the right-click one.
    private(set) var shownMenu: StatusBarMenuView?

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
        // Card A933. A switch in Settings or in the right-click menu shows at once.
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged(_:)), name: StatusBarSettings.didChange, object: source.settings)
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// What the owner chose to show.
    var settings: StatusBarSettings { source.settings }

    /// The items drawn, from the left edge to the right edge.
    var shown: [StatusBarItemView] {
        (edge.map { [$0] } ?? []) + left.items + right.items
    }

    /// Takes the source's items again: one view for each item with words,
    /// in the order of `StatusBarItem.ID.allCases`.
    func reload() {
        let given = source.items
        let settings = self.settings
        let drawn = StatusBarItem.ID.allCases.compactMap { id in given.first { $0.id == id } }.filter { !$0.text.isEmpty && settings.isOn($0.id) }
        var next: [StatusBarItem.ID: StatusBarItemView] = [:]
        for item in drawn {
            let view = views[item.id] ?? StatusBarItemView(item: item)
            view.item = item
            view.onPress = { [weak self] view in self?.press(view) }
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
        followMenu()
    }

    // MARK: Card A933: the menus

    /// A click on an item: its menu opens above it (a second click closes
    /// it), or its action runs.
    func press(_ view: StatusBarItemView) {
        if let open = shownMenu, case .item(let id) = open.kind {
            open.close()
            if id == view.item.id { return }
        } else {
            shownMenu?.close()
        }
        if view.item.menu != nil {
            openMenu(of: view.item.id)
        } else {
            view.item.click?(view)
        }
    }

    /// Opens the menu of the item `id` above it. False when the item is not
    /// drawn, has no menu, or the bar is in no window.
    @discardableResult
    func openMenu(of id: StatusBarItem.ID, animated: Bool = true) -> Bool {
        guard let view = views[id], let rows = view.item.menu, let root = superview else { return false }
        shownMenu?.close(animated: false)
        let open = StatusBarMenuView(kind: .item(id), anchor: view, lines: Self.lines(of: rows))
        open.onClose = { [weak self, weak open, weak view] in
            view?.isOpen = false
            if let self, self.shownMenu === open { self.shownMenu = nil }
        }
        shownMenu = open
        view.isOpen = true
        open.show(in: root, animated: animated)
        return true
    }

    /// Opens the bar's own menu with its bottom left corner at `point` of
    /// the bar: every item by its group with a check for those shown, the
    /// sets of items, "Hide the status bar", and the page in Settings.
    @discardableResult
    func openContextMenu(at point: CGPoint, animated: Bool = true) -> Bool {
        guard let root = superview else { return false }
        shownMenu?.close(animated: false)
        let open = StatusBarMenuView(kind: .context(convert(point, to: root)), anchor: self, lines: contextLines())
        open.onClose = { [weak self, weak open] in
            if let self, self.shownMenu === open { self.shownMenu = nil }
        }
        shownMenu = open
        open.show(in: root, animated: animated)
        return true
    }

    override func rightMouseDown(with event: NSEvent) {
        openContextMenu(at: convert(event.locationInWindow, from: nil))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            shownMenu?.close(animated: false)
        } else {
            // Card A933. The settings show and hide this bar from now on.
            StatusBarPresenter.adopt(self)
        }
    }

    @objc private func settingsChanged(_ note: Notification) {
        reload()
        if let open = shownMenu, case .context = open.kind { open.update(contextLines()) }
    }

    /// The open menu of an item follows its newest rows; it closes when the
    /// item is gone or has no menu now.
    private func followMenu() {
        guard let open = shownMenu, case .item(let id) = open.kind else { return }
        guard let rows = views[id]?.item.menu else {
            open.close()
            return
        }
        open.update(Self.lines(of: rows))
    }

    /// The lines of an item's menu: its title, its rows (each with the slot
    /// of a dot, and its check), then its last row under a line.
    static func lines(of menu: StatusBarMenu) -> [StatusBarMenuLine] {
        var lines: [StatusBarMenuLine] = [.title(menu.title)]
        for row in menu.rows {
            lines.append(
                .row(StatusBarMenuRowSpec(id: row.id, text: row.text, detail: row.detail, leading: .dot(row.tone), selected: row.selected, run: row.run)))
        }
        if let footer = menu.footer { lines.append(.footer(footer.text, footer.run)) }
        return lines
    }

    /// The lines of the right-click menu, from the settings now.
    func contextLines() -> [StatusBarMenuLine] {
        let settings = self.settings
        var lines: [StatusBarMenuLine] = []
        for group in StatusBarGroup.allCases {
            if !lines.isEmpty { lines.append(.separator) }
            for entry in StatusBarCatalog.entries where entry.group == group {
                let on = settings.isOn(entry.id)
                lines.append(
                    .row(
                        StatusBarMenuRowSpec(
                            id: "item.\(entry.id.rawValue)", text: entry.name, leading: .check(on), compact: true, tooltip: entry.description,
                            run: { [weak settings] in settings?.set(entry.id, on: !on) }, closes: false)))
            }
        }
        lines.append(.separator)
        lines.append(.title("Sets of items"))
        let current = settings.preset?.id
        for preset in StatusBarCatalog.presets {
            lines.append(
                .row(
                    StatusBarMenuRowSpec(
                        id: "preset.\(preset.id)", text: preset.label, leading: .check(preset.id == current), compact: true, tooltip: preset.note,
                        run: { [weak settings] in settings?.apply(preset) }, closes: false)))
        }
        lines.append(.separator)
        lines.append(
            .row(
                StatusBarMenuRowSpec(
                    id: "hide", text: "Hide the status bar", leading: .symbol("eye.slash"), compact: true,
                    run: { [weak settings] in settings?.show = false })))
        if let open = StatusBarPresenter.openSettings(for: window?.windowController as? DockWindowController) {
            lines.append(
                .row(StatusBarMenuRowSpec(id: "settings", text: "Status bar settings", leading: .symbol("slider.horizontal.3"), compact: true, run: open)))
        }
        return lines
    }

    /// The colors and the face of a new theme, which `Theme.style` holds
    /// already.
    func applyColors() {
        for view in shown { view.invalidateText() }
        left.applyColors()
        right.applyColors()
        shownMenu?.applyColors()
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
    /// Card A933. Its menu is open: the wash of `pressedAlpha` stays.
    var isOpen = false {
        didSet { if isOpen != oldValue { needsDisplay = true } }
    }
    /// Card A933. A click: the bar opens the item's menu or runs its action.
    var onPress: (@MainActor (StatusBarItemView) -> Void)?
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
        setAccessibilityRole(item.isClickable ? .button : .staticText)
        if !item.isClickable { pressed = false }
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
        if item.isClickable, pressed || isOpen || hovered {
            shade.color(pressed || isOpen ? StatusBarLook.pressedAlpha : StatusBarLook.hoverAlpha).setFill()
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
        // Card A933. A click with Control is a right click: the bar's menu.
        if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
        guard item.isClickable else { return super.mouseDown(with: event) }
        pressed = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard item.isClickable else { return super.mouseDragged(with: event) }
        pressed = bounds.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        guard item.isClickable else { return super.mouseUp(with: event) }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { activate() }
    }

    override func accessibilityPerformPress() -> Bool {
        guard item.isClickable else { return false }
        activate()
        return true
    }

    /// The click: the bar's when the item is on one, else the item's own action.
    private func activate() {
        if let onPress {
            onPress(self)
        } else {
            item.click?(self)
        }
    }
}

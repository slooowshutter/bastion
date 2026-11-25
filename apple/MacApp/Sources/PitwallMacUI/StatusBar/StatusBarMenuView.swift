import AppKit
import PitwallKit

// Card A933. The menus of the status bar, as the web's (statusbar/index.tsx):
// `ItemMenu`, above the item that opened it, and `ContextMenu`, at the
// pointer of a right click. Both are the web's `Sheet`: a panel on the
// theme's menu color with corners of 12 and a deep shadow, over the whole
// window. A click outside or Escape closes it; the click still goes on.

/// One line of a menu, from the top.
enum StatusBarMenuLine {
    /// The quiet title at the top of an item's menu.
    case title(String)
    case row(StatusBarMenuRowSpec)
    /// A line between two parts.
    case separator
    /// The last row of an item's menu, in quiet words, under a line.
    case footer(String, @MainActor () -> Void)
}

/// What one row of a menu shows and does.
struct StatusBarMenuRowSpec {
    enum Leading {
        /// The slot of a dot, with the dot of this tone or none.
        case dot(StatusBarItem.Tone?)
        /// The slot of a check, with the check or none.
        case check(Bool)
        case symbol(String)
    }

    var id: String
    var text: String
    var detail: String?
    var leading: Leading
    /// The check at the right end: the value in use.
    var selected = false
    /// One line 30 high (the right-click menu), else the text and its detail (an item's menu).
    var compact = false
    var tooltip: String?
    /// `nil`: the row only tells, and is off.
    var run: (@MainActor () -> Void)?
    /// The menu closes after the row ran. The right-click menu stays open
    /// while items are turned on and off, as the web's does.
    var closes = true
}

/// The menu over the whole window: transparent, and the pointer goes
/// through it but on its panel.
@MainActor
final class StatusBarMenuView: NSView, DockRootOverlay {
    enum Kind: Equatable {
        /// The menu of an item, above it.
        case item(StatusBarItem.ID)
        /// The right-click menu, its bottom left corner at this point of the root.
        case context(CGPoint)
    }

    static let id = "statusBar.menu"

    let kind: Kind
    /// The view the menu sits above: the item, or the bar for a right click.
    private weak var anchor: NSView?
    let panel: StatusBarMenuPanel
    /// Called once, when the menu closes.
    var onClose: (@MainActor () -> Void)?
    private var monitor: Any?
    private var resignObserver: (any NSObjectProtocol)?
    private(set) var isClosing = false
    /// Where the card is, in the root: where it ends once it came in.
    private(set) var cardFrame = CGRect.zero

    init(kind: Kind, anchor: NSView, lines: [StatusBarMenuLine]) {
        self.kind = kind
        self.anchor = anchor
        let width: CGFloat
        if case .context = kind { width = StatusBarLook.contextWidth } else { width = StatusBarLook.menuWidth }
        panel = StatusBarMenuPanel(width: width, lines: lines)
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
        addSubview(panel)
        panel.onRan = { [weak self] closes in if closes { self?.close() } }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// The pointer goes through but on the panel.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let inside = panel.convert(point, from: superview)
        guard panel.cardRect.contains(inside) else { return nil }
        return super.hitTest(point)
    }

    /// Puts the menu over `root`, in place, and listens for a click outside
    /// and for Escape. `animated` false draws it at once (a picture).
    func show(in root: NSView, animated: Bool) {
        root.addSubview(self)
        place(in: root.bounds)
        installMonitors()
        guard animated else { return }
        panel.alphaValue = 0
        let target = panel.frame.origin
        panel.setFrameOrigin(CGPoint(x: target.x, y: target.y + StatusBarLook.menuRise))
        NSAnimationContext.runAnimationGroup { context in
            context.duration = StatusBarLook.menuIn
            context.timingFunction = StatusBarLook.menuEase
            panel.animator().alphaValue = 1
            panel.animator().setFrameOrigin(target)
        }
    }

    /// The colors of a new theme, which `Theme.style` holds already.
    func applyColors() {
        func redraw(_ view: NSView) {
            view.needsDisplay = true
            view.subviews.forEach(redraw)
        }
        redraw(panel)
    }

    /// New rows: the open menu follows the newest values.
    func update(_ lines: [StatusBarMenuLine]) {
        panel.lines = lines
        if let root = superview { place(in: root.bounds) }
    }

    func place(in bounds: CGRect) {
        frame = bounds
        guard let anchor, let root = superview else { return }
        let width = panel.width
        let margin = StatusBarLook.menuMargin
        let x: CGFloat
        let bottom: CGFloat
        switch kind {
        case .item:
            let box = anchor.convert(anchor.bounds, to: root)
            x = max(margin, min(box.minX, bounds.width - width - margin))
            bottom = box.minY - StatusBarLook.menuGap
        case .context(let point):
            x = max(margin, min(point.x, bounds.width - width - margin))
            bottom = point.y - StatusBarLook.contextGap
        }
        let tallest = min(StatusBarLook.menuMaxHeight, (bounds.height * StatusBarLook.menuMaxShare).rounded(), max(0, bottom - margin))
        let height = min(panel.naturalHeight, tallest)
        let card = CGRect(x: x.rounded(), y: (bottom - height).rounded(), width: width, height: height)
        cardFrame = card
        // The panel holds the card and the room round it for its shadow.
        let room = StatusBarMenuPanel.margin
        panel.frame = CGRect(
            x: card.minX - room.width, y: card.minY - room.width, width: width + 2 * room.width, height: height + room.width + room.height)
        panel.cardHeight = height
        panel.needsLayout = true
    }

    /// Closes the menu: it fades out and goes. `animated` false: at once.
    func close(animated: Bool = true) {
        guard !isClosing else { return }
        isClosing = true
        removeMonitors()
        onClose?()
        onClose = nil
        guard animated, window != nil else {
            removeFromSuperview()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = StatusBarLook.menuOut
            panel.animator().alphaValue = 0
            panel.animator().setFrameOrigin(CGPoint(x: panel.frame.minX, y: panel.frame.minY + StatusBarLook.menuRise))
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.removeFromSuperview() }
        }
    }

    private func installMonitors() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            if event.type == .keyDown {
                guard event.keyCode == StatusBarLook.escapeKey else { return event }
                self.close()
                return nil
            }
            let point = self.panel.convert(event.locationInWindow, from: nil)
            if self.panel.cardRect.contains(point) { return event }
            // A click on the item that opened the menu is the item's: it closes the menu itself.
            if case .item = self.kind, let anchor = self.anchor, anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil)) {
                return event
            }
            self.close()
            return event
        }
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: nil) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    private func removeMonitors() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
    }
}

/// The panel of a menu: its shadow, its card, and its lines in a scroll
/// view that scrolls only when the window is too low for them.
@MainActor
final class StatusBarMenuPanel: NSView {
    /// Room round the card for its shadow: at the sides, and below it
    /// (the shadow falls 28 with a blur of 56).
    static let margin = CGSize(width: 40, height: 72)

    let width: CGFloat
    var lines: [StatusBarMenuLine] {
        didSet { build() }
    }
    var onRan: (@MainActor (Bool) -> Void)?
    /// The height the card is given; its lines scroll when it is below `naturalHeight`.
    var cardHeight: CGFloat = 0
    private let scroll = NSScrollView()
    private let document = StatusBarMenuDocument()
    private(set) var rows: [StatusBarMenuRow] = []
    /// While the lines scroll: the card's color over the edge that has more
    /// lines past it, so the cut reads as more to come.
    private let fadeTop = StatusBarMenuFade(down: true)
    private let fadeBottom = StatusBarMenuFade(down: false)

    init(width: CGFloat, lines: [StatusBarMenuLine]) {
        self.width = width
        self.lines = lines
        super.init(frame: .zero)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.documentView = document
        scroll.contentView.drawsBackground = false
        addSubview(scroll)
        addSubview(fadeTop)
        addSubview(fadeBottom)
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled(_:)), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        setAccessibilityElement(true)
        setAccessibilityRole(.menu)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// The card in the panel's own coordinates.
    var cardRect: CGRect {
        CGRect(x: Self.margin.width, y: Self.margin.width, width: width, height: cardHeight)
    }

    /// Every line, with the card's padding.
    var naturalHeight: CGFloat {
        2 * StatusBarLook.menuPadding + document.naturalHeight
    }

    private func build() {
        rows = []
        document.subviews.forEach { $0.removeFromSuperview() }
        var parts: [NSView] = []
        for line in lines {
            switch line {
            case .title(let text):
                parts.append(StatusBarMenuTitle(text: text))
            case .separator:
                parts.append(StatusBarMenuSeparator())
            case .row(let spec):
                let row = StatusBarMenuRow(spec: spec)
                row.onRan = { [weak self] closes in self?.onRan?(closes) }
                rows.append(row)
                parts.append(row)
            case .footer(let text, let run):
                parts.append(StatusBarMenuSeparator())
                let row = StatusBarMenuRow(spec: StatusBarMenuRowSpec(id: "footer", text: text, leading: .dot(nil), run: run), footer: true)
                row.onRan = { [weak self] closes in self?.onRan?(closes) }
                rows.append(row)
                parts.append(row)
            }
        }
        for part in parts { document.addSubview(part) }
        document.width = width - 2 * StatusBarLook.menuPadding
        document.needsLayout = true
        needsLayout = true
        needsDisplay = true
        if let title = lines.compactMap({ line -> String? in
            if case .title(let text) = line { return text }
            return nil
        }).first {
            setAccessibilityLabel(title)
        }
    }

    override func layout() {
        super.layout()
        let padding = StatusBarLook.menuPadding
        let card = cardRect
        document.layoutSubtreeIfNeeded()
        document.frame = CGRect(x: 0, y: 0, width: width - 2 * padding, height: document.naturalHeight)
        scroll.frame = CGRect(x: card.minX + padding, y: card.minY + padding, width: width - 2 * padding, height: max(0, card.height - 2 * padding))
        let fade = StatusBarLook.menuFade
        fadeTop.frame = CGRect(x: card.minX, y: card.minY, width: width, height: fade)
        fadeBottom.frame = CGRect(x: card.minX, y: card.maxY - fade, width: width, height: fade)
        showFades()
    }

    @objc private func scrolled(_ note: Notification) {
        showFades()
    }

    /// A fade at each edge with lines past it.
    private func showFades() {
        let visible = scroll.contentView.bounds
        fadeTop.isHidden = visible.minY <= 0.5
        fadeBottom.isHidden = visible.maxY >= document.frame.height - 0.5
    }

    override func draw(_ dirtyRect: NSRect) {
        let card = cardRect
        let radius = StatusBarLook.menuRadius
        let tokens = Theme.style
        Depth.outer(StatusBarLook.menuShadow, of: card, radius: radius, fill: tokens.raised.color())
        tokens.raised.color().setFill()
        NSBezierPath(roundedRect: card, xRadius: radius, yRadius: radius).fill()
        // The ring just outside the card (`0 0 0 1px`).
        StatusBarLook.menuRing.color(StatusBarLook.menuRingAlpha).setStroke()
        let ring = NSBezierPath(roundedRect: card.insetBy(dx: -0.5, dy: -0.5), xRadius: radius + 0.5, yRadius: radius + 0.5)
        ring.lineWidth = 1
        ring.stroke()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard cardRect.contains(convert(point, from: superview)) else { return nil }
        return super.hitTest(point)
    }
}

/// The lines of a menu, one under the other.
@MainActor
final class StatusBarMenuDocument: NSView {
    var width: CGFloat = 0

    override var isFlipped: Bool { true }

    var naturalHeight: CGFloat {
        subviews.reduce(0) { $0 + Self.height(of: $1, width: width) }
    }

    static func height(of view: NSView, width: CGFloat) -> CGFloat {
        switch view {
        case let row as StatusBarMenuRow: row.height(for: width)
        case is StatusBarMenuSeparator: StatusBarLook.separatorHeight
        case is StatusBarMenuTitle: StatusBarLook.titleHeight
        default: 0
        }
    }

    override func layout() {
        super.layout()
        var y: CGFloat = 0
        for view in subviews {
            let height = Self.height(of: view, width: width)
            view.frame = CGRect(x: 0, y: y, width: width, height: height)
            y += height
        }
    }
}

/// The title of an item's menu, in quiet words.
@MainActor
final class StatusBarMenuTitle: NSView {
    let text: String

    init(text: String) {
        self.text = text
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(text)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let words = StatusBarLook.menuText(text, size: StatusBarLook.menuTitleFont, color: Theme.style.soft.color())
        let x = StatusBarLook.rowPaddingX
        let lineHeight = StatusBarLook.menuTitleFont * StatusBarLook.menuTitleLeading
        let y = StatusBarLook.titleTop + ((lineHeight - words.size().height) / 2).rounded()
        words.draw(with: CGRect(x: x, y: y, width: bounds.width - 2 * x, height: lineHeight), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// The line between two parts of a menu (`mx-2.5 my-1 h-px`).
@MainActor
final class StatusBarMenuSeparator: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        Theme.style.lineColor.setFill()
        CGRect(x: StatusBarLook.rowPaddingX, y: StatusBarLook.separatorMargin, width: bounds.width - 2 * StatusBarLook.rowPaddingX, height: 1).fill()
    }
}

/// One row: the slot at its left (a dot, a check or an icon), its words and
/// a quiet second line, a check at the right; the wash under the pointer.
@MainActor
final class StatusBarMenuRow: NSView {
    let spec: StatusBarMenuRowSpec
    /// The last row of an item's menu: 32 high, its words in `soft`.
    let isFooter: Bool
    var onRan: (@MainActor (Bool) -> Void)?
    private(set) var hovered = false {
        didSet { if hovered != oldValue { needsDisplay = true } }
    }

    init(spec: StatusBarMenuRowSpec, footer: Bool = false) {
        self.spec = spec
        isFooter = footer
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("statusBar.menu.\(spec.id)")
        toolTip = spec.tooltip
        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
        setAccessibilityLabel(([spec.text] + detailLines).joined(separator: ", "))
        if spec.selected { setAccessibilityValue("checked") }
        if case .check(let on) = spec.leading { setAccessibilityValue(on ? "checked" : "unchecked") }
        setAccessibilityEnabled(spec.run != nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    var isEnabled: Bool { spec.run != nil }

    func height(for width: CGFloat) -> CGFloat {
        if isFooter { return StatusBarLook.footerHeight }
        if spec.compact { return StatusBarLook.compactRowHeight }
        let lines = StatusBarLook.rowTextLeading + CGFloat(detailLines.count) * StatusBarLook.rowDetailLeading
        return 2 * StatusBarLook.rowPaddingY + lines
    }

    /// Card A3101. The quiet lines under the text: one for each line of the
    /// detail (a machine's state, then its work).
    private var detailLines: [String] {
        spec.detail.map { $0.components(separatedBy: "\n") } ?? []
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = isEnabled
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        press()
    }

    /// Runs the row, as a click does.
    func press() {
        guard let run = spec.run else { return }
        run()
        onRan?(spec.closes)
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        press()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let tokens = Theme.style
        if hovered {
            StatusBarLook.menuWash.color(StatusBarLook.menuHoverAlpha).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: StatusBarLook.rowRadius, yRadius: StatusBarLook.rowRadius).fill()
        }
        let paddingX = StatusBarLook.rowPaddingX
        if isFooter {
            let words = StatusBarLook.menuText(spec.text, size: StatusBarLook.menuFont, color: tokens.soft.color())
            let size = words.size()
            words.draw(
                with: CGRect(x: paddingX, y: ((bounds.height - size.height) / 2).rounded(), width: bounds.width - 2 * paddingX, height: ceil(size.height)),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            return
        }
        // The first line's middle: the middle of the row when compact, else of its first line of text.
        let middle = spec.compact ? bounds.height / 2 : StatusBarLook.rowPaddingY + StatusBarLook.rowTextLeading / 2
        var x = paddingX
        let slot: CGFloat
        switch spec.leading {
        case .dot(let tone):
            slot = StatusBarLook.dotSlot
            if let tone {
                StatusBarLook.toneColor(tone).setFill()
                let size = StatusBarLook.dot
                NSBezierPath(ovalIn: CGRect(x: x + (slot - size) / 2, y: middle - size / 2, width: size, height: size)).fill()
            }
        case .check(let on):
            slot = StatusBarLook.checkSlot
            if on { StatusBarLook.drawSymbol("checkmark", in: CGRect(x: x, y: middle - slot / 2, width: slot, height: slot), color: tokens.text.color()) }
        case .symbol(let name):
            slot = StatusBarLook.checkSlot
            StatusBarLook.drawSymbol(name, in: CGRect(x: x, y: middle - slot / 2, width: slot, height: slot), color: tokens.soft.color())
        }
        x += slot + StatusBarLook.rowGap
        let checkRoom = spec.selected ? StatusBarLook.checkSlot + StatusBarLook.rowGap : 0
        let room = max(0, bounds.width - paddingX - checkRoom - x)
        let words = StatusBarLook.menuText(spec.text, size: StatusBarLook.menuFont, color: tokens.text.color())
        let textHeight = ceil(words.size().height)
        words.draw(
            with: CGRect(x: x, y: (middle - textHeight / 2).rounded(), width: room, height: textHeight), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        if !spec.compact {
            for (index, line) in detailLines.enumerated() {
                let quiet = StatusBarLook.menuText(line, size: StatusBarLook.menuDetailFont, color: tokens.soft.color())
                let height = ceil(quiet.size().height)
                let lineTop = StatusBarLook.rowPaddingY + StatusBarLook.rowTextLeading + CGFloat(index) * StatusBarLook.rowDetailLeading
                quiet.draw(
                    with: CGRect(x: x, y: lineTop + ((StatusBarLook.rowDetailLeading - height) / 2).rounded(), width: room, height: height),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            }
        }
        if spec.selected {
            let check = StatusBarLook.checkSlot
            StatusBarLook.drawSymbol(
                "checkmark", in: CGRect(x: bounds.width - paddingX - check, y: middle - check / 2, width: check, height: check), color: tokens.text.color())
        }
    }
}

/// The card's color fading over an edge of a menu that scrolls; the pointer goes through.
@MainActor
final class StatusBarMenuFade: NSView {
    /// From the card's color at the top to clear at the bottom: the top edge.
    private let down: Bool

    init(down: Bool) {
        self.down = down
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let card = Theme.style.raised.color()
        let clear = card.withAlphaComponent(0)
        // In a flipped view the angle 90 runs from the top down.
        NSGradient(starting: down ? card : clear, ending: down ? clear : card)?.draw(in: bounds, angle: 90)
    }
}

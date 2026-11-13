import AppKit
import PitwallKit
import QuartzCore

// Card A2. The pieces that the Focus shell draws with: the base button, the
// rail row, the tool button, the terminal tab, a label button, an icon button
// and the drawer. Every one takes its numbers from `Theme`.

/// A view whose y grows from the top, as the sheet reads.
@MainActor
class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// The place of the terminal. In the drawer it paints the color of the
/// window behind the terminal itself: a terminal does not draw over a
/// color that a layer holds when the window is drawn into a picture.
@MainActor
final class TerminalSlotView: FlippedView {
    var fill: NSColor? {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let fill else { return }
        fill.setFill()
        bounds.fill()
    }
}

/// A text field with the font and the color of the sheet.
@MainActor
func shellLabel(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = font
    field.textColor = color
    field.lineBreakMode = .byTruncatingTail
    field.maximumNumberOfLines = 1
    return field
}

/// The size of `string` in `font`, rounded up as the sheet rounds text.
@MainActor
func shellTextSize(_ string: String, font: NSFont) -> NSSize {
    let size = (string as NSString).size(withAttributes: [.font: font])
    return NSSize(width: ceil(size.width), height: ceil(size.height))
}

/// The size that `field` needs for its own text and font. The cell adds its
/// insets, so this is the width at which the field stops showing "…".
@MainActor
func fittedSize(_ field: NSTextField) -> NSSize {
    if let cell = field.cell {
        let size = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: 10_000, height: 100))
        return NSSize(width: ceil(size.width), height: ceil(size.height))
    }
    return shellTextSize(field.stringValue, font: field.font ?? Theme.Font.ui(Theme.Metric.headerMetaSize))
}

/// A 1-point line in the color of the sheet.
@MainActor
func shellLine() -> NSView {
    let view = NSView()
    view.wantsLayer = true
    view.layer?.backgroundColor = Theme.Color.line.cgColor
    return view
}

/// A view with no title and no border that reports a click. A click never
/// changes `state`: the owner sets it from the model.
@MainActor
class ShellButton: NSButton {
    var onClick: (@MainActor () -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
        wantsLayer = true
        focusRingType = .none
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ShellButton is made in code")
    }

    override var isFlipped: Bool { true }

    /// A subview never takes the click: the button does.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    /// Puts an SF Symbol of `size` on the button, tinted with `color`.
    func setSymbol(_ name: String, size: CGFloat, color: NSColor) {
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        image?.isTemplate = true
        self.image = image
        imagePosition = .imageOnly
        imageScaling = .scaleProportionallyDown
        contentTintColor = color
    }

    @objc private func fire() {
        onClick?()
    }
}

/// One row of the rail: a dot, and the white mark of the selected row.
@MainActor
final class RailRowButton: ShellButton {
    private let dotView = NSView()
    private let markView = NSView()

    func configure(item: RailItem) {
        identifier = NSUserInterfaceItemIdentifier(ShellID.railItem(item.id))
        toolTip = item.label

        let color = NSColor(hexString: item.colorHex) ?? Theme.Color.mute
        dotView.wantsLayer = true
        dotView.layer?.backgroundColor = color.cgColor
        dotView.layer?.cornerRadius = Theme.Metric.railDot / 2
        if dotView.superview == nil { addSubview(dotView) }

        if item.selected {
            markView.wantsLayer = true
            markView.layer?.backgroundColor = Theme.Color.text.cgColor
            markView.layer?.cornerRadius = Theme.Metric.railMarkWidth / 2
            markView.layer?.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
            if markView.superview == nil { addSubview(markView) }
        } else {
            markView.removeFromSuperview()
        }

        if item.pulses {
            pulse()
        }
    }

    /// The working dot fades between full and 35 percent, 1.6 seconds a round.
    private func pulse() {
        guard let layer = dotView.layer, layer.animation(forKey: "pulse") == nil else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 1.0
        animation.toValue = 0.35
        animation.duration = 0.8
        animation.autoreverses = true
        animation.repeatCount = .infinity
        layer.add(animation, forKey: "pulse")
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        dotView.frame = NSRect(
            x: (bounds.width - Theme.Metric.railDot) / 2,
            y: (height - Theme.Metric.railDot) / 2,
            width: Theme.Metric.railDot,
            height: Theme.Metric.railDot
        )
        markView.frame = NSRect(
            x: 0,
            y: (height - Theme.Metric.railMarkHeight) / 2,
            width: Theme.Metric.railMarkWidth,
            height: Theme.Metric.railMarkHeight
        )
    }
}

/// One button of the icon bar. The open drawer is pressed.
@MainActor
final class ToolButton: ShellButton {
    func configure(kind: DrawerKind, isOpen: Bool) {
        identifier = NSUserInterfaceItemIdentifier(ShellID.tool(kind))
        toolTip = kind.title
        // The marks of design 15, drawn from their outlines (`ShellMark`).
        image = ShellMark.tool(kind).image(size: Theme.Metric.toolIcon, color: isOpen ? Theme.Color.text : Theme.Color.mute)
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        layer?.cornerRadius = Theme.Metric.toolButtonRadius
        layer?.backgroundColor = isOpen ? Theme.Color.hover.cgColor : nil
        state = isOpen ? .on : .off
    }
}

/// A button that only shows an SF Symbol.
@MainActor
final class IconButton: ShellButton {
    func configure(symbol: String, size: CGFloat, color: NSColor) {
        setSymbol(symbol, size: size, color: color)
    }
}

/// A button that only shows a short label, as the button of the rail.
@MainActor
final class TextButton: ShellButton {
    private let label = NSTextField(labelWithString: "")

    func configure(text: String) {
        label.stringValue = text
        label.font = Theme.Font.ui(11, .semibold)
        label.textColor = Theme.Color.text
        label.isEditable = false
        label.isSelectable = false
        label.drawsBackground = false
        label.isBezeled = false
        if label.superview == nil { addSubview(label) }
        layer?.cornerRadius = Theme.Metric.railButtonRadius
        layer?.backgroundColor = Theme.Color.raised.cgColor
    }

    override func layout() {
        super.layout()
        let size = fittedSize(label)
        label.frame = NSRect(
            x: (bounds.width - size.width) / 2,
            y: (bounds.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }
}

/// One terminal tab: the dot and the name of its machine, its title, and its
/// status word when the status is not live.
@MainActor
final class TabButton: ShellButton {
    private let dotView = NSView()
    private let titleField = shellLabel("", font: Theme.Font.mono(Theme.Metric.tabTitleSize), color: Theme.Color.text)
    private let hostField = shellLabel("", font: Theme.Font.ui(Theme.Metric.tabHostSize), color: Theme.Color.mute)
    private let statusField = shellLabel("", font: Theme.Font.ui(Theme.Metric.tabHostSize), color: Theme.Color.mute)

    func configure(tab: TerminalTab, host: HostChip, selected: Bool) {
        identifier = NSUserInterfaceItemIdentifier(ShellID.tab(tab.id))
        toolTip = "\(tab.title) on \(host.name)"
        state = selected ? .on : .off

        layer?.cornerRadius = Theme.Metric.tabRadius
        layer?.backgroundColor = selected ? Theme.Color.hover.cgColor : nil

        let hostColor = NSColor(hexString: host.colorHex) ?? Theme.Color.mute
        dotView.wantsLayer = true
        dotView.layer?.backgroundColor = hostColor.cgColor
        dotView.layer?.cornerRadius = Theme.Metric.tabDot / 2
        if dotView.superview == nil { addSubview(dotView) }

        titleField.stringValue = tab.title
        titleField.textColor = selected ? Theme.Color.text : Theme.Color.mute
        if titleField.superview == nil { addSubview(titleField) }

        hostField.stringValue = host.name
        hostField.textColor = hostColor
        if hostField.superview == nil { addSubview(hostField) }

        let dimmed = tab.status == .paused || tab.status == .offline || tab.status == .ended
        dotView.alphaValue = dimmed ? 0.45 : 1
        hostField.alphaValue = dimmed ? 0.45 : 1

        if let word = TabButton.statusWord(tab.status) {
            statusField.stringValue = word
            statusField.identifier = NSUserInterfaceItemIdentifier(ShellID.tabStatus(tab.id))
            if statusField.superview == nil { addSubview(statusField) }
        } else {
            statusField.removeFromSuperview()
        }
    }

    static func statusWord(_ status: TerminalTab.Status) -> String? {
        switch status {
        case .live: nil
        case .catchingUp: "catching up"
        case .paused: "paused"
        case .offline: "offline"
        case .ended: "ended"
        }
    }

    /// The width of a tab: the sum of its paddings and its parts.
    func measuredWidth() -> CGFloat {
        let titleWidth = fittedSize(titleField).width
        let hostWidth = fittedSize(hostField).width
        var width = Theme.Metric.tabPaddingX + Theme.Metric.tabDot + Theme.Metric.tabInnerGap + titleWidth
            + Theme.Metric.tabInnerGap + hostWidth
        if statusField.superview != nil {
            width += Theme.Metric.tabInnerGap + fittedSize(statusField).width
        }
        return width + Theme.Metric.tabPaddingX
    }

    override func layout() {
        super.layout()
        let dotSize = Theme.Metric.tabDot
        dotView.frame = NSRect(x: Theme.Metric.tabPaddingX, y: (bounds.height - dotSize) / 2, width: dotSize, height: dotSize)
        var x = Theme.Metric.tabPaddingX + dotSize + Theme.Metric.tabInnerGap
        place(titleField, at: &x)
        place(hostField, at: &x)
        if statusField.superview != nil {
            place(statusField, at: &x)
        }
    }

    private func place(_ field: NSTextField, at x: inout CGFloat) {
        let size = fittedSize(field)
        field.frame = NSRect(x: x, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
        x += size.width + Theme.Metric.tabInnerGap
    }
}

/// The drawer that lies over the middle pane. It shows a title, a close
/// button, and one line of text or, for the Terminal drawer of a workspace
/// that shows its chat, the terminal tabs and the terminal.
@MainActor
final class DrawerPanel: FlippedView {
    var onClose: (@MainActor () -> Void)?
    /// The drawer that this panel shows.
    private(set) var kind: DrawerKind?
    /// Card A35: what the owner of the drawer shows under its head.
    private var body: NSView?

    private let titleField = shellLabel("", font: Theme.Font.ui(Theme.Metric.drawerTitleSize, .semibold), color: Theme.Color.text)
    private let metaField = shellLabel("", font: Theme.Font.ui(Theme.Metric.drawerMetaSize), color: Theme.Color.mute)
    private let emptyField = shellLabel("", font: Theme.Font.ui(13), color: Theme.Color.mute)
    private let closeButton = IconButton(frame: .zero)
    private var tabBar: NSView?
    private var tabLine: NSView?
    private var slot: NSView?

    func configure(kind: DrawerKind, meta: String = "") {
        self.kind = kind
        identifier = NSUserInterfaceItemIdentifier(ShellID.drawer)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.surface.cgColor
        layer?.borderColor = Theme.Color.lineStrong.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = Theme.Metric.drawerRadius
        layer?.masksToBounds = true

        titleField.stringValue = kind.title
        titleField.identifier = NSUserInterfaceItemIdentifier(ShellID.drawerTitle)
        if titleField.superview == nil { addSubview(titleField) }

        metaField.stringValue = meta
        metaField.identifier = NSUserInterfaceItemIdentifier(ShellID.drawerMeta)
        if meta.isEmpty {
            metaField.removeFromSuperview()
        } else if metaField.superview == nil {
            addSubview(metaField)
        }

        emptyField.stringValue = kind.emptyText
        emptyField.identifier = NSUserInterfaceItemIdentifier(ShellID.drawerEmptyText)
        if emptyField.superview == nil { addSubview(emptyField) }

        closeButton.identifier = NSUserInterfaceItemIdentifier(ShellID.drawerClose)
        closeButton.toolTip = "Close \(kind.title)"
        closeButton.configure(symbol: "xmark", size: 13, color: Theme.Color.mute)
        closeButton.onClick = { [weak self] in self?.onClose?() }
        if closeButton.superview == nil { addSubview(closeButton) }
    }

    /// Fills the body with the terminals: the tab row under the head, a
    /// line, and the terminal on the color of the window down to the
    /// bottom. `isEmpty`: no terminal yet, the line of text says how to
    /// open one.
    func setTerminals(tabBar: NSView, line: NSView, slot: NSView, isEmpty: Bool) {
        self.tabBar = tabBar
        tabLine = line
        self.slot = slot
        (slot as? TerminalSlotView)?.fill = Theme.Color.bg
        addSubview(slot)
        addSubview(line)
        addSubview(tabBar)
        if isEmpty {
            emptyField.stringValue = "No terminal yet. Open one with +."
            emptyField.textColor = Theme.Color.mute
            // Over the slot, which is black.
            addSubview(emptyField)
        } else {
            emptyField.removeFromSuperview()
        }
    }

    /// Fills the body with a view of the owner of the drawer, from the head
    /// down to the bottom. `nil`: the line of text shows again.
    func setBody(_ view: NSView?) {
        if body !== view {
            if body?.superview === self { body?.removeFromSuperview() }
            body = view
        }
        if let view {
            if view.superview !== self { addSubview(view) }
            emptyField.isHidden = true
        } else {
            emptyField.isHidden = false
        }
        needsLayout = true
    }

    /// A click in the drawer never reaches the chat under it.
    override func mouseDown(with event: NSEvent) {}

    override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height
        let head = Theme.Metric.drawerHeaderHeight
        let closeSide: CGFloat = 28

        let titleSize = fittedSize(titleField)
        titleField.frame = NSRect(x: Theme.Metric.drawerTitleLeft, y: (head - titleSize.height) / 2, width: titleSize.width, height: titleSize.height)

        closeButton.frame = NSRect(x: width - 10 - closeSide, y: (head - closeSide) / 2, width: closeSide, height: closeSide)

        if metaField.superview != nil {
            let metaSize = fittedSize(metaField)
            let metaX = titleField.frame.maxX + 10
            // On the base line of the title, which is a larger text.
            metaField.frame = NSRect(
                x: metaX, y: (head - metaSize.height) / 2 + 1, width: max(0, min(metaSize.width, closeButton.frame.minX - 10 - metaX)),
                height: metaSize.height)
        }

        var bodyTop = head
        if let tabBar, let tabLine, let slot {
            tabBar.frame = NSRect(x: 0, y: head, width: width, height: Theme.Metric.tabBarHeight)
            tabLine.frame = NSRect(x: 0, y: tabBar.frame.maxY, width: width, height: 1)
            slot.frame = NSRect(x: 0, y: tabLine.frame.maxY, width: width, height: max(0, height - tabLine.frame.maxY))
            bodyTop = tabLine.frame.maxY
        }

        body?.frame = NSRect(x: 0, y: head, width: width, height: max(0, height - head))

        let emptySize = fittedSize(emptyField)
        let bodyHeight = height - bodyTop
        emptyField.frame = NSRect(
            x: (width - emptySize.width) / 2, y: bodyTop + (bodyHeight - emptySize.height) / 2, width: emptySize.width, height: emptySize.height)
    }
}

/// The host chip of the header. A click reports through `onClick`: its
/// owner opens the menu of the host (card A35).
@MainActor
final class HostChipView: FlippedView {
    var onClick: (@MainActor () -> Void)?

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }
}

/// The count on an icon of the icon bar (design 15, line 1018): a round
/// badge of `Theme.Review.countBadge` on `raised`, its number in `soft`,
/// with a ring of 2 in the color of the window around it. With a count of
/// 0 it is hidden. It takes no click.
@MainActor
final class ToolBadgeView: NSView {
    private let label = NSTextField(labelWithString: "")

    var count: Int {
        didSet {
            label.stringValue = NextUnread.countText(count)
            isHidden = count == 0
            invalidateIntrinsicContentSize()
            needsDisplay = true
            needsLayout = true
        }
    }

    init(count: Int) {
        self.count = count
        super.init(frame: .zero)
        label.font = Theme.Font.ui(Theme.Review.countBadgeSize, .semibold)
        label.textColor = Theme.Color.soft
        label.alignment = .center
        label.stringValue = NextUnread.countText(count)
        addSubview(label)
        isHidden = count == 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ToolBadgeView is made in code")
    }

    private static let ring: CGFloat = 2

    override func draw(_ dirtyRect: NSRect) {
        guard count > 0 else { return }
        Theme.Color.bg.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        let inner = bounds.insetBy(dx: Self.ring, dy: Self.ring)
        Theme.Color.raised.setFill()
        NSBezierPath(roundedRect: inner, xRadius: inner.height / 2, yRadius: inner.height / 2).fill()
    }

    override var intrinsicContentSize: NSSize {
        guard count > 0 else { return .zero }
        let look = Theme.Review.self
        let text = label.fittingSize.width
        let width = label.stringValue.count > 1 ? max(look.countBadge, text + 2 * look.countBadgePaddingX) : look.countBadge
        return NSSize(width: width + 2 * Self.ring, height: look.countBadge + 2 * Self.ring)
    }

    override func layout() {
        super.layout()
        let text = label.fittingSize
        label.frame = NSRect(x: (bounds.width - text.width) / 2, y: (bounds.height - text.height) / 2, width: text.width, height: text.height)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

import AppKit
import BastionKit

// Card A725. The banner of a host that is newer than this app
// (CONTRACTS-7.md 2.6), under the title bar of the window that shows that
// host. It blocks nothing: the dock moves down by its height, and its close
// button takes it away for this build of the app and this host.

/// A strip as wide as the window: the theme's accent at a low strength over
/// the window's color, the sign of "update" in the accent, the first
/// sentence in `text`, the second in `soft`, and a close button at the right
/// end. It draws itself with `draw(_:)`, as the other parts of the title
/// bar, so that a picture of the window holds it.
@MainActor
final class DockNewerHostView: NSView {
    static let id = "dock.newerHost"
    static let height: CGFloat = 34
    private static let lead: CGFloat = 16
    private static let icon: CGFloat = 14
    private static let iconGap: CGFloat = 8
    private static let closeSize: CGFloat = 22
    private static let closeTrail: CGFloat = 8
    private static let font: CGFloat = 12.5
    /// The accent over the window's color.
    private static let wash: CGFloat = 0.14

    /// The words of the banner (`AppModel.newerText`).
    var text = "" {
        didSet {
            guard text != oldValue else { return }
            setAccessibilityLabel(text)
            toolTip = text
            needsDisplay = true
        }
    }
    var onClose: (@MainActor () -> Void)? {
        didSet { close.onPress = onClose }
    }
    private let style: StyleModel
    private let close: DockNewerHostClose

    init(style: StyleModel) {
        self.style = style
        close = DockNewerHostClose(style: style)
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        addSubview(close)
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    @objc private func styleChanged(_ note: Notification) {
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        close.frame = CGRect(
            x: bounds.width - Self.closeTrail - Self.closeSize, y: ((bounds.height - Self.closeSize) / 2).rounded(), width: Self.closeSize,
            height: Self.closeSize)
    }

    override func draw(_ dirtyRect: NSRect) {
        let tokens = style.tokens
        Theme.mix(tokens.accent.color(), tokens.window.color(), Self.wash).setFill()
        bounds.fill()
        tokens.lineColor.setFill()
        CGRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()

        let iconBox = CGRect(x: Self.lead, y: ((bounds.height - Self.icon) / 2).rounded(), width: Self.icon, height: Self.icon)
        let configuration = NSImage.SymbolConfiguration(pointSize: Self.icon, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [tokens.accent.color()]))
        NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)?
            .draw(in: iconBox)

        // The first sentence says what happened, the second what to do.
        let split = text.range(of: ". ").map { text.index($0.lowerBound, offsetBy: 2) } ?? text.endIndex
        let words = NSMutableAttributedString(
            string: String(text[..<split]), attributes: [.font: tokens.font(Self.font, .medium), .foregroundColor: tokens.text.color()])
        words.append(NSAttributedString(string: String(text[split...]), attributes: [.font: tokens.font(Self.font), .foregroundColor: tokens.soft.color()]))
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        words.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: words.length))
        let x = iconBox.maxX + Self.iconGap
        let size = words.size()
        let room = close.frame.minX - Self.iconGap - x
        guard room > 0 else { return }
        words.draw(
            with: CGRect(x: x, y: ((bounds.height - size.height) / 2).rounded(), width: room, height: ceil(size.height)),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// The close button of the banner: the dock's × in `soft`, on the hover
/// wash of the title bar's buttons under the pointer.
@MainActor
final class DockNewerHostClose: NSView {
    static let id = "dock.newerHost.close"
    var onPress: (@MainActor () -> Void)?
    private let style: StyleModel
    private var hovered = false {
        didSet { needsDisplay = true }
    }

    init(style: StyleModel) {
        self.style = style
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Close")
        toolTip = "Close"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onPress?()
    }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let tokens = style.tokens
        if hovered {
            tokens.text.color(tokens.tintAlpha).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: DockMetrics.headerButtonRadius / 1.5, yRadius: DockMetrics.headerButtonRadius / 1.5).fill()
        }
        DockGlyph.close.draw(in: bounds, size: DockMetrics.closeGlyph, color: tokens.soft.color())
    }
}

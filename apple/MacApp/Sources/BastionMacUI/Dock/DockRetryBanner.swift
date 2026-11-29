import AppKit
import BastionKit

// Card A1901 (to-do 24). The line at the top of the window while
// `Limits.retryBannerChats` chats or more retry a request at once (Anthropic
// is down or overloaded): "Anthropic is having trouble · 4 chats are
// retrying", and at its right end a link to Anthropic's status page. Each
// chat keeps its own line. It blocks nothing: the dock moves down by its
// height, and it goes by itself when the chats stop retrying
// (CONTRACTS-3.md 5.11).

/// A strip as wide as the window, in the look of the banner of a newer host
/// (`DockNewerHostView`) with the warning color: amber at a low strength
/// over the window's color, the sign of a retry in amber, the first part of
/// `text` in `text`, the rest in `soft`, and the link at the right end. It
/// draws itself with `draw(_:)`, so that a picture of the window holds it.
@MainActor
final class DockRetryBannerView: NSView {
    static let id = "dock.retryBanner"
    static let height: CGFloat = 34
    private static let lead: CGFloat = 16
    private static let icon: CGFloat = 13
    private static let iconGap: CGFloat = 8
    private static let trail: CGFloat = 12
    private static let font: CGFloat = 12.5
    /// Amber over the window's color.
    private static let wash: CGFloat = 0.12

    /// `RetryLine.banner(retrying:)`.
    var text = "" {
        didSet {
            guard text != oldValue else { return }
            setAccessibilityLabel(text)
            toolTip = text
            needsDisplay = true
        }
    }
    var onOpenStatus: (@MainActor () -> Void)? {
        didSet { link.onPress = onOpenStatus }
    }
    private let style: StyleModel
    private let link: DockRetryBannerLink

    init(style: StyleModel) {
        self.style = style
        link = DockRetryBannerLink(style: style)
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        addSubview(link)
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    @objc private func styleChanged(_ note: Notification) {
        needsDisplay = true
        link.needsDisplay = true
    }

    override func layout() {
        super.layout()
        let size = link.intrinsicContentSize
        link.frame = CGRect(
            x: bounds.width - Self.trail - size.width, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let tokens = style.tokens
        Theme.mix(Theme.Color.amber, tokens.window.color(), Self.wash).setFill()
        bounds.fill()
        tokens.lineColor.setFill()
        CGRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()

        let iconBox = CGRect(x: Self.lead, y: ((bounds.height - Self.icon) / 2).rounded(), width: Self.icon, height: Self.icon)
        let configuration = NSImage.SymbolConfiguration(pointSize: Self.icon, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [Theme.Color.amber]))
        NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)?
            .draw(in: iconBox)

        // What happens in `text`, how many chats it touches in `soft`.
        let split = text.range(of: " · ")?.lowerBound ?? text.endIndex
        let words = NSMutableAttributedString(
            string: String(text[..<split]), attributes: [.font: tokens.font(Self.font, .medium), .foregroundColor: tokens.text.color()])
        words.append(NSAttributedString(string: String(text[split...]), attributes: [.font: tokens.font(Self.font), .foregroundColor: tokens.soft.color()]))
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        words.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: words.length))
        let x = iconBox.maxX + Self.iconGap
        let size = words.size()
        let room = link.frame.minX - Self.iconGap - x
        guard room > 0 else { return }
        words.draw(
            with: CGRect(x: x, y: ((bounds.height - size.height) / 2).rounded(), width: room, height: ceil(size.height)),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// "status.anthropic.com" and an arrow that leaves the app, in amber; on the
/// hover wash of the title bar's buttons under the pointer.
@MainActor
final class DockRetryBannerLink: NSView {
    static let id = "dock.retryBanner.status"
    static let title = "status.anthropic.com"
    private static let font: CGFloat = 12.5
    private static let paddingX: CGFloat = 8
    private static let height: CGFloat = 24
    private static let arrow: CGFloat = 9
    private static let arrowGap: CGFloat = 5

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
        setAccessibilityRole(.link)
        setAccessibilityLabel("Open Anthropic's status page")
        toolTip = RetryLine.statusPage
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    private var words: NSAttributedString {
        NSAttributedString(
            string: Self.title, attributes: [.font: style.tokens.font(Self.font, .medium), .foregroundColor: Theme.Color.amber])
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: ceil(words.size().width) + Self.arrowGap + Self.arrow + 2 * Self.paddingX, height: Self.height)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onPress?()
    }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovered {
            Theme.Color.amber.withAlphaComponent(0.16).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: DockMetrics.headerButtonRadius / 1.5, yRadius: DockMetrics.headerButtonRadius / 1.5).fill()
        }
        let text = words
        let size = text.size()
        text.draw(at: CGPoint(x: Self.paddingX, y: ((bounds.height - size.height) / 2).rounded()))
        let box = CGRect(
            x: Self.paddingX + ceil(size.width) + Self.arrowGap, y: ((bounds.height - Self.arrow) / 2).rounded(), width: Self.arrow, height: Self.arrow)
        let configuration = NSImage.SymbolConfiguration(pointSize: Self.arrow, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [Theme.Color.amber]))
        NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: nil)?.withSymbolConfiguration(configuration)?.draw(in: box)
    }
}

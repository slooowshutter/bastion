import AppKit
import BastionKit

// Card A714. The notice that a terminal keeps the size of another device
// (CONTRACTS-7.md 11.4).

/// The notice over the top of a terminal that another device sized:
/// "Sized by another device. Click to fit." It is a pill, centered, in the
/// look of the other raised parts of the app: `raised`, a `lineStrong` edge,
/// the interface font. The whole pill is one button.
///
/// It draws itself with `draw(_:)` and not with layers, because a picture of
/// the terminal (`Snapshotter`) does not compose layers.
@MainActor
final class TerminalYieldBanner: NSView {
    /// The only text of the banner, and its accessibility label.
    static let text = "Sized by another device. Click to fit."

    /// The part of the text that tells what to do. It is drawn brighter.
    private static let action = "Click to fit."

    static let height: CGFloat = 30
    /// The space between the pill and the top of the terminal, and below it
    /// before the first row of a grid that the host sized.
    static let inset: CGFloat = 8
    private static let paddingX: CGFloat = 14
    private static let radius: CGFloat = 8
    private static let font = Theme.Font.ui(Theme.Metric.tabTitleSize, .medium)

    /// Called for a click anywhere on the banner.
    var onClick: (@MainActor () -> Void)?

    private var hovering = false

    init() {
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(Self.text)
        setAccessibilityIdentifier("terminal.yieldBanner")
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("TerminalYieldBanner is made in code")
    }

    /// The size of the pill: the text and its padding.
    static var fittingSize: NSSize {
        let text = shellTextSize(Self.text, font: Self.font)
        return NSSize(width: text.width + 2 * paddingX, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let pill = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Self.radius, yRadius: Self.radius)
        (hovering ? Theme.Color.hover : Theme.Color.raised).setFill()
        pill.fill()
        Theme.Color.lineStrong.setStroke()
        pill.lineWidth = 1
        pill.stroke()

        let lead = String(Self.text.dropLast(Self.action.count))
        let text = NSMutableAttributedString(
            string: lead, attributes: [.font: Self.font, .foregroundColor: Theme.Color.soft])
        text.append(
            NSAttributedString(
                string: Self.action, attributes: [.font: Self.font, .foregroundColor: Theme.Color.text]))
        let size = text.size()
        text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    // A click on a banner of a window that is not in front also counts.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        needsDisplay = true
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }
}

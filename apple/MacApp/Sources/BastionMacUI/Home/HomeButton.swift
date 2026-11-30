import AppKit
import BastionKit

// Part 22, card A2206 (CONTRACTS-22.md 6.2 rules 3 and 4). The house of the
// title bar: the button at its right that turns Home on and off (the web's
// `IconButton` with `House`, `v11-graphite-dock.tsx` 1671), and the glyph
// before "Home" in place of the workspace's name while Home is on (1643).

/// Lucide's `house`, on its 24-point grid, stroked as the dock's other line icons are.
enum HomeGlyph {
    @MainActor
    static func draw(in box: CGRect, size: CGFloat, color: NSColor) {
        let scale = size / 24
        let origin = CGPoint(x: box.midX - size / 2, y: box.midY - size / 2)
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * scale, y: origin.y + y * scale) }
        // A quarter circle of radius r is a cubic with its controls at 0.5523 r along the tangents.
        let round: CGFloat = 2 * 0.5523
        let path = NSBezierPath()
        // `M3 10a2 2 0 0 1 .709-1.528l7-5.999a2 2 0 0 1 2.582 0l7 5.999A2 2 0 0 1 21 10v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z`:
        // the walls and the roof, its three upper corners rounded.
        path.move(to: at(3, 10))
        path.curve(to: at(3.709, 8.472), controlPoint1: at(3, 9.41), controlPoint2: at(3.26, 8.86))
        path.line(to: at(10.709, 2.473))
        path.curve(to: at(13.291, 2.473), controlPoint1: at(11.46, 1.83), controlPoint2: at(12.54, 1.83))
        path.line(to: at(20.291, 8.472))
        path.curve(to: at(21, 10), controlPoint1: at(20.74, 8.86), controlPoint2: at(21, 9.41))
        path.line(to: at(21, 19))
        path.curve(to: at(19, 21), controlPoint1: at(21, 19 + round), controlPoint2: at(19 + round, 21))
        path.line(to: at(5, 21))
        path.curve(to: at(3, 19), controlPoint1: at(5 - round, 21), controlPoint2: at(3, 19 + round))
        path.close()
        // `M15 21v-8a1 1 0 0 0-1-1h-4a1 1 0 0 0-1 1v8`: the door.
        let small = round / 2
        path.move(to: at(15, 21))
        path.line(to: at(15, 13))
        path.curve(to: at(14, 12), controlPoint1: at(15, 13 - small), controlPoint2: at(14 + small, 12))
        path.line(to: at(10, 12))
        path.curve(to: at(9, 13), controlPoint1: at(10 - small, 12), controlPoint2: at(9, 13 - small))
        path.line(to: at(9, 21))
        path.lineWidth = DockMetrics.iconStroke * scale
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }
}

/// The house at the right of the title bar: quiet, `tint` under the pointer, lit with `press` while Home is on.
@MainActor
final class HomeButtonView: NSView {
    static let id = "home.button"

    /// True while Home is on: the button is lit.
    var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            needsDisplay = true
            setAccessibilityValue(isOn ? "On" : "Off")
        }
    }
    var onClick: (@MainActor () -> Void)?
    private let style: StyleModel
    private var hovered = false {
        didSet { if hovered != oldValue { needsDisplay = true } }
    }

    init(style: StyleModel) {
        self.style = style
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityValue("Off")
        say(HomeText.title)
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    @objc private func styleChanged(_ note: Notification) {
        needsDisplay = true
    }

    /// Its label and tooltip: "Home", or "Back to …" while Home is on.
    func say(_ label: String) {
        setAccessibilityLabel(label)
        toolTip = "\(label) (⇧⌘H)"
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect]
        addTrackingArea(NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let tokens = style.tokens
        if isOn || hovered {
            tokens.text.color(isOn ? tokens.pressAlpha : tokens.tintAlpha).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: DockMetrics.headerButtonRadius, yRadius: DockMetrics.headerButtonRadius).fill()
        }
        HomeGlyph.draw(in: bounds, size: HomeMetrics.glyph, color: isOn || hovered ? tokens.text.color() : Theme.List.mute)
    }
}

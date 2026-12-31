import AppKit
import BastionKit

/// Drawing that the views of the quiet design share.
@MainActor
enum QuietPaint {
    /// How far the end of a line too long for its room dissolves into the ground.
    static let fade: CGFloat = 20

    /// One line of `text` in the middle of the height of `rect`. A line too long for the rect dissolves
    /// into `ground` at its end: it is never cut with "…".
    static func line(_ text: NSAttributedString, in rect: CGRect, ground: NSColor) {
        guard rect.width > 0 else { return }
        let size = text.size()
        let origin = CGPoint(x: rect.minX, y: (rect.midY - size.height / 2).rounded())
        guard size.width > rect.width else {
            text.draw(at: origin)
            return
        }
        NSGraphicsContext.saveGraphicsState()
        rect.clip()
        text.draw(at: origin)
        let width = min(fade, rect.width)
        NSGradient(starting: ground.withAlphaComponent(0), ending: ground)?
            .draw(in: CGRect(x: rect.maxX - width, y: rect.minY, width: width, height: rect.height), angle: 0)
        NSGraphicsContext.restoreGraphicsState()
    }

    static func text(_ string: String, size: CGFloat = Quiet.text, weight: NSFont.Weight = .regular, color: NSColor, mono: Bool = false) -> NSAttributedString {
        let font = mono ? Theme.style.monoFont(size, weight) : Theme.style.font(size, weight)
        return NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
    }

    /// The ground of a row under the pointer or selected: the text's color at `alpha` over `base`, as one
    /// opaque color, so the end of a long line can dissolve into it.
    static func ground(_ base: NSColor, wash alpha: Double) -> NSColor {
        Theme.mix(Theme.Color.text, base, alpha)
    }

    /// The wash of a row or a button: the text's color at `alpha`.
    static func wash(_ rect: CGRect, alpha: Double, radius: CGFloat = Quiet.radius) {
        Theme.Color.text.withAlphaComponent(alpha).setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    static func symbol(_ name: String, in box: CGRect, size: CGFloat = 14, weight: NSFont.Weight = .regular, color: NSColor) {
        guard let image = StatusBarParts.symbol(name, size: size, weight: weight) else { return }
        StatusBarParts.tint(image, centredIn: box, color: color)
    }

    static func dot(_ color: NSColor, in box: CGRect, side: CGFloat = Quiet.dot) {
        color.setFill()
        NSBezierPath(ovalIn: CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)).fill()
    }
}

/// How selected and how hovered a row or a tab is: the text's color at these shares.
enum QuietWash {
    static let hover = 0.05
    static let selected = 0.07
    static let pressed = 0.09
}

/// A small button of a bar: a line icon, a wash under the pointer.
@MainActor
final class QuietIcon: HoverControl {
    var symbol: String { didSet { if symbol != oldValue { needsDisplay = true } } }
    /// Stays lit: what it opens is open.
    var isOn = false { didSet { if isOn != oldValue { needsDisplay = true } } }
    /// A dot at its top right, in this color: something waits behind it.
    var badge: NSColor? { didSet { if badge != oldValue { needsDisplay = true } } }

    init(_ symbol: String, id: String, help: String) {
        self.symbol = symbol
        super.init()
        identifier = NSUserInterfaceItemIdentifier(id)
        toolTip = help
        setAccessibilityLabel(help)
        focusRingType = .exterior
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let lit = isHovered || isHighlighted || isOn
        if lit { QuietPaint.wash(bounds, alpha: isHighlighted ? QuietWash.pressed : isOn && !isHovered ? QuietWash.selected : QuietWash.hover) }
        QuietPaint.symbol(symbol, in: bounds, color: lit ? Theme.Color.text : Theme.Color.soft)
        if let badge {
            QuietPaint.dot(badge, in: CGRect(x: bounds.maxX - 11, y: 5, width: 6, height: 6))
        }
    }
}

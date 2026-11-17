import AppKit
import PitwallKit

/// The lengths and alphas of the dock that `StyleTokens` does not have yet,
/// in one place. Each is listed in tasks/A902-report.md, so the real card can
/// move it into the tokens. The values are the web's (v11-graphite-dock.tsx).
public enum Metrics {
    /// The title bar above the dock (the web's header, `h-11`).
    public static let titleBar: CGFloat = 44
    /// The one line between flush groups.
    static let line: CGFloat = 1
    static let tabFont: CGFloat = 13
    static let asideFont: CGFloat = 12
    static let monoTabFont: CGFloat = 12.5
    /// Inside a tab: the space on each side, and between its parts.
    static let tabPadding: CGFloat = 10
    static let tabSpacing: CGFloat = 8
    /// The close button of a tab, its glyph, and how far it reaches into the
    /// tab's padding (`-mr-1.5`).
    static let closeButton: CGFloat = 20
    static let closeGlyph: CGFloat = 13
    static let closeOverlap: CGFloat = 6
    /// The count after a title sits this much closer to it (`-ml-0.5`).
    static let asideTuck: CGFloat = 2
    /// The accent edge of a flush tab in front.
    static let accentEdge: CGFloat = 2
    /// The "+" after the tabs, its glyph, and the space before it.
    static let plusButton: CGFloat = 28
    static let plusGlyph: CGFloat = 15
    static let plusLead: CGFloat = 4
    /// Line icons are Lucide's: a 24-point grid and this stroke on it.
    static let iconStroke: CGFloat = 1.6
    /// The drop target: `text` at these alphas, and its corner when groups
    /// are apart (flush groups have square ones).
    static let dropFillAlpha = 0.07
    static let dropBorderAlpha = 0.22
    static let dropRadius: CGFloat = 12
    /// How far cut text dissolves at its end.
    static let fade: CGFloat = 28
    /// The tab that follows the pointer, and the one it left, until it lands.
    static let ghostAlpha = 0.92
    static let draggedTabAlpha = 0.5
    /// How far the pointer goes before a press on a tab becomes a drag.
    static let dragThreshold: CGFloat = 4
    /// No group is resized under this.
    static let minGroup: CGFloat = 100
    /// A sash is at least this wide to grab, also on a 1-point line.
    static let sashGrab: CGFloat = 6
    /// The edge zones of a group: this share of it on each side (Dockview's 20 percent).
    static let edgeZone: CGFloat = 0.2
    /// The placeholder of a panel.
    static let contentInset: CGFloat = 20
    static let contentTitleGap: CGFloat = 8
    static let contentTitle: CGFloat = 15
    static let contentText: CGFloat = 13
    static let contentLeading: CGFloat = 22
    /// The header: title and branch, after the window's buttons.
    static let windowTitle: CGFloat = 14
    static let branchFont: CGFloat = 12.5
    static let titleLead: CGFloat = 96
    static let titleSpacing: CGFloat = 12
    static let branchGlyph: CGFloat = 13
    static let branchSpacing: CGFloat = 6
    static let lightsLead: CGFloat = 20
    static let lightsSpacing: CGFloat = 20
}

extension RGB {
    func color(_ alpha: Double = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: alpha)
    }
}

extension StyleTokens {
    /// The tokens of the theme `id`, with no change of the owner. An unknown
    /// id gives the first theme.
    public static func of(_ id: String) -> StyleTokens {
        StyleTokens(ThemeLook(Themes.named(id) ?? Themes.all[0]))
    }

    var flush: Bool { split == .line }
    var lineColor: NSColor { line.color(lineAlpha) }
    /// The space between groups: the gap, or the line between flush groups.
    var groupGap: CGFloat { flush ? Metrics.line : gap }

    func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular, mono: Bool = false) -> NSFont {
        mono ? .monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
    }

    func corner(_ radius: Double, height: CGFloat) -> CGFloat {
        radius.isInfinite ? height / 2 : radius
    }
}

/// Draws one tab, in the group's bar or following the pointer.
@MainActor
struct TabArt {
    let style: StyleTokens

    private func title(_ panel: Panel, front: Bool, hover: Bool) -> NSAttributedString {
        let color = (front || hover ? style.text : style.soft).color()
        let font = style.font(panel.kind == .terminal ? Metrics.monoTabFont : Metrics.tabFont, mono: panel.kind == .terminal)
        return NSAttributedString(string: panel.title, attributes: [.font: font, .foregroundColor: color])
    }

    private func aside(_ panel: Panel) -> NSAttributedString? {
        guard let aside = panel.aside else { return nil }
        let font = NSFont.monospacedDigitSystemFont(ofSize: Metrics.asideFont, weight: .regular)
        return NSAttributedString(string: aside, attributes: [.font: font, .foregroundColor: style.soft.color()])
    }

    /// Only the tab in front keeps room for its close button, as the web
    /// does: a hovered tab shows it over the end of its title.
    func width(of panel: Panel, front: Bool) -> CGFloat {
        var width = Metrics.tabPadding * 2 + ceil(title(panel, front: true, hover: false).size().width)
        if let aside = aside(panel) { width += Metrics.tabSpacing - Metrics.asideTuck + ceil(aside.size().width) }
        return front ? width + Metrics.tabSpacing + Metrics.closeButton - Metrics.closeOverlap : width
    }

    func closeRect(in tab: CGRect) -> CGRect {
        let size = Metrics.closeButton
        return CGRect(x: tab.maxX - Metrics.tabPadding + Metrics.closeOverlap - size, y: (tab.midY - size / 2).rounded(), width: size, height: size)
    }

    /// `surface` is the color of the group's content, which a flush tab in
    /// front takes. `close` says if the close button shows, and `closeHover`
    /// if the pointer is on it.
    func draw(_ panel: Panel, in rect: CGRect, front: Bool, hover: Bool, close: Bool, closeHover: Bool, surface: NSColor) {
        let spec = style.spec
        let radius = style.corner(spec.tabRadius, height: rect.height)
        let shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        if front {
            switch spec.activeFill {
            case .raised: style.raised.color().setFill()
            case .surface: surface.setFill()
            case .clear: NSColor.clear.setFill()
            }
            shape.fill()
            drawEdge(spec.edge, of: rect)
        } else if hover {
            style.text.color(style.tintAlpha).setFill()
            shape.fill()
        }
        let button = closeRect(in: rect)
        NSGraphicsContext.saveGraphicsState()
        // The close button of a hovered tab covers the end of its title.
        if close, !front { CGRect(x: rect.minX, y: rect.minY, width: button.minX - rect.minX, height: rect.height).clip() }
        let text = title(panel, front: front, hover: hover)
        let textSize = text.size()
        var x = rect.minX + Metrics.tabPadding
        text.draw(at: CGPoint(x: x, y: (rect.midY - textSize.height / 2).rounded()))
        x += ceil(textSize.width)
        if let aside = aside(panel) {
            x += Metrics.tabSpacing - Metrics.asideTuck
            aside.draw(at: CGPoint(x: x, y: (rect.midY - aside.size().height / 2).rounded()))
        }
        NSGraphicsContext.restoreGraphicsState()
        guard close else { return }
        if closeHover {
            let corner = style.corner(spec.buttonRadius, height: button.height)
            style.text.color(style.pressAlpha).setFill()
            NSBezierPath(roundedRect: button, xRadius: corner, yRadius: corner).fill()
        }
        Glyph.close.draw(in: button, size: Metrics.closeGlyph, color: (closeHover ? style.text : style.soft).color())
    }

    /// The line that marks the tab in front: the web's `shadow` of a shape.
    private func drawEdge(_ edge: TabEdge, of rect: CGRect) {
        let accent = style.accent.color()
        let line = style.lineColor
        switch edge {
        case .none:
            return
        case .flush:
            line.setFill()
            CGRect(x: rect.minX, y: rect.minY, width: Metrics.line, height: rect.height).fill(using: .sourceOver)
            CGRect(x: rect.maxX - Metrics.line, y: rect.minY, width: Metrics.line, height: rect.height).fill(using: .sourceOver)
            accent.setFill()
            CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: Metrics.accentEdge).fill()
        case .framed, .outline, .underline:
            // The spike draws the themes of the card only: soft and flush.
            return
        }
    }
}

/// The line icons of the dock, as Lucide draws them on a 24-point grid.
enum Glyph {
    case close, plus, branch

    func draw(in box: CGRect, size: CGFloat, color: NSColor) {
        let scale = size / 24
        let origin = CGPoint(x: box.midX - size / 2, y: box.midY - size / 2)
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * scale, y: origin.y + y * scale) }
        let path = NSBezierPath()
        switch self {
        case .close:
            path.move(to: at(18, 6))
            path.line(to: at(6, 18))
            path.move(to: at(6, 6))
            path.line(to: at(18, 18))
        case .plus:
            path.move(to: at(5, 12))
            path.line(to: at(19, 12))
            path.move(to: at(12, 5))
            path.line(to: at(12, 19))
        case .branch:
            path.move(to: at(6, 3))
            path.line(to: at(6, 15))
            path.appendOval(in: CGRect(origin: at(15, 3), size: CGSize(width: 6 * scale, height: 6 * scale)))
            path.appendOval(in: CGRect(origin: at(3, 15), size: CGSize(width: 6 * scale, height: 6 * scale)))
            // The curve from the side branch down to the main one.
            path.move(to: at(18, 9))
            path.curve(to: at(9, 18), controlPoint1: at(18, 14), controlPoint2: at(14, 18))
        }
        path.lineWidth = Metrics.iconStroke * scale
        path.lineCapStyle = .round
        color.setStroke()
        path.stroke()
    }
}

/// The shadows of the tokens on a rounded rectangle, as CSS `box-shadow` draws them.
@MainActor
enum Depth {
    /// The outer items, cast by the shape filled with `fill`. What sits on
    /// the shape covers that fill.
    static func outer(_ shadows: [Shadow], of rect: CGRect, radius: CGFloat, fill: NSColor) {
        for shadow in shadows where !shadow.inset {
            let shape = rect.insetBy(dx: -shadow.spread, dy: -shadow.spread)
            guard !shape.isEmpty else { continue }
            NSGraphicsContext.saveGraphicsState()
            let cast = NSShadow()
            cast.shadowColor = shadow.color.color(shadow.alpha)
            cast.shadowBlurRadius = shadow.blur
            // Shadow offsets ignore the flip of a view: a negative height goes down.
            cast.shadowOffset = NSSize(width: shadow.x, height: -shadow.y)
            cast.set()
            fill.setFill()
            NSBezierPath(roundedRect: shape, xRadius: max(0, radius + shadow.spread), yRadius: max(0, radius + shadow.spread)).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// The inset items with no blur (the tokens have no other): the band
    /// between the shape and itself moved and shrunk.
    static func inner(_ shadows: [Shadow], of rect: CGRect, radius: CGFloat) {
        for shadow in shadows where shadow.inset {
            band(of: rect, radius: radius, offset: CGSize(width: shadow.x, height: shadow.y), inset: shadow.spread, color: shadow.color.color(shadow.alpha))
        }
    }

    static func band(of rect: CGRect, radius: CGFloat, offset: CGSize = .zero, inset: CGFloat, color: NSColor) {
        let inner = rect.offsetBy(dx: offset.width, dy: offset.height).insetBy(dx: inset, dy: inset)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        path.append(NSBezierPath(roundedRect: inner, xRadius: max(0, radius - inset), yRadius: max(0, radius - inset)))
        path.windingRule = .evenOdd
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
        color.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

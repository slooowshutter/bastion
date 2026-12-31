import AppKit
import BastionKit

// The values of BastionKit's `Style/` as AppKit colors, fonts and shadows.
// Moved from the spike (apple/DockSpike/Sources/DockUI/Look.swift).

extension RGB {
    /// The color in sRGB, with this alpha.
    public func color(_ alpha: Double = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: alpha)
    }
}

extension Face {
    /// `system`, `rounded`, `newYork` and `jetbrains` have a face of the system. Every other face is the
    /// system font too, because the faces of the web are not bundled yet (docs/SWIFT-PORT.md section 5).
    public func font(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        func designed(_ design: NSFontDescriptor.SystemDesign) -> NSFont {
            base.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: size) } ?? base
        }
        switch self {
        case .rounded: return designed(.rounded)
        case .newYork: return designed(.serif)
        case .jetbrains: return .monospacedSystemFont(ofSize: size, weight: weight)
        default: return base
        }
    }
}

extension StyleTokens {
    /// The tokens of the theme `id`, with no change of the owner. An unknown id gives the first theme.
    public static func of(_ id: String) -> StyleTokens {
        StyleTokens(ThemeLook(Themes.named(id) ?? Themes.all[0]))
    }

    var isLight: Bool { AgentsMetrics.isLight(self) }
    var controlAppearance: NSAppearance? { NSAppearance(named: isLight ? .aqua : .darkAqua) }

    public var lineColor: NSColor { line.color(lineAlpha) }

    /// A pill (`.infinity`) is half the height.
    public func corner(_ radius: Double, height: CGFloat) -> CGFloat {
        radius.isInfinite ? height / 2 : radius
    }

    /// The face of the interface.
    public func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        body.font(size, weight)
    }

    /// The face of headlines.
    public func displayFont(_ size: CGFloat, _ weight: NSFont.Weight = .semibold) -> NSFont {
        display.font(size, weight)
    }

    public func monoFont(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .monospacedSystemFont(ofSize: size, weight: weight)
    }
}

/// The shadows of the tokens on a rounded rectangle, as CSS `box-shadow` draws them.
@MainActor
public enum Depth {
    /// The outer items, cast by the shape filled with `fill`. What sits on
    /// the shape covers that fill.
    public static func outer(_ shadows: [Shadow], of rect: CGRect, radius: CGFloat, fill: NSColor) {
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
    public static func inner(_ shadows: [Shadow], of rect: CGRect, radius: CGFloat) {
        for shadow in shadows where shadow.inset {
            band(of: rect, radius: radius, offset: CGSize(width: shadow.x, height: shadow.y), inset: shadow.spread, color: shadow.color.color(shadow.alpha))
        }
    }

    public static func band(of rect: CGRect, radius: CGFloat, offset: CGSize = .zero, inset: CGFloat, color: NSColor) {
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

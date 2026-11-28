import AppKit
import PitwallKit

// Part 22, card A2204 (CONTRACTS-22.md section 2.3). The look "Well"
// (testing-ui/app/variants/statusbar/v20-well.tsx): the bar is sunk into the
// window, with the gap and the corners of the panels above it, so it reads as
// one more panel, a shallow tray. In the flush themes (no gap, no corners) it
// becomes a flush bar on a line, as the panels do.

struct WellBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "well", name: "Well", note: "Sunk into the window, with the corners of the panels")

    /// The tray and the theme's gap under it.
    func height(_ context: StatusBarContext) -> CGFloat {
        Metrics.tray + CGFloat(context.tokens.gap)
    }

    /// The tray in the bar's bounds: the theme's gap at the sides, none above.
    static func tray(in bounds: CGRect, _ tokens: StyleTokens) -> CGRect {
        let gap = CGFloat(tokens.gap)
        return CGRect(x: bounds.minX + gap, y: bounds.minY, width: max(0, bounds.width - 2 * gap), height: Metrics.tray)
    }

    /// `px-1.5` inside the tray.
    func content(of bounds: CGRect, _ context: StatusBarContext) -> CGRect {
        Self.tray(in: bounds, context.tokens).insetBy(dx: Metrics.paddingX, dy: 0)
    }

    func gap(_ side: StatusBarItem.Side, between first: StatusBarItem?, and second: StatusBarItem?) -> CGFloat {
        first != nil && second != nil ? Metrics.between : 0
    }

    func drawBar(in bounds: CGRect, items: [StatusBarItem], _ context: StatusBarContext) {
        let tokens = context.tokens
        tokens.window.color().setFill()
        bounds.fill()
        let tray = Self.tray(in: bounds, tokens)
        let radius = CGFloat(tokens.panelRadius)
        let ground = RGB.mix(tokens.window, StatusBarLook.shade, Metrics.windowShare).color()
        // `0 1px 0 rgba(255,255,255,0.03)`: a faint light under its lower edge.
        Depth.outer(Metrics.light, of: tray, radius: radius, fill: ground)
        let shape = NSBezierPath(roundedRect: tray, xRadius: radius, yRadius: radius)
        ground.setFill()
        shape.fill()
        // `inset 0 0 0 1px var(--theme-line)`, under the shade, which CSS lists first.
        Depth.band(of: tray, radius: radius, inset: Metrics.ring, color: tokens.lineColor)
        // `inset 0 1px 2px rgba(0,0,0,0.45)`: the shade inside its upper edge, cast by the window round it.
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        let shade = NSShadow()
        shade.shadowColor = StatusBarLook.shade.color(Metrics.shadeAlpha)
        shade.shadowBlurRadius = Metrics.shadeBlur
        // Shadow offsets ignore the flip of a view: a negative height goes down.
        shade.shadowOffset = NSSize(width: 0, height: -Metrics.shadeY)
        shade.set()
        let around = NSBezierPath(rect: tray.insetBy(dx: -Metrics.around, dy: -Metrics.around))
        around.append(shape)
        around.windingRule = .evenOdd
        ground.setFill()
        around.fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        let plain = item.tone == .plain
        let icon = plain ? tokens.faint : StatusBarLook.tone(item.tone, tokens)
        let words = plain ? tokens.soft : tokens.text
        let radius = CGFloat(tokens.panelRadius) * Metrics.itemRadiusShare
        return StatusBarCell(
            parts: [
                .icon(item.id, box: Metrics.icon, stroke: Metrics.stroke, color: icon.color()),
                .value(item, font: StatusBarParts.font(tokens, Metrics.textSize), color: words.color(), quiet: false, tokens: tokens),
            ],
            gap: Metrics.gap, leading: Metrics.itemPaddingX, trailing: Metrics.itemPaddingX, height: Metrics.itemHeight,
            under: { bounds in StatusBarParts.wash(place, tokens, in: bounds, radius: radius) })
    }

    enum Metrics {
        /// The tray: `h-[30px] px-1.5`, its items `gap-0.5` apart, the corners of the panels.
        static let tray: CGFloat = 30
        static let paddingX: CGFloat = 6
        static let between: CGFloat = 2
        /// `color-mix(in srgb, var(--theme-window) 65%, black)`.
        static let windowShare = 0.65
        /// Its inner shade: black at 0.45, 1 down, a blur of 2; its ring 1 in the theme's line.
        static let shadeAlpha = 0.45
        static let shadeY: CGFloat = 1
        static let shadeBlur: CGFloat = 2
        static let ring: CGFloat = 1
        /// How far round the tray the shape that casts the inner shade reaches: past its blur.
        static let around: CGFloat = 8
        /// White at 0.03, 1 under its lower edge.
        static let light = [Shadow(inset: false, x: 0, y: 1, blur: 0, spread: 0, color: RGB(red: 0xff, green: 0xff, blue: 0xff), alpha: 0.03)]
        /// An item: `h-[22px] gap-1.5 px-2 text-[12px]`, its corners half the panels', its icon 13 with a line of 1.7.
        static let itemHeight: CGFloat = 22
        static let gap: CGFloat = 6
        static let itemRadiusShare: CGFloat = 0.5
        static let itemPaddingX: CGFloat = 8
        static let textSize: CGFloat = 12
        static let icon: CGFloat = 13
        static let stroke: CGFloat = 1.7
    }
}

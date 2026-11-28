import AppKit
import PitwallKit

// Part 22, card A2204 (CONTRACTS-22.md section 2.3). The look "Glass"
// (testing-ui/app/variants/statusbar/v12-glass.tsx): a sheet of frosted glass
// that floats a few points above the bottom edge, with the window's gap
// around it. Light catches its top edge; the items sit in it as in a toolbar
// of macOS. The sheet stays inside the bar: the panels above keep their
// clicks. What is under it is the window's one color, so its blur shows
// nothing more and is not drawn.

struct GlassBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "glass", name: "Glass", note: "A floating sheet of frosted glass")

    func height(_ context: StatusBarContext) -> CGFloat {
        Metrics.top + Metrics.sheet + Self.margin(context.tokens)
    }

    /// `max(var(--theme-gap), 6px)`: the room at the sides and under the sheet.
    static func margin(_ tokens: StyleTokens) -> CGFloat {
        max(CGFloat(tokens.gap), Metrics.minMargin)
    }

    /// The sheet in the bar's bounds.
    static func sheet(in bounds: CGRect, _ tokens: StyleTokens) -> CGRect {
        let margin = margin(tokens)
        return CGRect(x: bounds.minX + margin, y: bounds.minY + Metrics.top, width: max(0, bounds.width - 2 * margin), height: Metrics.sheet)
    }

    /// `px-1` inside the sheet.
    func content(of bounds: CGRect, _ context: StatusBarContext) -> CGRect {
        Self.sheet(in: bounds, context.tokens).insetBy(dx: Metrics.paddingX, dy: 0)
    }

    func gap(_ side: StatusBarItem.Side, between first: StatusBarItem?, and second: StatusBarItem?) -> CGFloat {
        first != nil && second != nil ? Metrics.between : 0
    }

    func drawBar(in bounds: CGRect, items: [StatusBarItem], _ context: StatusBarContext) {
        let tokens = context.tokens
        let window = tokens.window.color()
        window.setFill()
        bounds.fill()
        let sheet = Self.sheet(in: bounds, tokens)
        let radius = Metrics.radius
        // `0 10px 24px -12px rgba(0,0,0,0.75), 0 1px 3px rgba(0,0,0,0.35)`, cast on the window.
        Depth.outer(Metrics.shadow, of: sheet, radius: radius, fill: window)
        // The raised color at 72 percent at the top to 52 at the bottom, over the window.
        let shape = NSBezierPath(roundedRect: sheet, xRadius: radius, yRadius: radius)
        window.setFill()
        shape.fill()
        let raised = tokens.raised
        NSGradient(starting: raised.color(Metrics.topAlpha), ending: raised.color(Metrics.bottomAlpha))?.draw(in: shape, angle: 90)
        // `inset 0 1px 0 rgba(255,255,255,0.09)`, the lit top edge; `inset 0 0 0 1px rgba(255,255,255,0.05)`, a ring.
        Depth.band(of: sheet, radius: radius, offset: CGSize(width: 0, height: Metrics.ring), inset: 0, color: Metrics.white.color(Metrics.lightAlpha))
        Depth.band(of: sheet, radius: radius, inset: Metrics.ring, color: Metrics.white.color(Metrics.ringAlpha))
    }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        let lead: StatusBarPart =
            item.speaks
            ? .dot(Metrics.dot, StatusBarLook.tone(item.tone, tokens).color())
            : .icon(item.id, box: Metrics.icon, stroke: Metrics.stroke, color: tokens.text.color(Metrics.iconAlpha))
        return StatusBarCell(
            parts: [lead, .value(item, font: StatusBarParts.font(tokens, Metrics.textSize), color: tokens.text.color(), quiet: false, tokens: tokens)],
            gap: Metrics.gap, leading: Metrics.itemPaddingX, trailing: Metrics.itemPaddingX, height: Metrics.itemHeight,
            under: { bounds in
                // `hover:bg-white/[0.07] data-[active]:bg-white/[0.1]`.
                guard place.active || place.lit else { return }
                StatusBarParts.fill(bounds, radius: Metrics.itemRadius, Metrics.white.color(place.active ? Metrics.activeAlpha : Metrics.hoverAlpha))
            })
    }

    enum Metrics {
        /// `pt-1`, then the sheet `h-[32px] rounded-[12px] px-1`, its items `gap-0.5` apart; at least 6 round it.
        static let top: CGFloat = 4
        static let sheet: CGFloat = 32
        static let radius: CGFloat = 12
        static let paddingX: CGFloat = 4
        static let between: CGFloat = 2
        static let minMargin: CGFloat = 6
        /// `color-mix(in srgb, var(--theme-raised) 72%, transparent)` down to 52.
        static let topAlpha = 0.72
        static let bottomAlpha = 0.52
        /// White at 0.09 on its top edge, a ring of 1 at 0.05.
        static let white = RGB(red: 0xff, green: 0xff, blue: 0xff)
        static let ring: CGFloat = 1
        static let lightAlpha = 0.09
        static let ringAlpha = 0.05
        @MainActor static let shadow = [
            Shadow(inset: false, x: 0, y: 10, blur: 24, spread: -12, color: StatusBarLook.shade, alpha: 0.75),
            Shadow(inset: false, x: 0, y: 1, blur: 3, spread: 0, color: StatusBarLook.shade, alpha: 0.35),
        ]
        /// An item: `h-[24px] gap-1.5 rounded-[8px] px-2.5 text-[12px]`; a state's dot 6, else the icon 13 with a line
        /// of 1.7 at `opacity-60`; white at 0.07 under the pointer, 0.1 while pressed or open.
        static let itemHeight: CGFloat = 24
        static let gap: CGFloat = 6
        static let itemRadius: CGFloat = 8
        static let itemPaddingX: CGFloat = 10
        static let textSize: CGFloat = 12
        static let dot: CGFloat = 6
        static let icon: CGFloat = 13
        static let stroke: CGFloat = 1.7
        static let iconAlpha = 0.6
        static let hoverAlpha = 0.07
        static let activeAlpha = 0.1
    }
}

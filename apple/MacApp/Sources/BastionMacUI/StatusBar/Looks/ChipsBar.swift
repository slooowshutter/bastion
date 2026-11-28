import AppKit
import BastionKit

// Part 22, card A2203 (CONTRACTS-22.md section 2.3). The look "Chips"
// (testing-ui/app/variants/statusbar/v09-chips.tsx): each item a small chip
// tinted by its state. Plain information stays on the faintest tint; a state
// takes its own color, so what needs you is the only warm thing at the
// bottom of the window.

struct ChipsBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "chips", name: "Chips", note: "Each item a chip tinted by its state")

    func height(_ context: StatusBarContext) -> CGFloat { Metrics.height }

    func content(of bounds: CGRect, _ context: StatusBarContext) -> CGRect {
        bounds.insetBy(dx: Metrics.paddingX, dy: 0)
    }

    func gap(_ side: StatusBarItem.Side, between first: StatusBarItem?, and second: StatusBarItem?) -> CGFloat {
        first != nil && second != nil ? Metrics.between : 0
    }

    func drawBar(in bounds: CGRect, items: [StatusBarItem], _ context: StatusBarContext) {
        context.tokens.window.color().setFill()
        bounds.fill()
    }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        let tone = StatusBarLook.tone(item.tone, tokens)
        // `hover:brightness-125`, and while its menu is open: on the chip, its ring and its words.
        let bright: CGFloat = place.lit || place.active ? Metrics.brightness : 1
        func lit(_ color: NSColor) -> NSColor { StatusBarParts.bright(color, bright) }
        let plain = item.tone == .plain
        let fill = lit(plain ? StatusBarParts.tint(tokens) : tone.color(Metrics.fillAlpha))
        let ring = lit(plain ? tokens.lineColor : tone.color(Metrics.ringAlpha))
        let words = lit((plain ? tokens.text : RGB.mix(tone, tokens.text, Metrics.wordsShare)).color())
        let icon = lit((plain ? tokens.soft : tone).color())
        return StatusBarCell(
            parts: [
                .icon(item.id, box: Metrics.icon, stroke: Metrics.stroke, color: icon),
                .value(item, font: StatusBarParts.font(tokens, Metrics.textSize), color: words, quiet: false, tokens: tokens),
            ],
            gap: Metrics.gap, leading: Metrics.itemPaddingX, trailing: Metrics.itemPaddingX, height: Metrics.itemHeight,
            under: { bounds in
                StatusBarParts.fill(bounds, radius: Metrics.radius, fill)
                // `inset 0 0 0 1px`: a line just inside the chip.
                Depth.band(of: bounds, radius: Metrics.radius, inset: Metrics.ring, color: ring)
            })
    }

    enum Metrics {
        /// `h-[32px] px-2`, the chips `gap-1` apart.
        static let height: CGFloat = 32
        static let paddingX: CGFloat = 8
        static let between: CGFloat = 4
        /// A chip: `h-[22px] gap-1.5 rounded-[7px] px-2 text-[12px]`, its icon 12.5 with a line of 1.8, its ring 1.
        static let itemHeight: CGFloat = 22
        static let gap: CGFloat = 6
        static let radius: CGFloat = 7
        static let itemPaddingX: CGFloat = 8
        static let textSize: CGFloat = 12
        static let icon: CGFloat = 12.5
        static let stroke: CGFloat = 1.8
        static let ring: CGFloat = 1
        /// A state's chip: its color at 15 percent, a ring at 22, the words at 80 over the text.
        static let fillAlpha = 0.15
        static let ringAlpha = 0.22
        static let wordsShare = 0.8
        static let brightness: CGFloat = 1.25
    }
}

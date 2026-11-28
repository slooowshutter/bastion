import AppKit
import BastionKit

// Part 22, card A2204 (CONTRACTS-22.md section 2.3). The look "Pulse"
// (testing-ui/app/variants/statusbar/v13-pulse.tsx): a calm bar with one live
// thing, a line along its top that runs in the accent color while any agent
// works, and rests as a hairline when all are quiet. With less motion the
// line stays lit across the whole bar, still, at half strength.

struct PulseBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "pulse", name: "Pulse", note: "A line on top that runs while agents work")

    func height(_ context: StatusBarContext) -> CGFloat { Metrics.height }

    /// `px-2`; the items stand in the middle of the bar, below the line, so
    /// the line runs over nothing but the bar.
    func content(of bounds: CGRect, _ context: StatusBarContext) -> CGRect {
        bounds.insetBy(dx: Metrics.paddingX, dy: Metrics.run)
    }

    func gap(_ side: StatusBarItem.Side, between first: StatusBarItem?, and second: StatusBarItem?) -> CGFloat {
        first != nil && second != nil ? Metrics.between : 0
    }

    func drawBar(in bounds: CGRect, items: [StatusBarItem], _ context: StatusBarContext) {
        let tokens = context.tokens
        tokens.window.color().setFill()
        bounds.fill()
        StatusBarParts.topLine(bounds, tokens)
        guard context.busy else { return }
        let (frame, alpha) = Self.run(in: bounds, at: CACurrentMediaTime(), still: context.still)
        // `linear-gradient(to right, transparent, accent 45%, accent 60% over white 55%, transparent)`.
        let light = RGB.mix(tokens.accent, Metrics.white, Metrics.lightShare)
        let gradient = NSGradient(
            colors: [tokens.accent.color(0), tokens.accent.color(alpha), light.color(alpha), light.color(0)],
            atLocations: [0, Metrics.accentStop, Metrics.lightStop, 1], colorSpace: .sRGB)
        gradient?.draw(in: frame, angle: 0)
    }

    /// The line runs while an agent works, unless the Motion setting stills it.
    func moves(_ context: StatusBarContext) -> Bool { context.busy && !context.still }

    /// Where the line is at `time`, and how strong: 40 percent of the bar
    /// wide, from wholly left of it to 2.5 of its widths right of its start
    /// over 2.4 s (`cubic-bezier(0.45, 0, 0.25, 1)`, again and again). Still,
    /// the whole bar at half strength.
    static func run(in bounds: CGRect, at time: TimeInterval, still: Bool) -> (frame: CGRect, alpha: CGFloat) {
        if still { return (CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: Metrics.run), Metrics.stillAlpha) }
        let width = bounds.width * Metrics.share
        let share = time.truncatingRemainder(dividingBy: Metrics.period) / Metrics.period
        let travel = CGFloat(Metrics.ease.ease(share)) * (Metrics.end + 1) - 1
        return (CGRect(x: bounds.minX + width * travel, y: bounds.minY, width: width, height: Metrics.run), 1)
    }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        let plain = item.tone == .plain
        let icon = plain ? tokens.faint : StatusBarLook.tone(item.tone, tokens)
        let words = plain ? tokens.soft : tokens.text
        return StatusBarCell(
            parts: [
                .icon(item.id, box: Metrics.icon, stroke: Metrics.stroke, color: icon.color()),
                .value(item, font: StatusBarParts.font(tokens, Metrics.textSize), color: words.color(), quiet: false, tokens: tokens),
            ],
            gap: Metrics.gap, leading: Metrics.itemPaddingX, trailing: Metrics.itemPaddingX, height: Metrics.itemHeight,
            under: { bounds in StatusBarParts.wash(place, tokens, in: bounds, radius: Metrics.radius) })
    }

    enum Metrics {
        /// `h-[28px] px-2`, the items `gap-0.5` apart, the line of the theme along the top.
        static let height: CGFloat = 28
        static let paddingX: CGFloat = 8
        static let between: CGFloat = 2
        /// The line that runs: `h-[2px] w-[40%]`, from `translateX(-100%)` to `translateX(250%)` in 2.4 s.
        static let run: CGFloat = 2
        static let share: CGFloat = 0.4
        static let end: CGFloat = 2.5
        static let period: TimeInterval = 2.4
        static let ease = StatusBarMotion(duration: period, x1: 0.45, y1: 0, x2: 0.25, y2: 1)
        /// Its colors: the accent at 45 percent of its length, the accent at 60 percent over white at 55.
        static let white = RGB(red: 0xff, green: 0xff, blue: 0xff)
        static let lightShare = 0.6
        static let accentStop: CGFloat = 0.45
        static let lightStop: CGFloat = 0.55
        /// Less motion: `width: 100%; opacity: 0.5`.
        static let stillAlpha: CGFloat = 0.5
        /// An item: `h-[22px] gap-1.5 rounded-[6px] px-2 text-[12px]`, its icon 13 with a line of 1.7.
        static let itemHeight: CGFloat = 22
        static let gap: CGFloat = 6
        static let radius: CGFloat = 6
        static let itemPaddingX: CGFloat = 8
        static let textSize: CGFloat = 12
        static let icon: CGFloat = 13
        static let stroke: CGFloat = 1.7
    }
}

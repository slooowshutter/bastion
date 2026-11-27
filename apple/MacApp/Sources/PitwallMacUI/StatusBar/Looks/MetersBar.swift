import AppKit
import PitwallKit

// Part 22, card A2203 (CONTRACTS-22.md section 2.3). The look "Meters"
// (testing-ui/app/variants/statusbar/v06-meters.tsx): every share is a bar
// read from across the room (the checks that passed, the context, the 5-hour
// window, Fable), named by its one word; the rest stays words. A line above
// the bar, the window's color under it.

struct MetersBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "meters", name: "Meters", note: "Every share drawn as a bar")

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
        StatusBarParts.topLine(bounds, context.tokens)
    }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        let font = StatusBarParts.font(tokens, Metrics.textSize)
        let tone = StatusBarLook.tone(item.tone, tokens)
        let parts: [StatusBarPart]
        if let meter = item.meter {
            // The share's number in a box of its own, so the bar stays put as the number changes.
            let words = item.id == .checks ? item.text : "\(meter)%"
            var number = StatusBarPart.text(words, font: font, color: tokens.text.color(), width: Metrics.number)
            number.isValue = true
            parts = [
                .text(item.short, font: font, color: tokens.soft.color()),
                .meter(
                    meter, width: Metrics.meterWidth, height: Metrics.meterHeight, color: (item.tone == .plain ? tokens.text : tone).color(),
                    track: tokens.text.color(Metrics.trackAlpha)),
                number,
            ]
        } else {
            parts = [
                .icon(item.id, box: Metrics.icon, stroke: Metrics.stroke, color: tone.color()),
                .value(item, font: font, color: tokens.text.color(), quiet: false, tokens: tokens),
            ]
        }
        return StatusBarCell(
            parts: parts, gap: Metrics.gap, leading: Metrics.itemPaddingX, trailing: Metrics.itemPaddingX, height: Metrics.itemHeight,
            under: { bounds in StatusBarParts.wash(place, tokens, in: bounds, radius: Metrics.radius) })
    }

    enum Metrics {
        /// `h-[30px] px-2`, the items `gap-1` apart.
        static let height: CGFloat = 30
        static let paddingX: CGFloat = 8
        static let between: CGFloat = 4
        /// An item: `h-[22px] gap-2 rounded-[6px] px-2 text-[12px]`, its icon 13 with a line of 1.7.
        static let itemHeight: CGFloat = 22
        static let gap: CGFloat = 8
        static let radius: CGFloat = 6
        static let itemPaddingX: CGFloat = 8
        static let textSize: CGFloat = 12
        static let icon: CGFloat = 13
        static let stroke: CGFloat = 1.7
        /// A share: `MeterBar` 44 by 5 on the text at 12 percent, then its number in `w-[30px]`.
        static let meterWidth: CGFloat = 44
        static let meterHeight: CGFloat = 5
        static let trackAlpha = 0.12
        static let number: CGFloat = 30
    }
}

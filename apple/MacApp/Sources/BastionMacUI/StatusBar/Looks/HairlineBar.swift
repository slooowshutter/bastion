import AppKit
import BastionKit

// Part 22, card A2203 (CONTRACTS-22.md section 2.3). The look "Hairline"
// (testing-ui/app/variants/statusbar/v03-hairline.tsx), as in Zed: the color
// of the window, one line above, a thin line between two items. Icons in the
// quiet color, values in the text color, and on the left side the detail
// after them in the faint one.

struct HairlineBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "hairline", name: "Hairline", note: "One line above, thin lines between items, as in Zed")

    func height(_ context: StatusBarContext) -> CGFloat { Metrics.height }

    /// The line between two items takes its own point.
    func gap(_ side: StatusBarItem.Side, between first: StatusBarItem?, and second: StatusBarItem?) -> CGFloat {
        first != nil && second != nil ? Metrics.line : 0
    }

    func drawBar(in bounds: CGRect, items: [StatusBarItem], _ context: StatusBarContext) {
        context.tokens.window.color().setFill()
        bounds.fill()
        StatusBarParts.topLine(bounds, context.tokens)
    }

    func drawSide(_ side: StatusBarItem.Side, _ placed: [(item: StatusBarItem, frame: CGRect)], in bounds: CGRect, _ context: StatusBarContext) {
        context.tokens.lineColor.setFill()
        for (before, after) in zip(placed, placed.dropFirst()) {
            // `my-[7px] w-px`, in the room between the two.
            let x = before.frame.maxX + (after.frame.minX - before.frame.maxX - Metrics.line) / 2
            CGRect(x: x, y: bounds.minY + Metrics.lineInset, width: Metrics.line, height: bounds.height - 2 * Metrics.lineInset).fill(using: .sourceOver)
        }
    }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        let font = StatusBarParts.font(tokens, Metrics.textSize)
        let icon = item.tone == .plain ? tokens.soft : StatusBarLook.tone(item.tone, tokens)
        var parts: [StatusBarPart] = [
            .icon(item.id, box: Metrics.icon, stroke: Metrics.stroke, color: icon.color()),
            .value(item, font: font, color: tokens.text.color(), quiet: false, tokens: tokens),
        ]
        if place.side == .left, let detail = item.detail { parts.append(.text(detail, font: font, color: tokens.faint.color())) }
        return StatusBarCell(
            parts: parts, gap: Metrics.gap, leading: Metrics.paddingX, trailing: Metrics.paddingX,
            under: { bounds in StatusBarParts.wash(place, tokens, in: bounds, radius: 0) })
    }

    enum Metrics {
        /// `h-[28px]`, its items the whole height.
        static let height: CGFloat = 28
        /// An item: `gap-2 px-3 text-[12px]`, its icon 13 with a line of 1.7.
        static let gap: CGFloat = 8
        static let paddingX: CGFloat = 12
        static let textSize: CGFloat = 12
        static let icon: CGFloat = 13
        static let stroke: CGFloat = 1.7
        /// The line between two items: `w-px my-[7px]`.
        static let line: CGFloat = 1
        static let lineInset: CGFloat = 7
    }
}

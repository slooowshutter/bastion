import AppKit
import PitwallKit

// Part 22, card A2203 (CONTRACTS-22.md section 2.3). The look "Rings"
// (testing-ui/app/variants/statusbar/v07-rings.tsx): shares as small rings,
// as on a watch face, with what they are about after them; everything else
// keeps a quiet icon, and only states take color. The bar sits on the frame
// tone of the theme, a step back from the panels.

struct RingsBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "rings", name: "Rings", note: "Every share drawn as a small ring")

    func height(_ context: StatusBarContext) -> CGFloat { Metrics.height }

    func content(of bounds: CGRect, _ context: StatusBarContext) -> CGRect {
        bounds.insetBy(dx: Metrics.paddingX, dy: 0)
    }

    func gap(_ side: StatusBarItem.Side, between first: StatusBarItem?, and second: StatusBarItem?) -> CGFloat {
        first != nil && second != nil ? Metrics.between : 0
    }

    func drawBar(in bounds: CGRect, items: [StatusBarItem], _ context: StatusBarContext) {
        context.tokens.frame.color().setFill()
        bounds.fill()
        StatusBarParts.topLine(bounds, context.tokens)
    }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        let font = StatusBarParts.font(tokens, Metrics.textSize)
        var parts: [StatusBarPart] = []
        if let meter = item.meter {
            let color = item.tone == .plain ? tokens.text : StatusBarLook.tone(item.tone, tokens)
            parts.append(.ring(meter, size: Metrics.ring, line: Metrics.ringLine, color: color.color(), track: tokens.text.color(Metrics.trackAlpha)))
        } else {
            parts.append(.icon(item.id, box: Metrics.icon, stroke: Metrics.stroke, color: StatusBarLook.tone(item.tone, tokens).color()))
        }
        parts.append(.value(item, font: font, color: tokens.text.color(), quiet: false, tokens: tokens))
        if item.meter != nil, let detail = item.detail { parts.append(.text(detail, font: font, color: tokens.faint.color())) }
        return StatusBarCell(
            parts: parts, gap: Metrics.gap, leading: Metrics.itemPaddingX, trailing: Metrics.itemPaddingX, height: Metrics.itemHeight,
            under: { bounds in StatusBarParts.wash(place, tokens, in: bounds, radius: bounds.height / 2) })
    }

    enum Metrics {
        /// `h-[30px] px-2`, the items `gap-0.5` apart.
        static let height: CGFloat = 30
        static let paddingX: CGFloat = 8
        static let between: CGFloat = 2
        /// An item: `h-[22px] gap-[7px] rounded-full px-2.5 text-[12px]`, its icon 13.5 with a line of 1.6.
        static let itemHeight: CGFloat = 22
        static let gap: CGFloat = 7
        static let itemPaddingX: CGFloat = 10
        static let textSize: CGFloat = 12
        static let icon: CGFloat = 13.5
        static let stroke: CGFloat = 1.6
        /// A share: `Ring` 14 wide with a line of 2.2, on the text at 14 percent.
        static let ring: CGFloat = 14
        static let ringLine: CGFloat = 2.2
        static let trackAlpha = 0.14
    }
}

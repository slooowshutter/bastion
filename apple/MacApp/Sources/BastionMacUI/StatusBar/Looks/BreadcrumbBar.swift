import AppKit
import BastionKit

// Part 22, card A2204 (CONTRACTS-22.md section 2.3). The look "Breadcrumb"
// (testing-ui/app/variants/statusbar/v14-breadcrumb.tsx): the left side reads
// as one path, from the Mac down to what runs in the workspace (Home Mac ›
// branch › checks › servers), each step with what it is about after it. The
// right side is a quiet row of facts. Each step of the path is its own click.

struct BreadcrumbBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "breadcrumb", name: "Breadcrumb", note: "The left side reads as one path")

    func height(_ context: StatusBarContext) -> CGFloat { Metrics.height }

    func content(of bounds: CGRect, _ context: StatusBarContext) -> CGRect {
        bounds.insetBy(dx: Metrics.paddingX, dy: 0)
    }

    /// Between two steps of the path, the room of a chevron (`mx-px`).
    func gap(_ side: StatusBarItem.Side, between first: StatusBarItem?, and second: StatusBarItem?) -> CGFloat {
        side == .left && first != nil && second != nil ? Metrics.chevron + 2 * Metrics.chevronMargin : 0
    }

    func drawBar(in bounds: CGRect, items: [StatusBarItem], _ context: StatusBarContext) {
        context.tokens.window.color().setFill()
        bounds.fill()
        StatusBarParts.topLine(bounds, context.tokens)
    }

    /// A chevron in the quiet color between two steps of the path.
    func drawSide(_ side: StatusBarItem.Side, _ placed: [(item: StatusBarItem, frame: CGRect)], in bounds: CGRect, _ context: StatusBarContext) {
        guard side == .left,
            let image = StatusBarParts.symbol(
                Metrics.chevronSymbol, size: Metrics.chevron * StatusBarLook.symbolSize / StatusBarLook.icon, weight: StatusBarParts.weight(stroke: Metrics.chevronStroke))
        else { return }
        for (before, after) in zip(placed, placed.dropFirst()) {
            let box = CGRect(x: (before.frame.maxX + after.frame.minX - Metrics.chevron) / 2, y: bounds.midY - Metrics.chevron / 2, width: Metrics.chevron, height: Metrics.chevron)
            StatusBarParts.tint(image, centredIn: box, color: context.tokens.faint.color())
        }
    }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        let font = StatusBarParts.font(tokens, Metrics.textSize)
        let under: @MainActor (CGRect) -> Void = { bounds in StatusBarParts.wash(place, tokens, in: bounds, radius: Metrics.radius) }
        guard place.side == .left else {
            // A fact: its icon quiet unless it tells a state, its value in the soft color.
            let icon = item.tone == .plain ? tokens.faint : StatusBarLook.tone(item.tone, tokens)
            return StatusBarCell(
                parts: [
                    .icon(item.id, box: Metrics.factIcon, stroke: Metrics.stroke, color: icon.color()),
                    .value(item, font: font, color: tokens.soft.color(), quiet: false, tokens: tokens),
                ],
                gap: Metrics.gap, leading: Metrics.factPaddingX, trailing: Metrics.factPaddingX, height: Metrics.itemHeight, under: under)
        }
        // A step: the first in the text color at weight 500 after its icon; the others soft, in the text color
        // under the pointer, a state's dot before them and what they are about after them.
        let first = place.index == 0
        var parts: [StatusBarPart] = []
        let words: RGB
        if first {
            parts.append(.icon(item.id, box: Metrics.icon, stroke: Metrics.stroke, color: StatusBarLook.tone(item.tone, tokens).color()))
            words = tokens.text
        } else {
            if item.speaks { parts.append(.dot(Metrics.dot, StatusBarLook.tone(item.tone, tokens).color())) }
            words = place.lit || place.active ? tokens.text : tokens.soft
        }
        let valueFont = first ? StatusBarParts.font(tokens, Metrics.textSize, .medium) : font
        parts.append(.value(item, font: valueFont, color: words.color(), quiet: false, tokens: tokens))
        if !first, let detail = item.detail { parts.append(.text(detail, font: font, color: tokens.faint.color())) }
        return StatusBarCell(
            parts: parts, gap: Metrics.gap, leading: Metrics.stepPaddingX, trailing: Metrics.stepPaddingX, height: Metrics.itemHeight, under: under)
    }

    enum Metrics {
        /// `h-[28px] px-2`, the line of the theme along the top.
        static let height: CGFloat = 28
        static let paddingX: CGFloat = 8
        /// `ChevronRight size={12} strokeWidth={1.8}`, `mx-px`.
        static let chevronSymbol = "chevron.right"
        static let chevron: CGFloat = 12
        static let chevronStroke: CGFloat = 1.8
        static let chevronMargin: CGFloat = 1
        /// A step: `h-[22px] gap-1.5 rounded-[6px] px-1.5 text-[12px]`, the first's icon 13 with a line of 1.7, a state's dot 5.
        static let itemHeight: CGFloat = 22
        static let gap: CGFloat = 6
        static let radius: CGFloat = 6
        static let stepPaddingX: CGFloat = 6
        static let textSize: CGFloat = 12
        static let icon: CGFloat = 13
        static let stroke: CGFloat = 1.7
        static let dot: CGFloat = 5
        /// A fact: `px-2`, its icon 12.5.
        static let factPaddingX: CGFloat = 8
        static let factIcon: CGFloat = 12.5
    }
}

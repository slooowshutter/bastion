import AppKit
import BastionKit

// Part 22, card A2204 (CONTRACTS-22.md section 2.3). The look "Icons"
// (testing-ui/app/variants/statusbar/v16-icons.tsx): a row of icons and
// numbers, no words. A state is a dot on the corner of its icon; a share or a
// count is a small number. The words come with the pointer, in the tooltip.
// The calmest bar that still says everything.

struct IconsBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "icons", name: "Icons", note: "Only icons and numbers, words on hover")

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

    /// The number of `item`, or none: the update shows its icon alone.
    static func number(_ item: StatusBarItem) -> String? {
        item.id == .update ? nil : item.figure
    }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        // `hover:text-[var(--theme-text)]`: the icon and the number together.
        let color = (place.lit || place.active ? tokens.text : tokens.soft).color()
        let icon = StatusBarPart.icon(item.id, box: Metrics.icon, stroke: Metrics.stroke, color: color)
        var parts: [StatusBarPart] = [icon]
        if item.speaks {
            // A state: its dot on the icon's top right corner, `-right-[2px] -top-[2px]`, ringed in the window's color.
            let dot = StatusBarLook.tone(item.tone, tokens).color()
            let window = tokens.window.color()
            parts[0] = .drawn(icon.size) { rect in
                icon.draw(in: rect)
                let spot = CGRect(x: rect.maxX - Metrics.dot + Metrics.dotOut, y: rect.minY - Metrics.dotOut, width: Metrics.dot, height: Metrics.dot)
                window.setFill()
                NSBezierPath(ovalIn: spot.insetBy(dx: -Metrics.dotRing, dy: -Metrics.dotRing)).fill()
                dot.setFill()
                NSBezierPath(ovalIn: spot).fill()
            }
        }
        if let number = Self.number(item) {
            var words = StatusBarPart.text(number, font: StatusBarParts.font(tokens, Metrics.textSize, .medium), color: color)
            words.isValue = true
            parts.append(words)
        }
        return StatusBarCell(
            parts: parts, gap: Metrics.gap, leading: Metrics.itemPaddingX, trailing: Metrics.itemPaddingX, height: Metrics.itemHeight,
            minWidth: Metrics.minWidth,
            under: { bounds in StatusBarParts.wash(place, tokens, in: bounds, radius: Metrics.radius) })
    }

    enum Metrics {
        /// `h-[30px] px-2`, the line of the theme along the top, the items `gap-0.5` apart.
        static let height: CGFloat = 30
        static let paddingX: CGFloat = 8
        static let between: CGFloat = 2
        /// An item: `h-[24px] min-w-[28px] gap-1.5 rounded-[7px] px-1.5 text-[11.5px]`, the number at weight 500.
        static let itemHeight: CGFloat = 24
        static let minWidth: CGFloat = 28
        static let gap: CGFloat = 6
        static let radius: CGFloat = 7
        static let itemPaddingX: CGFloat = 6
        static let textSize: CGFloat = 11.5
        /// The icon 15 with a line of 1.6; a state's dot 6, 2 past its corner, in a ring of 1.5.
        static let icon: CGFloat = 15
        static let stroke: CGFloat = 1.6
        static let dot: CGFloat = 6
        static let dotOut: CGFloat = 2
        static let dotRing: CGFloat = 1.5
    }
}

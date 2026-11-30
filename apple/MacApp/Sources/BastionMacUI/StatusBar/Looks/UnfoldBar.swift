import AppKit
import BastionKit

// Part 22, card A2204 (CONTRACTS-22.md section 2.3). The look "Unfold"
// (testing-ui/app/variants/statusbar/v19-unfold.tsx): a ribbon 8 points high,
// with a short line for each item in the color of its state. It takes almost
// nothing from the window. The pointer opens it into a full bar, and the
// panels above make room; it folds back when the pointer leaves, unless one of
// its menus is open. With less motion it opens and folds at once.

struct UnfoldBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "unfold", name: "Unfold", note: "Thin until the pointer comes, then it opens")

    /// From the ribbon to the whole row as the bar's focus comes.
    func height(_ context: StatusBarContext) -> CGFloat {
        Metrics.folded + (Metrics.row - Metrics.folded) * context.focus
    }

    /// The row is always as high as when open, its bottom on the bar's: the
    /// bar shows its lower part while it opens (the web's `translateY`).
    func content(of bounds: CGRect, _ context: StatusBarContext) -> CGRect {
        CGRect(x: bounds.minX + Metrics.paddingX, y: bounds.maxY - Metrics.row, width: max(0, bounds.width - 2 * Metrics.paddingX), height: Metrics.row)
    }

    func gap(_ side: StatusBarItem.Side, between first: StatusBarItem?, and second: StatusBarItem?) -> CGFloat {
        first != nil && second != nil ? Metrics.between : 0
    }

    func drawBar(in bounds: CGRect, items: [StatusBarItem], _ context: StatusBarContext) {
        context.tokens.window.color().setFill()
        bounds.fill()
    }

    /// `height 180ms cubic-bezier(0.2, 0, 0, 1)`.
    var focusMotion: StatusBarMotion { Metrics.open }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        let open = context.focus
        let tone = StatusBarLook.tone(item.tone, tokens)
        let plain = item.tone == .plain
        // The words come as the bar opens, and the item's line goes.
        var icon = StatusBarPart.icon(item.id, box: Metrics.icon, stroke: Metrics.stroke, color: (plain ? tokens.soft : tone).color())
        icon.alpha = open
        var value = StatusBarPart.value(item, font: StatusBarParts.font(tokens, Metrics.textSize), color: tokens.text.color(), quiet: false, tokens: tokens)
        value.alpha = open
        let mark = (plain ? tokens.faint : tone).color(Double(1 - open))
        return StatusBarCell(
            parts: [icon, value], gap: Metrics.gap, leading: Metrics.itemPaddingX, trailing: Metrics.itemPaddingX, height: Metrics.itemHeight,
            under: { bounds in StatusBarParts.wash(place, tokens, in: bounds, radius: Metrics.radius) },
            over: { bounds in
                // `absolute inset-x-2 bottom-[2px] h-[2px] rounded-full`.
                guard open < 1 else { return }
                let line = CGRect(
                    x: bounds.minX + Metrics.markInset, y: bounds.maxY - Metrics.markBottom - Metrics.mark, width: max(0, bounds.width - 2 * Metrics.markInset),
                    height: Metrics.mark)
                StatusBarParts.fill(line, radius: Metrics.mark / 2, mark)
            })
    }

    enum Metrics {
        /// The ribbon `height: 8px`; open, the row `h-[30px] px-2` with its items `gap-0.5` apart.
        static let folded: CGFloat = 8
        static let row: CGFloat = 30
        static let paddingX: CGFloat = 8
        static let between: CGFloat = 2
        static let open = StatusBarMotion(duration: 0.18, x1: 0.2, y1: 0, x2: 0, y2: 1)
        /// An item: `h-[24px] gap-1.5 rounded-[6px] px-2 text-[12px]`, its icon 13 with a line of 1.7.
        static let itemHeight: CGFloat = 24
        static let gap: CGFloat = 6
        static let radius: CGFloat = 6
        static let itemPaddingX: CGFloat = 8
        static let textSize: CGFloat = 12
        static let icon: CGFloat = 13
        static let stroke: CGFloat = 1.7
        /// Its line: 2 high, 8 in from each side, 2 above its bottom.
        static let mark: CGFloat = 2
        static let markInset: CGFloat = 8
        static let markBottom: CGFloat = 2
    }
}

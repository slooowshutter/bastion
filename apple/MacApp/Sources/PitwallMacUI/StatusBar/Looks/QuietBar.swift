import AppKit
import PitwallKit

// Part 22, card A2203 (CONTRACTS-22.md section 2.3). The look "Quiet"
// (testing-ui/app/variants/statusbar/v02-quiet.tsx): the bar is the window
// itself, with no line and no fill. Faint words come up under the pointer;
// a state that matters keeps a small dot in its color; each detail opens
// after its value under the pointer or while its menu is open.

struct QuietBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "quiet", name: "Quiet", note: "The color of the window, details on hover")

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

    /// The words come up and the detail opens over 200 ms, ease-out.
    var focusMotion: StatusBarMotion { Metrics.open }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        let focus = place.focus
        let font = StatusBarParts.font(tokens, Metrics.textSize)
        // From the quiet color to the text color as the pointer comes.
        let color = RGB.mix(tokens.text, tokens.soft, Double(focus)).color()
        var parts: [StatusBarPart] = []
        if item.speaks { parts.append(.dot(Metrics.dot, StatusBarLook.tone(item.tone, tokens).color())) }
        parts.append(.value(item, font: font, color: color, quiet: true, tokens: tokens))
        if let detail = item.detail {
            // The web's `max-w-0` to `max-w-[180px]` and `opacity-0` to 1: as much of it shows as the width lets through.
            var words = StatusBarPart.text(detail, font: font, color: tokens.faint.color())
            words.shown = min(words.size.width, Metrics.detailMax) * focus
            words.alpha = focus
            parts.append(words)
        }
        return StatusBarCell(
            parts: parts, gap: Metrics.gap, leading: Metrics.itemPaddingX, trailing: Metrics.itemPaddingX, height: Metrics.itemHeight,
            under: { bounds in
                // `hover:bg-[var(--theme-tint)]` and `data-[active]:`, faded in with the words.
                guard place.active || place.lit else { return }
                StatusBarParts.fill(bounds, radius: Metrics.radius, StatusBarParts.tint(tokens, focus))
            })
    }

    enum Metrics {
        /// `h-[28px] px-2.5`, the items `gap-0.5` apart.
        static let height: CGFloat = 28
        static let paddingX: CGFloat = 10
        static let between: CGFloat = 2
        /// An item: `h-[22px] gap-1.5 rounded-[6px] px-2 text-[12px]`, its dot 5.
        static let itemHeight: CGFloat = 22
        static let gap: CGFloat = 6
        static let radius: CGFloat = 6
        static let itemPaddingX: CGFloat = 8
        static let textSize: CGFloat = 12
        static let dot: CGFloat = 5
        /// The detail: `max-w-[180px]`, `transition-[max-width,opacity] duration-200 ease-out`.
        static let detailMax: CGFloat = 180
        static let open = StatusBarMotion(duration: 0.2, x1: 0, y1: 0, x2: 0.58, y2: 1)
    }
}

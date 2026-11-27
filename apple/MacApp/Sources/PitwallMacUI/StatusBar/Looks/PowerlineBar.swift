import AppKit
import PitwallKit

// Part 22, card A2203 (CONTRACTS-22.md section 2.3). The look "Powerline"
// (testing-ui/app/variants/statusbar/v05-powerline.tsx): the bar of a
// terminal prompt, colored segments that point into each other. The first
// item of each side in the accent, then darker steps toward the middle; the
// right side mirrors the left back to the accent at the right edge.

struct PowerlineBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "powerline", name: "Powerline", note: "Colored segments that point into each other")

    func height(_ context: StatusBarContext) -> CGFloat { Metrics.height }

    /// Each segment slides under the point of the one before it, leaving a
    /// sliver of the window between the two.
    func gap(_ side: StatusBarItem.Side, between first: StatusBarItem?, and second: StatusBarItem?) -> CGFloat {
        first != nil && second != nil ? Metrics.overlap : 0
    }

    func drawBar(in bounds: CGRect, items: [StatusBarItem], _ context: StatusBarContext) {
        context.tokens.window.color().setFill()
        bounds.fill()
    }

    /// The steps from the edge toward the middle: the accent, the accent in
    /// the raised tone, the raised tone, then half way to the window.
    static func fill(_ index: Int, _ tokens: StyleTokens) -> RGB {
        switch index {
        case 0: tokens.accent
        case 1: RGB.mix(tokens.accent, tokens.raised, Metrics.accentShare)
        case 2: tokens.raised
        default: RGB.mix(tokens.raised, tokens.window, Metrics.raisedShare)
        }
    }

    /// The segment's shape: its point toward the middle of the bar, and a
    /// notch for the point before it unless it is the first.
    static func outline(_ rect: CGRect, side: StatusBarItem.Side, first: Bool) -> NSBezierPath {
        let tip = Metrics.tip
        let path = NSBezierPath()
        let (top, middle, bottom) = (rect.minY, rect.midY, rect.maxY)
        if side == .left {
            path.move(to: CGPoint(x: rect.minX, y: top))
            path.line(to: CGPoint(x: rect.maxX - tip, y: top))
            path.line(to: CGPoint(x: rect.maxX, y: middle))
            path.line(to: CGPoint(x: rect.maxX - tip, y: bottom))
            path.line(to: CGPoint(x: rect.minX, y: bottom))
            if !first { path.line(to: CGPoint(x: rect.minX + tip, y: middle)) }
        } else {
            path.move(to: CGPoint(x: rect.minX + tip, y: top))
            path.line(to: CGPoint(x: rect.maxX, y: top))
            if !first { path.line(to: CGPoint(x: rect.maxX - tip, y: middle)) }
            path.line(to: CGPoint(x: rect.maxX, y: bottom))
            path.line(to: CGPoint(x: rect.minX + tip, y: bottom))
            path.line(to: CGPoint(x: rect.minX, y: middle))
        }
        path.close()
        return path
    }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        let first = place.index == 0
        // `hover:brightness-125`, and while its menu is open.
        let bright: CGFloat = place.lit || place.active ? Metrics.brightness : 1
        let ink = StatusBarParts.bright((first ? tokens.window : tokens.text).color(), bright)
        let icon = first ? ink : StatusBarParts.bright(StatusBarLook.tone(item.tone, tokens).color(), bright)
        let font = StatusBarParts.font(tokens, Metrics.textSize, first ? .semibold : .regular)
        let fill = StatusBarParts.bright(Self.fill(place.index, tokens).color(), bright)
        let (leading, trailing) =
            place.side == .left
            ? (first ? Metrics.outer : Metrics.notched, Metrics.pointed) : (Metrics.pointed, first ? Metrics.outer : Metrics.notched)
        let side = place.side
        return StatusBarCell(
            parts: [.icon(item.id, box: Metrics.icon, stroke: Metrics.stroke, color: icon), .value(item, font: font, color: ink, quiet: first, tokens: tokens)],
            gap: Metrics.gap, leading: leading, trailing: trailing,
            outline: { bounds in Self.outline(bounds, side: side, first: first) },
            under: { bounds in
                fill.setFill()
                Self.outline(bounds, side: side, first: first).fill()
            })
    }

    enum Metrics {
        /// The bar and its segments: 24 high, the point 9 long.
        static let height: CGFloat = 24
        static let tip: CGFloat = 9
        /// `-tip + 2`: two points of the window show between two segments.
        static let overlap: CGFloat = -7
        /// `color-mix(… accent 28%, raised)` and `color-mix(… raised 55%, window)`.
        static let accentShare = 0.28
        static let raisedShare = 0.55
        /// A segment: `gap-1.5 text-[12px]`, the first at weight 600; the
        /// icon 13 with a line of 1.8. Its room: `pl-3`/`pr-3` at the edge
        /// of the bar, `pr-5`/`pl-5` before its point, `pl-[18px]`/`pr-[18px]`
        /// after a notch.
        static let gap: CGFloat = 6
        static let textSize: CGFloat = 12
        static let icon: CGFloat = 13
        static let stroke: CGFloat = 1.8
        static let outer: CGFloat = 12
        static let pointed: CGFloat = 20
        static let notched: CGFloat = 18
        static let brightness: CGFloat = 1.25
    }
}

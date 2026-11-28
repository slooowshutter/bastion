import AppKit
import PitwallKit

// Part 22, card A2204 (CONTRACTS-22.md section 2.3). The look "Mood"
// (testing-ui/app/variants/statusbar/v17-mood.tsx): the bar takes the color of
// what matters most right now, as VS Code turns orange while it debugs.
// Something failed: a red wash. An agent waits: apricot. Agents work: blue.
// Nothing to say: the window's own color. The loudest item leaves its side
// and leads at the left edge, in a solid block of that color.

struct MoodBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "mood", name: "Mood", note: "The bar takes the color of what matters most")

    func height(_ context: StatusBarContext) -> CGFloat { Metrics.height }

    /// What matters most: the first item that failed, else the first that
    /// waits, else the first at work, from the left edge to the right edge.
    static func lead(_ items: [StatusBarItem]) -> StatusBarItem? {
        Metrics.order.lazy.compactMap { tone in items.first { $0.tone == tone } }.first
    }

    func edge(left: [StatusBarItem], right: [StatusBarItem]) -> StatusBarItem.ID? {
        Self.lead(left + right)?.id
    }

    /// The window under a wash of the lead's color, its top line in that color.
    func drawBar(in bounds: CGRect, items: [StatusBarItem], _ context: StatusBarContext) {
        let tokens = context.tokens
        guard let lead = Self.lead(items) else {
            tokens.window.color().setFill()
            bounds.fill()
            StatusBarParts.topLine(bounds, tokens)
            return
        }
        let color = StatusBarLook.tone(lead.tone, tokens)
        RGB.mix(color, tokens.window, Metrics.washShare).color().setFill()
        bounds.fill()
        color.color(Metrics.lineAlpha).setFill()
        CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: Metrics.line).fill(using: .sourceOver)
    }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        if place.isEdge {
            // The lead's block: its color, dark words at weight 600, `hover:brightness-110`, and while its menu is open.
            let bright: CGFloat = place.lit || place.active ? Metrics.brightness : 1
            let fill = StatusBarParts.bright(StatusBarLook.tone(item.tone, tokens).color(), bright)
            let ink = Metrics.ink.color()
            var words = StatusBarPart.text(item.text, font: StatusBarParts.font(tokens, Metrics.textSize, .semibold), color: ink)
            words.isValue = true
            return StatusBarCell(
                parts: [.icon(item.id, box: Metrics.icon, stroke: Metrics.leadStroke, color: ink), words], gap: Metrics.gap,
                leading: Metrics.leadPaddingX, trailing: Metrics.leadPaddingX,
                under: { bounds in
                    fill.setFill()
                    bounds.fill()
                })
        }
        return StatusBarCell(
            parts: [
                .icon(item.id, box: Metrics.icon, stroke: Metrics.stroke, color: tokens.text.color(Metrics.iconAlpha)),
                .value(item, font: StatusBarParts.font(tokens, Metrics.textSize), color: tokens.text.color(), quiet: false, tokens: tokens),
            ],
            gap: Metrics.gap, leading: Metrics.paddingX, trailing: Metrics.paddingX,
            under: { bounds in
                // `hover:bg-black/[0.14] data-[active]:bg-black/[0.18]`.
                guard place.active || place.lit else { return }
                StatusBarLook.shade.color(place.active ? Metrics.activeAlpha : Metrics.hoverAlpha).setFill()
                bounds.fill(using: .sourceOver)
            })
    }

    enum Metrics {
        /// `h-[26px]`, the items the whole height.
        static let height: CGFloat = 26
        /// Failed, then waits, then at work.
        static let order: [StatusBarItem.Tone] = [.error, .warn, .busy]
        /// The lead's color at 20 percent over the window, its line at 45 percent.
        static let washShare = 0.2
        static let lineAlpha = 0.45
        static let line: CGFloat = 1
        /// The lead: `gap-1.5 px-3 text-[12px] font-semibold`, `#141413` on its color, its icon 13 with a line of 2.
        static let ink = RGB(red: 0x14, green: 0x14, blue: 0x13)
        static let leadPaddingX: CGFloat = 12
        static let leadStroke: CGFloat = 2
        static let brightness: CGFloat = 1.1
        /// An item: `gap-1.5 px-2 text-[12px]`, its icon 13 with a line of 1.7 at `opacity-70`; black at 0.14 under
        /// the pointer, 0.18 while pressed or open.
        static let gap: CGFloat = 6
        static let paddingX: CGFloat = 8
        static let textSize: CGFloat = 12
        static let icon: CGFloat = 13
        static let stroke: CGFloat = 1.7
        static let iconAlpha = 0.7
        static let hoverAlpha = 0.14
        static let activeAlpha = 0.18
    }
}

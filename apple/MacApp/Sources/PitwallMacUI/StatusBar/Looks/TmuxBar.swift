import AppKit
import PitwallKit

// Part 22, card A2203 (CONTRACTS-22.md section 2.3). The look "tmux"
// (testing-ui/app/variants/statusbar/v08-tmux.tsx): the status line of a
// terminal, for the owner who lives in one. Monospaced, lower case keys, the
// first item and the last in accent blocks at both ends, and each value in
// the color of its state.

struct TmuxBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "tmux", name: "tmux", note: "Monospaced, in brackets, as a terminal")

    func height(_ context: StatusBarContext) -> CGFloat { Metrics.height }

    /// The first item of the left side stands in its block at the left edge.
    func edge(left: [StatusBarItem], right: [StatusBarItem]) -> StatusBarItem.ID? { left.first?.id }

    func drawBar(in bounds: CGRect, items: [StatusBarItem], _ context: StatusBarContext) {
        Self.ground(context.tokens).color().setFill()
        bounds.fill()
        StatusBarParts.topLine(bounds, context.tokens)
    }

    /// `color-mix(in srgb, var(--theme-window) 70%, black)`.
    static func ground(_ tokens: StyleTokens) -> RGB {
        RGB.mix(tokens.window, StatusBarLook.shade, Metrics.windowShare)
    }

    /// The words of a block: the Mac as `[home-mac]`, the notifications as `3 new`.
    static func block(_ item: StatusBarItem) -> String {
        switch item.id {
        case .host:
            // The web's `replace(" ", "-")`: the first space only.
            let name = item.text.lowercased()
            return "[\(name.range(of: " ").map { name.replacingCharacters(in: $0, with: "-") } ?? name)]"
        case .notifications: return "\(item.text) new"
        default: return item.text
        }
    }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        if place.isEdge || (place.side == .right && place.index == 0) {
            // `hover:brightness-110`, and while its menu is open.
            let bright: CGFloat = place.lit || place.active ? Metrics.brightness : 1
            var words = StatusBarPart.text(
                Self.block(item), font: tokens.monoFont(Metrics.textSize, .semibold), color: StatusBarParts.bright(tokens.window.color(), bright))
            words.isValue = true
            let fill = StatusBarParts.bright(tokens.accent.color(), bright)
            return StatusBarCell(
                parts: [words], leading: Metrics.blockPaddingX, trailing: Metrics.blockPaddingX,
                under: { bounds in
                    fill.setFill()
                    bounds.fill()
                })
        }
        let font = tokens.monoFont(Metrics.textSize)
        // `1ch`: the width of a zero in the face.
        let ch = ceil(NSAttributedString(string: "0", attributes: [.font: font]).size().width)
        let value: NSAttributedString
        if let diff = item.diff {
            let text = NSMutableAttributedString(string: "+\(diff.added)", attributes: [.font: font, .foregroundColor: StatusBarLook.tone(.ok, tokens).color()])
            text.append(NSAttributedString(string: "-\(diff.removed)", attributes: [.font: font, .foregroundColor: StatusBarLook.tone(.error, tokens).color()]))
            value = text
        } else {
            let color = item.tone == .plain ? tokens.text : StatusBarLook.tone(item.tone, tokens)
            value = NSAttributedString(string: item.figure ?? item.text, attributes: [.font: font, .foregroundColor: color.color()])
        }
        var words = StatusBarPart.text(value)
        words.isValue = true
        return StatusBarCell(
            parts: [.text(item.short.lowercased(), font: font, color: tokens.faint.color()), words], gap: ch, leading: ch, trailing: ch,
            under: { bounds in StatusBarParts.wash(place, tokens, in: bounds, radius: 0) })
    }

    enum Metrics {
        /// `h-[22px] text-[11.5px]` in the code face.
        static let height: CGFloat = 22
        static let textSize: CGFloat = 11.5
        /// The window at 70 percent over black.
        static let windowShare = 0.7
        /// A block: `px-2.5 font-semibold`, `hover:brightness-110`.
        static let blockPaddingX: CGFloat = 10
        static let brightness: CGFloat = 1.1
    }
}

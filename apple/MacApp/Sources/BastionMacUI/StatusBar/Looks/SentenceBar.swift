import AppKit
import BastionKit

// Part 22, card A2204 (CONTRACTS-22.md section 2.3). The look "Sentence"
// (testing-ui/app/variants/statusbar/v15-sentence.tsx): the bar says where
// things are in plain words, as a person would tell you. "On Home Mac,
// bern/standings-tie-break, 2 to push, 3 of 4 checks passed, 2 running." Each
// phrase is a click; the commas and the full stop between them are not.

struct SentenceBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "sentence", name: "Sentence", note: "The state of things, written in words")

    func height(_ context: StatusBarContext) -> CGFloat { Metrics.height }

    /// `px-3`, less the room a phrase's wash takes past its words on the left
    /// (`-mx-[3px] px-[3px]`). On the right the full stop ends the side.
    func content(of bounds: CGRect, _ context: StatusBarContext) -> CGRect {
        let left = Metrics.paddingX - Metrics.wash
        return CGRect(x: bounds.minX + left, y: bounds.minY, width: max(0, bounds.width - left - Metrics.paddingX), height: bounds.height)
    }

    func drawBar(in bounds: CGRect, items: [StatusBarItem], _ context: StatusBarContext) {
        context.tokens.window.color().setFill()
        bounds.fill()
    }

    /// The words around each value: before it, the value, after it. The
    /// value stays the item's words, so every look shows the same content.
    static func phrase(_ item: StatusBarItem) -> (before: String, value: String, after: String) {
        let detail = item.detail
        switch item.id {
        case .host: return ("On ", item.text, "")
        case .branch, .stage: return ("", item.text, detail.map { ", \($0)" } ?? "")
        case .changes: return ("", item.text, detail.map { " in \($0)" } ?? "")
        case .checks: return ("", item.text, " checks passed")
        case .servers: return ("", item.text, item.tone == .warn ? detail.map { ", \($0)" } ?? "" : "")
        case .model: return ("", item.text, detail.map { ", \($0.lowercased())" } ?? "")
        case .context: return ("Context ", item.text, " full")
        case .usage: return ("", item.text, " of 5 hours")
        case .fable: return ("", item.text, " of Fable")
        case .reset: return ("Resets at ", item.text, "")
        case .cost:
            let period = detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return ("", item.text, period.isEmpty ? "" : " \(period)")
        case .notifications: return ("", item.text, " new")
        case .terminals, .needsYou, .working, .retry, .cursor, .indent, .encoding, .language, .update: return ("", item.text, "")
        }
    }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        let (before, value, after) = Self.phrase(item)
        let font = tokens.font(Metrics.textSize)
        let mute = tokens.soft.color()
        let color: RGB =
            switch item.tone {
            case .plain: tokens.text
            case .accent: tokens.accent
            default: StatusBarLook.tone(item.tone, tokens)
            }
        // The last phrase of a side ends with a full stop, the others with a comma.
        let last = place.side == .left ? place.index == place.count - 1 : place.index == 0
        var words: [StatusBarPart] = []
        if !before.isEmpty { words.append(.text(before, font: font, color: mute)) }
        var figure = StatusBarPart.text(value, font: StatusBarParts.font(tokens, Metrics.textSize), color: color.color())
        figure.isValue = true
        words.append(figure)
        if !after.isEmpty { words.append(.text(after, font: font, color: mute)) }
        let phrase = StatusBarPart.row(words, gap: 0)
        let mark = StatusBarPart.text(last ? "." : ",", font: font, color: mute)
        // The phrase's wash reaches 3 past its words on each side; the mark stands right after the words,
        // and `mr-[0.4em]` after a comma.
        let wash = Metrics.wash
        let box = 2 * wash + phrase.width
        let trailing = last ? max(0, wash - mark.width) : Metrics.textSize * Metrics.after - wash
        func hit(_ bounds: CGRect) -> CGRect { CGRect(x: bounds.minX, y: bounds.minY, width: box, height: bounds.height) }
        return StatusBarCell(
            parts: [phrase, mark], leading: wash, trailing: trailing, height: Metrics.itemHeight,
            outline: { bounds in NSBezierPath(rect: hit(bounds)) },
            under: { bounds in StatusBarParts.wash(place, tokens, in: hit(bounds), radius: Metrics.radius) })
    }

    enum Metrics {
        /// `h-[30px] px-3 text-[12.5px]`, in the face of the interface.
        static let height: CGFloat = 30
        static let paddingX: CGFloat = 12
        static let textSize: CGFloat = 12.5
        /// A phrase: `-mx-[3px] h-[22px] rounded-[5px] px-[3px]`; a comma's `mr-[0.4em]`.
        static let itemHeight: CGFloat = 22
        static let wash: CGFloat = 3
        static let radius: CGFloat = 5
        static let after: CGFloat = 0.4
    }
}

import AppKit
import BastionKit

// Part 22, card A2203 (CONTRACTS-22.md section 2.3). How a look of the status
// bar plugs in, as the web's `StatusBar` hands its items to one look of twenty
// (testing-ui/app/variants/statusbar/index.tsx): `StatusBarView` and
// `StatusBarItemView` ask the look in front how to draw. The items, their
// order, their side, their clicks and the bar's menus stay the bar's; a look
// only draws. Each look is one file of this folder, listed in
// `StatusBarLooks.swift`.

/// One look of the status bar: its height, its background, how its two sides
/// are spaced and decorated, and each item.
@MainActor
protocol StatusBarDrawing {
    /// The web's id, name and note (`catalog.ts`, `styles`).
    var style: StatusBarStyle { get }

    /// The height of the bar in the window.
    func height(_ context: StatusBarContext) -> CGFloat

    /// Where the items stand inside the bar's bounds: what the look's
    /// paddings and boxes leave. Each item fills its height, or stands in
    /// its middle at the height of its cell. Default: the whole bar.
    func content(of bounds: CGRect, _ context: StatusBarContext) -> CGRect

    /// The item that stands at the left edge, outside the two sides, and
    /// never gives way (Classic's Mac on its block). It leaves its side.
    /// Default: none.
    func edge(left: [StatusBarItem], right: [StatusBarItem]) -> StatusBarItem.ID?

    /// The items of one side, in the order the look draws them. Default:
    /// the catalog's.
    func order(_ items: [StatusBarItem]) -> [StatusBarItem]

    /// The room between two neighbours of a side; `nil` stands for the
    /// side's outer or inner end. It may be below 0: the items overlap,
    /// the one nearer the middle of the bar over the other. Default: 0.
    func gap(_ side: StatusBarItem.Side, between first: StatusBarItem?, and second: StatusBarItem?) -> CGFloat

    /// The bar under its sides, in its whole bounds. Where a side is cut,
    /// it fades into this drawing (the web's mask), so a cut item ends in
    /// the bar's own color and lines.
    func drawBar(in bounds: CGRect, items: [StatusBarItem], _ context: StatusBarContext)

    /// What a side draws under its items (capsules, lines between them),
    /// given each item's frame in the side. Default: nothing.
    func drawSide(_ side: StatusBarItem.Side, _ placed: [(item: StatusBarItem, frame: CGRect)], in bounds: CGRect, _ context: StatusBarContext)

    /// One item, at its place and in its state.
    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell

    /// How the pointer's coming and going plays out, for an item
    /// (`StatusBarPlace.focus`) and for the whole bar
    /// (`StatusBarContext.focus`). With less motion it is at once. Default:
    /// at once.
    var focusMotion: StatusBarMotion { get }

    /// True while something of the look moves on its own: the bar draws
    /// again at each frame, unless the Motion setting stills it. Default:
    /// false.
    func moves(_ context: StatusBarContext) -> Bool
}

extension StatusBarDrawing {
    func content(of bounds: CGRect, _ context: StatusBarContext) -> CGRect { bounds }
    func edge(left: [StatusBarItem], right: [StatusBarItem]) -> StatusBarItem.ID? { nil }
    func order(_ items: [StatusBarItem]) -> [StatusBarItem] { items }
    func gap(_ side: StatusBarItem.Side, between first: StatusBarItem?, and second: StatusBarItem?) -> CGFloat { 0 }
    func drawSide(_ side: StatusBarItem.Side, _ placed: [(item: StatusBarItem, frame: CGRect)], in bounds: CGRect, _ context: StatusBarContext) {}
    var focusMotion: StatusBarMotion { .none }
    func moves(_ context: StatusBarContext) -> Bool { false }
}

/// What a look reads of the bar now.
struct StatusBarContext: Equatable {
    /// The theme in front.
    var tokens: StyleTokens
    /// An agent works somewhere, whether the Working item is on or not (the
    /// web's `busy`).
    var busy = false
    /// 0 to 1: the pointer over the bar or a menu of one of its items open,
    /// as the look's `focusMotion` brings it.
    var focus: CGFloat = 0
    /// Less motion: what moves stands still.
    var still = false
}

/// Where an item stands, and its state.
struct StatusBarPlace: Equatable {
    var side = StatusBarItem.Side.left
    /// Its place from the outer edge of its side: 0 at the bar's edge.
    var index = 0
    /// The items of its side.
    var count = 1
    /// At the left edge, outside the two sides (`StatusBarDrawing.edge`).
    var isEdge = false
    /// The pointer is over it.
    var hovered = false
    /// It is pressed, or its menu is open (the web's `data-active`).
    var active = false
    /// A click does something (`StatusBarItem.isClickable`).
    var clickable = false
    /// 0 to 1: hovered, pressed or open, as the look's `focusMotion` brings it.
    var focus: CGFloat = 0

    /// Under the pointer, with a click: the hover's wash. A plain item takes
    /// none, as in Classic (card A932).
    var lit: Bool { clickable && hovered }
}

/// How the pointer's coming and going plays out: a duration and the web's
/// `cubic-bezier`.
struct StatusBarMotion: Equatable, Sendable {
    var duration: TimeInterval
    var x1: Double
    var y1: Double
    var x2: Double
    var y2: Double

    static let none = StatusBarMotion(duration: 0, x1: 0, y1: 0, x2: 1, y2: 1)
    /// What moves is drawn again 60 times a second.
    static let frame: TimeInterval = 1.0 / 60

    /// The eased share at `share` of the time, as CSS solves a `cubic-bezier`.
    func ease(_ share: Double) -> Double {
        let x = min(1, max(0, share))
        func curve(_ t: Double, _ a: Double, _ b: Double) -> Double {
            let u = 1 - t
            return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
        }
        // The curve's x grows with t: halving finds the t of `x`.
        var low = 0.0
        var high = 1.0
        for _ in 0..<24 {
            let middle = (low + high) / 2
            if curve(middle, x1, x2) < x { low = middle } else { high = middle }
        }
        return curve((low + high) / 2, y1, y2)
    }
}

/// A value that goes to 0 or 1 with a `StatusBarMotion`, read at a moment.
struct StatusBarFocus {
    private(set) var target: CGFloat = 0
    private var from: CGFloat = 0
    private var start: TimeInterval = 0
    private var motion = StatusBarMotion.none

    func value(at now: TimeInterval) -> CGFloat {
        guard motion.duration > 0 else { return target }
        let share = (now - start) / motion.duration
        guard share < 1 else { return target }
        return from + (target - from) * CGFloat(motion.ease(share))
    }

    func isMoving(at now: TimeInterval) -> Bool {
        motion.duration > 0 && now - start < motion.duration
    }

    /// Goes to `target` from where it is now.
    mutating func go(to target: CGFloat, _ motion: StatusBarMotion, at now: TimeInterval) {
        from = value(at: now)
        self.target = target
        self.motion = motion
        start = now
    }
}

/// What a look draws for one item: its parts from left to right `gap`
/// apart, the room before and after them, and what goes under and over
/// them. The web's `Hit` with its children.
@MainActor
struct StatusBarCell {
    var parts: [StatusBarPart]
    var gap: CGFloat = 0
    var leading: CGFloat = 0
    var trailing: CGFloat = 0
    /// `nil`: the height of the bar's content (the web's `h-full`); else the
    /// item stands in its middle at this height.
    var height: CGFloat?
    /// The parts stand in the middle of a wider cell.
    var minWidth: CGFloat = 0
    /// The item's shape, where the pointer reaches it; `nil`: its bounds.
    var outline: (@MainActor (CGRect) -> NSBezierPath)?
    /// Drawn under the parts, in the item's bounds: its fill, its washes.
    var under: (@MainActor (CGRect) -> Void)?
    /// Drawn over the parts, in the item's bounds.
    var over: (@MainActor (CGRect) -> Void)?

    private var row: StatusBarPart { .row(parts, gap: gap) }

    var width: CGFloat { max(minWidth, leading + row.width + trailing) }

    /// Each part that draws, with its frame in `bounds`.
    func placed(in bounds: CGRect) -> [(part: StatusBarPart, frame: CGRect)] {
        let row = self.row
        let inner = leading + row.width + trailing
        // In a cell wider than its parts (`minWidth`), they stand in the middle.
        let start = minWidth > inner ? max(0, (bounds.width - inner) / 2) : 0
        let x = bounds.minX + start + leading
        return row.placed(in: CGRect(x: x, y: bounds.minY, width: row.width, height: bounds.height))
    }

    func draw(in bounds: CGRect) {
        under?(bounds)
        for (part, frame) in placed(in: bounds) { part.draw(in: frame) }
        over?(bounds)
    }

    /// The item's value: its words and where they stand in `bounds`.
    func value(in bounds: CGRect) -> (text: NSAttributedString, frame: CGRect)? {
        for (part, frame) in placed(in: bounds) where part.isValue {
            if case .text(let text, _) = part.kind { return (text, frame) }
        }
        return nil
    }
}

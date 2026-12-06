import SwiftUI

// Card A3000 (CONTRACTS-30.md section 10). Chief's mark: the 3 by 3 pixel
// mark of the web design (affectUI's `Avatar` of the kind `agent`,
// testing-ui/components/ui/avatar.tsx), in the accent color of the app that
// draws it. One view for both apps, used wherever Chief shows. No AppKit and
// no UIKit: SwiftUI alone.
//
// The web makes the pattern of an agent from its ID. Chief is one agent, so
// its pattern is fixed here: the one that the web's `pattern("chief")`
// gives, a crown.

/// The IDs that the tests and the pictures find the mark by.
public enum ChiefMarkID {
    public static let mark = "chief.mark"
}

/// Chief's mark.
public struct ChiefMark: View {
    /// The nine cells, row after row from the top left: true is a square.
    ///
    ///     ■ · ■
    ///     ■ ■ ■
    ///     · · ·
    public nonisolated static let pattern: [Bool] = [true, false, true, true, true, true, false, false, false]
    /// When each cell starts its twinkle, in seconds: a diagonal wave from
    /// the top left (the web's `WAVE`).
    public nonisolated static let wave: [TimeInterval] = [0, 0.12, 0.24, 0.12, 0.24, 0.36, 0.24, 0.36, 0.48]
    /// One twinkle of a cell, in seconds, and how far it dims.
    public nonisolated static let period: TimeInterval = 1.2
    /// The twinkle is drawn this often, in seconds: it is slow, and a list may hold many marks.
    public nonisolated static let frame: TimeInterval = 1.0 / 30
    public nonisolated static let dimmed = 0.2
    /// The moment of the twinkle that a picture shows (`chiefMarkTime`): the
    /// wave has just reached the far corner, so each diagonal of the mark
    /// has another strength and the picture reads as a mark at work.
    public nonisolated static let pictureTime: TimeInterval = 0.48

    private let color: Color
    private let size: CGFloat
    private let working: Bool
    private let outlined: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.chiefMarkTime) private var pinned

    /// - `color`: the accent of the app's theme.
    /// - `size`: the side of the mark, in points: three cells and the two
    ///   gaps between them.
    /// - `working`: a thread of Chief works. Every cell then twinkles in a
    ///   wave, as on the web. With Reduce Motion on, the mark stays still.
    /// - `outlined`: the squares are drawn as outlines, for a workspace at
    ///   "Chief drafts" (10.2 rule 4).
    public init(color: Color, size: CGFloat = 14, working: Bool = false, outlined: Bool = false) {
        self.color = color
        self.size = size
        self.working = working
        self.outlined = outlined
    }

    public var body: some View {
        Group {
            if working, !reduceMotion, pinned == nil {
                TimelineView(.animation(minimumInterval: Self.frame)) { context in
                    cells(at: context.date.timeIntervalSinceReferenceDate)
                }
            } else {
                // Still: the pattern, or the moment that a picture pinned.
                cells(at: working && !reduceMotion ? pinned : nil)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(working ? "Chief, working" : "Chief")
        .accessibilityIdentifier(ChiefMarkID.mark)
    }

    private func cells(at time: TimeInterval?) -> some View {
        Canvas { context, _ in
            for index in Self.pattern.indices {
                let opacity = Self.opacity(cell: index, twinklingAt: time)
                guard opacity > 0 else { continue }
                let rect = Self.cellRect(index, side: size)
                let radius = rect.width / 4
                var path = Path(roundedRect: rect, cornerRadius: radius)
                if outlined {
                    // The line sits inside the cell, so the mark keeps its size.
                    let line = max(1, rect.width / 4)
                    path = Path(roundedRect: rect.insetBy(dx: line / 2, dy: line / 2), cornerRadius: max(0, radius - line / 2))
                    context.stroke(path, with: .color(color.opacity(opacity)), lineWidth: line)
                } else {
                    context.fill(path, with: .color(color.opacity(opacity)))
                }
            }
        }
    }

    // MARK: The shape, for a view that is not SwiftUI

    /// The frame of a cell in a mark of `side` points, from the top left.
    /// A cell is a quarter of the side, a gap half a cell (the web's 4 px
    /// squares with 2 px between them).
    public nonisolated static func cellRect(_ index: Int, side: CGFloat) -> CGRect {
        let cell = side / 4
        let step = cell * 1.5
        return CGRect(x: CGFloat(index % 3) * step, y: CGFloat(index / 3) * step, width: cell, height: cell)
    }

    /// How strong a cell is drawn, 0 to 1.
    ///
    /// `time` `nil`: the still mark. A square of the pattern is 1, the rest
    /// 0. With a time, in seconds: the mark twinkles, as the web's does
    /// while its agent works. Every one of the nine cells is then lit. A
    /// cell is 1 until its place in `wave`, then dims to `dimmed` and comes
    /// back once each `period`, eased in and out.
    public nonisolated static func opacity(cell index: Int, twinklingAt time: TimeInterval?) -> Double {
        guard pattern.indices.contains(index) else { return 0 }
        guard let time else { return pattern[index] ? 1 : 0 }
        let since = time - wave[index]
        guard since > 0 else { return 1 }
        // 0 at the start of a twinkle, 1 at its middle, 0 at its end.
        let phase = since.truncatingRemainder(dividingBy: period) / period
        let half = phase < 0.5 ? phase * 2 : (1 - phase) * 2
        let eased = half * half * (3 - 2 * half)
        return 1 - (1 - dimmed) * eased
    }
}

private struct ChiefMarkTimeKey: EnvironmentKey {
    static let defaultValue: TimeInterval? = nil
}

extension EnvironmentValues {
    /// The moment of the twinkle that every `ChiefMark` below draws, in
    /// seconds from its start, in place of the clock. `nil`, the default:
    /// the mark runs on the clock. A fixture that takes pictures pins it
    /// (to `ChiefMark.pictureTime`), so that a picture is the same at each
    /// run.
    public var chiefMarkTime: TimeInterval? {
        get { self[ChiefMarkTimeKey.self] }
        set { self[ChiefMarkTimeKey.self] = newValue }
    }
}

import SwiftUI

// Card A1801. The marks of the Vault's rows, as v11-vault.tsx draws them:
// X's own mark and ElevenLabs' two bars, filled, and Lucide's `key-round`
// (lucide-react 1.72) for a key of the owner's, stroked; each on the grid of
// 24 with `SettingsPen`. And Lucide's `plus` of "Add a key".

enum VaultMark: Equatable, Sendable {
    case x, elevenLabs, key
    /// "Add a key".
    case plus

    /// The mark in a square of `size`, in `color`. A stroke is the web's 1.6 of the grid, as lucide draws it.
    func view(size: CGFloat, color: Color) -> some View {
        Outline(mark: self)
            .stroke(isStroked ? color : .clear, style: StrokeStyle(lineWidth: VaultMetrics.markStroke * size / 24, lineCap: .round, lineJoin: .round))
            .background(Outline(mark: self).fill(isStroked ? .clear : color, style: FillStyle(eoFill: true)))
            .overlay {
                // The eye of `key-round`, a filled dot.
                if self == .key { Outline(mark: self, dotOnly: true).fill(color) }
            }
            .frame(width: size, height: size)
    }

    private var isStroked: Bool { self == .key || self == .plus }

    private struct Outline: Shape {
        let mark: VaultMark
        var dotOnly = false

        func path(in rect: CGRect) -> Path { dotOnly ? mark.dot(in: rect) : mark.path(in: rect) }
    }

    /// The dot of `key-round`: `circle cx=16.5 cy=7.5 r=.5`, filled.
    func dot(in rect: CGRect) -> Path {
        var pen = SettingsPen(rect: rect)
        if self == .key { pen.circle(16.5, 7.5, 0.5) }
        return pen.path
    }

    /// The mark's outline in `rect`, on the grid of 24.
    func path(in rect: CGRect) -> Path {
        var pen = SettingsPen(rect: rect)
        switch self {
        case .x:
            // X's mark: the wide stroke with the narrow one, and the slit of the wide one, filled even-odd.
            for (x, y) in [
                (18.901, 1.153), (22.581, 1.153), (14.541, 10.343), (24, 22.846), (16.594, 22.846), (10.794, 15.262), (4.156, 22.846),
                (0.474, 22.846), (9.074, 13.016), (0, 1.154), (7.594, 1.154), (12.837, 8.086),
            ] as [(CGFloat, CGFloat)] {
                if pen.path.isEmpty { pen.move(x, y) } else { pen.line(x, y) }
            }
            pen.close()
            pen.move(17.61, 20.644)
            pen.line(19.649, 20.644)
            pen.line(6.486, 3.24)
            pen.line(4.298, 3.24)
            pen.close()
        case .elevenLabs:
            pen.rect(7, 4, 3.2, 16, radius: 0.6)
            pen.rect(13.8, 4, 3.2, 16, radius: 0.6)
        case .key:
            // `M2.586 17.414A2 2 0 0 0 2 18.828V21a1 1 0 0 0 1 1h3a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h1a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h.172
            // a2 2 0 0 0 1.414-.586l.814-.814a6.5 6.5 0 1 0-4-4z`
            pen.move(2.586, 17.414)
            pen.arc(2, sweep: false, 2, 18.828)
            pen.line(2, 21)
            pen.arc(1, sweep: false, 3, 22)
            pen.line(6, 22)
            pen.arc(1, sweep: false, 7, 21)
            pen.line(7, 20)
            pen.arc(1, sweep: true, 8, 19)
            pen.line(9, 19)
            pen.arc(1, sweep: false, 10, 18)
            pen.line(10, 17)
            pen.arc(1, sweep: true, 11, 16)
            pen.line(11.172, 16)
            pen.arc(2, sweep: false, 12.586, 15.414)
            pen.line(13.4, 14.6)
            pen.arc(6.5, large: true, sweep: false, 9.4, 10.6)
            pen.close()
        case .plus:
            pen.move(5, 12)
            pen.line(19, 12)
            pen.move(12, 5)
            pen.line(12, 19)
        }
        return pen.path
    }
}

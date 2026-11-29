import AppKit

/// Card A922. The line glyphs of the command bar: Lucide's, as the web draws
/// them, on Lucide's grid of 24 in a flipped view (y goes down, as in SVG).
enum PaletteGlyph {
    case search
    /// The files: `file-code` for code, `file-text` for Markdown, `braces`
    /// for JSON, `database` for SQL (the web's `FileMark`).
    case fileCode, fileText, braces, database
    case hash, at, check, settings, help, enter
    /// `circle-alert`: the toast of a problem (`PaletteToastView`).
    case alert

    /// The web's `FileMark`: the glyph of the file at `path`.
    static func file(_ path: String) -> PaletteGlyph {
        if path.hasSuffix(".json") { return .braces }
        if path.hasSuffix(".md") { return .fileText }
        if path.hasSuffix(".sql") { return .database }
        return .fileCode
    }

    /// Draws the glyph `size` points wide in the middle of `box`, with a line of `stroke` on the grid of 24.
    @MainActor
    func draw(in box: CGRect, size: CGFloat, color: NSColor, stroke: CGFloat = DockMetrics.iconStroke) {
        if self == .fileCode {
            DockGlyph.file.draw(in: box, size: size, color: color)
            return
        }
        let scale = size / 24
        let origin = CGPoint(x: box.midX - size / 2, y: box.midY - size / 2)
        let pen = Pen(origin: origin, scale: scale)
        switch self {
        case .search:
            pen.circle(11, 11, 8)
            pen.move(21, 21)
            pen.line(16.66, 16.66)
        case .fileCode:
            break
        case .fileText:
            pen.page()
            pen.move(10, 9)
            pen.line(8, 9)
            pen.move(16, 13)
            pen.line(8, 13)
            pen.move(16, 17)
            pen.line(8, 17)
        case .braces:
            // `M8 3H7a2 2 0 0 0-2 2v5a2 2 0 0 1-2 2 2 2 0 0 1 2 2v5c0 1.1.9 2 2 2h1`
            pen.move(8, 3)
            pen.line(7, 3)
            pen.arc(7, 5, 2, 2, from: 270, to: 180)
            pen.line(5, 10)
            pen.arc(3, 10, 2, 2, from: 0, to: 90)
            pen.arc(3, 14, 2, 2, from: 270, to: 360)
            pen.line(5, 19)
            pen.curve(to: (7, 21), (5, 20.1), (5.9, 21))
            pen.line(8, 21)
            // `M16 21h1a2 2 0 0 0 2-2v-5c0-1.1.9-2 2-2a2 2 0 0 1-2-2V5a2 2 0 0 0-2-2h-1`
            pen.move(16, 21)
            pen.line(17, 21)
            pen.arc(17, 19, 2, 2, from: 90, to: 0)
            pen.line(19, 14)
            pen.curve(to: (21, 12), (19, 12.9), (19.9, 12))
            pen.arc(21, 10, 2, 2, from: 90, to: 180)
            pen.line(19, 5)
            pen.arc(17, 5, 2, 2, from: 0, to: -90)
            pen.line(16, 3)
        case .database:
            pen.ellipse(12, 5, 9, 3)
            pen.move(3, 5)
            pen.line(3, 19)
            pen.arc(12, 19, 9, 3, from: 180, to: 0)
            pen.line(21, 5)
            pen.move(3, 12)
            pen.arc(12, 12, 9, 3, from: 180, to: 0)
        case .hash:
            pen.move(4, 9)
            pen.line(20, 9)
            pen.move(4, 15)
            pen.line(20, 15)
            pen.move(10, 3)
            pen.line(8, 21)
            pen.move(16, 3)
            pen.line(14, 21)
        case .at:
            // A ring of 4, and `M16 8v5a3 3 0 0 0 6 0v-1a10 10 0 1 0-4 8`.
            pen.circle(12, 12, 4)
            pen.move(16, 8)
            pen.line(16, 13)
            pen.arc(19, 13, 3, 3, from: 180, to: 0)
            pen.line(22, 12)
            pen.arc(12, 12, 10, 10, from: 0, to: atan2(8, 6) * 180 / .pi - 360)
        case .check:
            pen.move(20, 6)
            pen.line(9, 17)
            pen.line(4, 12)
        case .settings:
            // Lucide's `settings-2`: two lines, each with a ring at its end.
            pen.move(14, 17)
            pen.line(5, 17)
            pen.move(19, 7)
            pen.line(10, 7)
            pen.circle(17, 17, 3)
            pen.circle(7, 7, 3)
        case .help:
            // `circle-help`: a ring of 10, `M9.09 9a3 3 0 0 1 5.83 1c0 2-3 3-3 3`, and the dot `M12 17h.01`.
            pen.circle(12, 12, 10)
            pen.move(9.09, 9)
            pen.arc(11.92, 10, 3, 3, from: 180 + atan2(1, 2.83) * 180 / .pi, to: 360)
            pen.curve(to: (11.92, 13), (14.92, 12), (11.92, 13))
            pen.move(12, 17)
            pen.line(12.01, 17)
        case .alert:
            // `circle-alert`: a ring of 10, `M12 8v4` and the dot `M12 16h.01`.
            pen.circle(12, 12, 10)
            pen.move(12, 8)
            pen.line(12, 12)
            pen.move(12, 16)
            pen.line(12.01, 16)
        case .enter:
            // `corner-down-left`: `M20 4v7a4 4 0 0 1-4 4H4` and `m9 10-5 5 5 5`.
            pen.move(20, 4)
            pen.line(20, 11)
            pen.arc(16, 11, 4, 4, from: 0, to: 90)
            pen.line(4, 15)
            pen.move(9, 10)
            pen.line(4, 15)
            pen.line(9, 20)
        }
        pen.path.lineWidth = stroke * scale
        pen.path.lineCapStyle = .round
        pen.path.lineJoinStyle = .round
        color.setStroke()
        pen.path.stroke()
    }
}

/// A path on Lucide's grid of 24, placed at `origin` and scaled. Card A926:
/// the dialogs of part 8 draw their glyphs with it too (`DialogGlyph`).
@MainActor
final class Pen {
    let path = NSBezierPath()
    let origin: CGPoint
    let scale: CGFloat

    init(origin: CGPoint, scale: CGFloat) {
        self.origin = origin
        self.scale = scale
    }

    func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
    }

    func move(_ x: CGFloat, _ y: CGFloat) { path.move(to: at(x, y)) }
    func line(_ x: CGFloat, _ y: CGFloat) { path.line(to: at(x, y)) }

    func curve(to end: (CGFloat, CGFloat), _ first: (CGFloat, CGFloat), _ second: (CGFloat, CGFloat)) {
        path.curve(to: at(end.0, end.1), controlPoint1: at(first.0, first.1), controlPoint2: at(second.0, second.1))
    }

    func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
        ellipse(x, y, radius, radius)
    }

    func ellipse(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) {
        path.appendOval(in: CGRect(origin: at(x - rx, y - ry), size: CGSize(width: 2 * rx * scale, height: 2 * ry * scale)))
    }

    /// An arc of the ellipse at (`x`, `y`) from the angle `from` to `to`, in degrees, with y down: 0 is to the
    /// right and 90 is down, so a growing angle turns clockwise on the screen. It goes on from the current
    /// point, in pieces of at most 90 degrees, each a cubic curve.
    func arc(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, from: CGFloat, to: CGFloat) {
        func point(_ angle: CGFloat) -> CGPoint { CGPoint(x: x + rx * cos(angle), y: y + ry * sin(angle)) }
        let start = from * .pi / 180
        let end = to * .pi / 180
        let pieces = max(1, Int((abs(end - start) / (.pi / 2)).rounded(.up)))
        let step = (end - start) / CGFloat(pieces)
        let first = point(start)
        if path.isEmpty { path.move(to: at(first.x, first.y)) } else { path.line(to: at(first.x, first.y)) }
        for index in 0..<pieces {
            let a = start + CGFloat(index) * step
            let b = a + step
            let k = 4 / 3 * tan(step / 4)
            let p = point(a)
            let q = point(b)
            let c1 = CGPoint(x: p.x - k * rx * sin(a), y: p.y + k * ry * cos(a))
            let c2 = CGPoint(x: q.x + k * rx * sin(b), y: q.y - k * ry * cos(b))
            path.curve(to: at(q.x, q.y), controlPoint1: at(c1.x, c1.y), controlPoint2: at(c2.x, c2.y))
        }
    }

    /// The page of `file-text`: the corners of 2 as quarter circles, the fold.
    func page() {
        move(6, 22)
        arc(6, 20, 2, 2, from: 90, to: 180)
        line(4, 4)
        arc(6, 4, 2, 2, from: 180, to: 270)
        line(14, 2)
        line(20, 8)
        line(20, 20)
        arc(18, 20, 2, 2, from: 0, to: 90)
        path.close()
        move(14, 2)
        line(14, 7)
        arc(15, 7, 1, 1, from: 180, to: 90)
        line(20, 8)
    }
}

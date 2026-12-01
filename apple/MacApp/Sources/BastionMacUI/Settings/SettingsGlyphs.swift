import SwiftUI

// Card A931. The glyphs of the sections of the Settings window, Lucide's as
// the web names them in `sectionGroups` (v11-settings.ts), from the paths of
// lucide-react 1.72, written with the commands of SVG on Lucide's grid of 24.

/// A path on Lucide's grid of 24 (y down, as in SVG), drawn in a square: the commands of SVG in absolute points.
struct SettingsPen {
    private(set) var path = Path()
    private let origin: CGPoint
    private let scale: CGFloat
    /// The current point and the start of the figure, on the grid.
    private var point = CGPoint.zero
    private var start = CGPoint.zero

    init(rect: CGRect) {
        origin = rect.origin
        scale = min(rect.width, rect.height) / 24
    }

    private func at(_ point: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + point.x * scale, y: origin.y + point.y * scale)
    }

    /// `M`.
    mutating func move(_ x: CGFloat, _ y: CGFloat) {
        point = CGPoint(x: x, y: y)
        start = point
        path.move(to: at(point))
    }

    /// `L`.
    mutating func line(_ x: CGFloat, _ y: CGFloat) {
        point = CGPoint(x: x, y: y)
        path.addLine(to: at(point))
    }

    /// `C`.
    mutating func curve(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        point = CGPoint(x: x, y: y)
        path.addCurve(to: at(point), control1: at(CGPoint(x: x1, y: y1)), control2: at(CGPoint(x: x2, y: y2)))
    }

    /// `A radius radius 0 large sweep x y`: a circular arc to the point. `sweep` turns with growing angles
    /// (clockwise on the screen); a radius too short for the chord grows to half of it, as SVG says.
    mutating func arc(_ radius: CGFloat, large: Bool = false, sweep: Bool, _ x: CGFloat, _ y: CGFloat) {
        let end = CGPoint(x: x, y: y)
        let dx = end.x - point.x
        let dy = end.y - point.y
        let chord = (dx * dx + dy * dy).squareRoot()
        guard chord > 0 else { return }
        let radius = max(radius, chord / 2)
        let rise = max(0, radius * radius - chord * chord / 4).squareRoot()
        let middle = CGPoint(x: (point.x + end.x) / 2, y: (point.y + end.y) / 2)
        // The center is on one side of the chord or the other: the side whose arc is as long as asked.
        for side: CGFloat in [1, -1] {
            let center = CGPoint(x: middle.x - side * rise * dy / chord, y: middle.y + side * rise * dx / chord)
            let from = atan2(point.y - center.y, point.x - center.x)
            var turn = atan2(end.y - center.y, end.x - center.x) - from
            if sweep {
                while turn <= 0 { turn += 2 * .pi }
            } else {
                while turn >= 0 { turn -= 2 * .pi }
            }
            if rise == 0 || (abs(turn) > .pi) == large {
                path.addRelativeArc(center: at(center), radius: radius * scale, startAngle: .radians(from), delta: .radians(turn))
                break
            }
        }
        point = end
    }

    /// `Z`.
    mutating func close() {
        path.closeSubpath()
        point = start
    }

    /// `circle`.
    mutating func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
        path.addEllipse(in: CGRect(origin: at(CGPoint(x: x - radius, y: y - radius)), size: CGSize(width: 2 * radius * scale, height: 2 * radius * scale)))
    }

    /// `rect` with its corners.
    mutating func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, radius: CGFloat) {
        path.addRoundedRect(
            in: CGRect(origin: at(CGPoint(x: x, y: y)), size: CGSize(width: width * scale, height: height * scale)),
            cornerSize: CGSize(width: radius * scale, height: radius * scale))
    }

    /// `M x y h.01`: a dot, from the round cap of the line.
    mutating func dot(_ x: CGFloat, _ y: CGFloat) {
        move(x, y)
        line(x + 0.01, y)
    }
}

extension SettingsGlyph {
    /// The glyph of a section, Lucide's icon of the same name.
    func drawSection(_ pen: inout SettingsPen) {
        switch self {
        case .user:
            pen.move(19, 21)
            pen.line(19, 19)
            pen.arc(4, sweep: false, 15, 15)
            pen.line(9, 15)
            pen.arc(4, sweep: false, 5, 19)
            pen.line(5, 21)
            pen.circle(12, 7, 4)
        case .gauge:
            pen.move(12, 14)
            pen.line(16, 10)
            pen.move(3.34, 19)
            pen.arc(10, large: true, sweep: true, 20.66, 19)
        case .palette:
            pen.move(12, 22)
            pen.arc(10, sweep: true, 12, 2)
            // `a10 9 0 0 1 10 9`: a quarter of an ellipse, as a curve.
            pen.curve(17.523, 2, 22, 6.029, 22, 11)
            pen.arc(5, sweep: true, 17, 16)
            pen.line(14.75, 16)
            pen.arc(1.75, sweep: false, 13.35, 18.8)
            pen.line(13.65, 19.2)
            pen.arc(1.75, sweep: true, 12.25, 22)
            pen.close()
            for (x, y): (CGFloat, CGFloat) in [(13.5, 6.5), (17.5, 10.5), (6.5, 12.5), (8.5, 7.5)] {
                pen.circle(x, y, 0.5)
            }
        case .panelBottom:
            pen.rect(3, 3, 18, 18, radius: 2)
            pen.move(3, 15)
            pen.line(21, 15)
        case .messageSquare:
            pen.move(22, 17)
            pen.arc(2, sweep: true, 20, 19)
            pen.line(6.828, 19)
            pen.arc(2, sweep: false, 5.414, 19.586)
            pen.line(3.212, 21.788)
            pen.arc(0.71, sweep: true, 2, 21.286)
            pen.line(2, 5)
            pen.arc(2, sweep: true, 4, 3)
            pen.line(20, 3)
            pen.arc(2, sweep: true, 22, 5)
            pen.close()
        case .code:
            pen.move(16, 18)
            pen.line(22, 12)
            pen.line(16, 6)
            pen.move(8, 6)
            pen.line(2, 12)
            pen.line(8, 18)
        case .squareTerminal:
            pen.move(7, 11)
            pen.line(9, 9)
            pen.line(7, 7)
            pen.move(11, 13)
            pen.line(15, 13)
            pen.rect(3, 3, 18, 18, radius: 2)
        case .bell:
            pen.move(10.268, 21)
            pen.arc(2, sweep: false, 13.732, 21)
            pen.move(3.262, 15.326)
            pen.arc(1, sweep: false, 4, 17)
            pen.line(20, 17)
            pen.arc(1, sweep: false, 20.74, 15.327)
            pen.curve(19.41, 13.956, 18, 12.499, 18, 8)
            pen.arc(6, sweep: false, 6, 8)
            pen.curve(6, 12.499, 4.589, 13.956, 3.262, 15.326)
        case .shieldCheck:
            pen.move(20, 13)
            pen.curve(20, 18, 16.5, 20.5, 12.34, 21.95)
            pen.arc(1, sweep: true, 11.67, 21.94)
            pen.curve(7.5, 20.5, 4, 18, 4, 13)
            pen.line(4, 6)
            pen.arc(1, sweep: true, 5, 5)
            pen.curve(7, 5, 9.5, 3.8, 11.24, 2.28)
            pen.arc(1.17, sweep: true, 12.76, 2.28)
            pen.curve(14.51, 3.81, 17, 5, 19, 5)
            pen.arc(1, sweep: true, 20, 6)
            pen.close()
            pen.move(9, 12)
            pen.line(11, 14)
            pen.line(15, 10)
        case .folderGit:
            // `folder-git-2`.
            pen.move(18, 19)
            pen.arc(5, sweep: true, 13, 14)
            pen.line(13, 22)
            pen.move(9, 20)
            pen.line(4, 20)
            pen.arc(2, sweep: true, 2, 18)
            pen.line(2, 5)
            pen.arc(2, sweep: true, 4, 3)
            pen.line(7.9, 3)
            pen.arc(2, sweep: true, 9.59, 3.9)
            pen.line(10.4, 5.1)
            pen.arc(2, sweep: false, 12.07, 6)
            pen.line(20, 6)
            pen.arc(2, sweep: true, 22, 8)
            pen.line(22, 13)
            pen.circle(13, 12, 2)
            pen.circle(20, 19, 2)
        case .bot:
            pen.move(12, 8)
            pen.line(12, 4)
            pen.line(8, 4)
            pen.rect(4, 8, 16, 12, radius: 2)
            for (x1, y1, x2, y2): (CGFloat, CGFloat, CGFloat, CGFloat) in [(2, 14, 4, 14), (20, 14, 22, 14), (15, 13, 15, 15), (9, 13, 9, 15)] {
                pen.move(x1, y1)
                pen.line(x2, y2)
            }
        case .laptop:
            pen.move(18, 5)
            pen.arc(2, sweep: true, 20, 7)
            pen.line(20, 15.526)
            pen.arc(2, sweep: false, 20.212, 16.423)
            pen.line(21.28, 18.55)
            pen.arc(1, sweep: true, 20.38, 20)
            pen.line(3.62, 20)
            pen.arc(1, sweep: true, 2.72, 18.55)
            pen.line(3.788, 16.423)
            pen.arc(2, sweep: false, 4, 15.526)
            pen.line(4, 7)
            pen.arc(2, sweep: true, 6, 5)
            pen.close()
            pen.move(20.054, 15.987)
            pen.line(3.946, 15.987)
        case .keyboard:
            for (x, y): (CGFloat, CGFloat) in [(6, 8), (10, 8), (14, 8), (18, 8), (8, 12), (12, 12), (16, 12)] {
                pen.dot(x, y)
            }
            pen.move(7, 16)
            pen.line(17, 16)
            pen.rect(2, 4, 20, 16, radius: 2)
        case .fileText:
            // Card A1204. The page, its folded corner, and three lines of text.
            pen.move(6, 22)
            pen.arc(2, sweep: true, 4, 20)
            pen.line(4, 4)
            pen.arc(2, sweep: true, 6, 2)
            pen.line(14, 2)
            pen.arc(2.4, sweep: true, 15.704, 2.706)
            pen.line(19.292, 6.294)
            pen.arc(2.4, sweep: true, 20, 8)
            pen.line(20, 20)
            pen.arc(2, sweep: true, 18, 22)
            pen.close()
            pen.move(14, 2)
            pen.line(14, 7)
            pen.arc(1, sweep: false, 15, 8)
            pen.line(20, 8)
            for (x1, y): (CGFloat, CGFloat) in [(10, 9), (16, 13), (16, 17)] {
                pen.move(x1, y)
                pen.line(8, y)
            }
        case .key:
            // Card A1801. Lucide's `key`: the bit, the shaft, and the ring.
            pen.move(15.5, 7.5)
            pen.line(17.8, 9.8)
            pen.arc(1, sweep: false, 19.2, 9.8)
            pen.line(21.3, 7.7)
            pen.arc(1, sweep: false, 21.3, 6.3)
            pen.line(19, 4)
            pen.move(21, 2)
            pen.line(11.4, 11.6)
            pen.circle(7.5, 15.5, 5.5)
        case .wifi:
            // Part 20. Lucide's `wifi`: three arcs and the dot under them.
            pen.move(2, 8.82)
            pen.arc(15, sweep: true, 22, 8.82)
            pen.move(5, 12.859)
            pen.arc(10, sweep: true, 19, 12.859)
            pen.move(8.5, 16.429)
            pen.arc(5, sweep: true, 15.5, 16.429)
            pen.move(12, 20)
            pen.line(12.01, 20)
        case .mic:
            // Part 23. Lucide's `mic`: the capsule, the cup under it, and its foot.
            pen.rect(9, 2, 6, 13, radius: 3)
            pen.move(19, 10)
            pen.line(19, 12)
            pen.arc(7, sweep: true, 5, 12)
            pen.line(5, 10)
            pen.move(12, 19)
            pen.line(12, 22)
        case .search, .swatchBook, .rotateCcw, .chevronsUpDown:
            // Drawn with the window's own glyphs, in `SettingsControls.swift`.
            break
        }
    }
}

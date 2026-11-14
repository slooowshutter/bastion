import AppKit

// Card A23 (lead). The marks of design 15 that SF Symbols does not have in
// the same shape: the tools of the icon bar and the branch of the
// header (`v15-focus-peek.tsx`, lines 937 to 941 and 954). Each is drawn
// from its outline on a grid of 24, as the design draws it.

/// One mark: lines, as SVG path data, and rings.
struct ShellMark {
    var paths: [String]
    var rings: [(x: CGFloat, y: CGFloat, radius: CGFloat)] = []

    static let branch = ShellMark(
        paths: ["M6 3v12", "M18 9a9 9 0 0 1-9 9"], rings: [(18, 6, 3), (6, 18, 3)])

    static let search = ShellMark(paths: ["M21 21l-4.3-4.3"], rings: [(11, 11, 8)])

    static func tool(_ kind: DrawerKind) -> ShellMark {
        switch kind {
        case .files:
            ShellMark(paths: [
                "M20 10a1 1 0 0 0 1-1V6a1 1 0 0 0-1-1h-2.5a1 1 0 0 1-.8-.4l-.9-1.2A1 1 0 0 0 15 3h-2a1 1 0 0 0-1 1v5a1 1 0 0 0 1 1Z",
                "M20 21a1 1 0 0 0 1-1v-3a1 1 0 0 0-1-1h-2.9a1 1 0 0 1-.88-.55l-.42-.85a1 1 0 0 0-.92-.6H13a1 1 0 0 0-1 1v5a1 1 0 0 0 1 1Z",
                "M3 5a2 2 0 0 0 2 2h3", "M3 3v13a2 2 0 0 0 2 2h3",
            ])
        case .changes:
            ShellMark(paths: ["M13 6h3a2 2 0 0 1 2 2v7", "M11 18H8a2 2 0 0 1-2-2V9"], rings: [(18, 18, 3), (6, 6, 3)])
        case .checks:
            ShellMark(paths: ["M3 17l2 2 4-4", "M3 7l2 2 4-4", "M13 6h8", "M13 12h8", "M13 18h8"])
        case .terminal:
            ShellMark(paths: [
                "M7 11l2-2-2-2", "M11 13h4", "M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2Z",
            ])
        case .tools:
            // Part 4: a wrench, in the outline style of the other marks.
            ShellMark(paths: [
                "M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l3.77-3.77a6 6 0 0 1-7.94 7.94l-6.91 6.91a2.12 2.12 0 0 1-3-3l6.91-6.91a6 6 0 0 1 7.94-7.94l-3.76 3.76Z",
            ])
        }
    }

    /// The mark as a picture of `size` points, drawn in `color` with a line
    /// of `lineWidth` on the grid of 24.
    @MainActor
    func image(size: CGFloat, color: NSColor, lineWidth: CGFloat = 1.75) -> NSImage {
        let mark = self
        return NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            let transform = NSAffineTransform()
            transform.scale(by: rect.width / 24)
            let path = NSBezierPath()
            for data in mark.paths {
                ShellMark.append(data, to: path)
            }
            for ring in mark.rings {
                path.appendOval(in: NSRect(x: ring.x - ring.radius, y: ring.y - ring.radius, width: 2 * ring.radius, height: 2 * ring.radius))
            }
            path.transform(using: transform as AffineTransform)
            path.lineWidth = lineWidth * rect.width / 24
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            color.setStroke()
            path.stroke()
            return true
        }
    }

    /// Adds SVG path data to a path: the commands M, L, H, V, A and Z, in
    /// upper and lower case. That is all that these marks use. A command
    /// that is not known ends the reading.
    private static func append(_ data: String, to path: NSBezierPath) {
        var tokens: [String] = []
        var number = ""
        func flush() {
            if !number.isEmpty { tokens.append(number) }
            number = ""
        }
        for character in data {
            if character.isLetter {
                flush()
                tokens.append(String(character))
            } else if character == "-" {
                flush()
                number = "-"
            } else if character == "." {
                // "-.8-.4" and ".9.5": a second point starts a new number.
                if number.contains(".") { flush() }
                number.append(character)
            } else if character.isNumber {
                number.append(character)
            } else {
                flush()
            }
        }
        flush()

        var index = 0
        var command: Character = "M"
        var point = NSPoint.zero
        var start = NSPoint.zero
        func next() -> CGFloat? {
            guard index < tokens.count, let value = Double(tokens[index]) else { return nil }
            index += 1
            return CGFloat(value)
        }
        while index < tokens.count {
            if let letter = tokens[index].first, letter.isLetter {
                command = letter
                index += 1
            }
            let relative = command.isLowercase
            switch command.uppercased() {
            case "M", "L":
                guard let x = next(), let y = next() else { return }
                let target = relative ? NSPoint(x: point.x + x, y: point.y + y) : NSPoint(x: x, y: y)
                if command.uppercased() == "M" {
                    path.move(to: target)
                    start = target
                    // More pairs after a move are lines.
                    command = relative ? "l" : "L"
                } else {
                    path.line(to: target)
                }
                point = target
            case "H":
                guard let x = next() else { return }
                point = NSPoint(x: relative ? point.x + x : x, y: point.y)
                path.line(to: point)
            case "V":
                guard let y = next() else { return }
                point = NSPoint(x: point.x, y: relative ? point.y + y : y)
                path.line(to: point)
            case "A":
                guard let radius = next(), next() != nil, next() != nil, let large = next(), let sweep = next(), let x = next(), let y = next()
                else { return }
                let target = relative ? NSPoint(x: point.x + x, y: point.y + y) : NSPoint(x: x, y: y)
                arc(from: point, to: target, radius: radius, large: large != 0, sweep: sweep != 0, in: path)
                point = target
            case "Z":
                path.close()
                point = start
            default:
                return
            }
        }
    }

    /// An arc of a circle between two points, as SVG defines it by its two flags.
    private static func arc(from: NSPoint, to: NSPoint, radius: CGFloat, large: Bool, sweep: Bool, in path: NSBezierPath) {
        let halfX = (from.x - to.x) / 2
        let halfY = (from.y - to.y) / 2
        let half = (halfX * halfX + halfY * halfY).squareRoot()
        guard half > 0 else { return }
        // A radius that is too short for the two points grows to fit them.
        let radius = max(radius, half)
        let reach = (radius * radius - half * half).squareRoot() / half * (large != sweep ? 1 : -1)
        let center = NSPoint(x: (from.x + to.x) / 2 + reach * halfY, y: (from.y + to.y) / 2 - reach * halfX)
        let startAngle = atan2(from.y - center.y, from.x - center.x) * 180 / .pi
        let endAngle = atan2(to.y - center.y, to.x - center.x) * 180 / .pi
        // The grid counts y downwards, as SVG does: its "sweep" is the
        // direction in which the angle grows.
        path.appendArc(withCenter: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: !sweep)
    }
}

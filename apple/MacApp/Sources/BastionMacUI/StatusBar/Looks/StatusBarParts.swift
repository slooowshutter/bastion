import AppKit
import BastionKit

// Part 22, card A2203 (CONTRACTS-22.md section 2.3). The parts every look of
// the status bar builds its items with, the web's `items.tsx`: a Lucide icon
// (an SF Symbol here), `Dot`, `Value` and `DiffText`, `MeterBar`, `Ring`, and
// the flex rows they sit in. Each part knows its size, so one list gives an
// item both its width and its drawing.

/// One part of an item.
@MainActor
struct StatusBarPart {
    enum Kind {
        /// An SF Symbol in one color, as Lucide's line icons are.
        case symbol(NSImage, NSColor)
        /// A round dot (`Dot`).
        case dot(NSColor)
        /// Words. `lineHeight`: a line of that height (the web's
        /// `leading-none`), else the words' own.
        case text(NSAttributedString, lineHeight: CGFloat?)
        /// A share as a short bar, rounded at both ends (`MeterBar`).
        case meter(share: Int, color: NSColor, track: NSColor)
        /// A share as a small ring from the top, clockwise (`Ring`).
        case ring(share: Int, line: CGFloat, color: NSColor, track: NSColor)
        /// Parts side by side, `gap` apart, each in the middle of the line.
        case row([StatusBarPart], gap: CGFloat)
        /// Rows from the top, `gap` apart, from the left, the whole in the
        /// middle of its box.
        case column([StatusBarPart], gap: CGFloat)
        /// A drawing of the look's own, in this part's box.
        case drawn(@MainActor (CGRect) -> Void)
    }

    let kind: Kind
    /// Its whole size.
    let size: CGSize
    /// How much of its width it takes and shows, from its left (Quiet's
    /// detail as it opens). `nil`: all of it.
    var shown: CGFloat?
    /// Drawn at this opacity.
    var alpha: CGFloat = 1
    /// The item's words: `StatusBarItemView.text` and `textRect` read them.
    var isValue = false

    /// The width it takes in its row.
    var width: CGFloat { shown.map { max(0, min($0, size.width)) } ?? size.width }

    /// The parts that draw, each with its frame, when this one stands in `frame`.
    func placed(in frame: CGRect) -> [(part: StatusBarPart, frame: CGRect)] {
        switch kind {
        case .row(let parts, let gap):
            var x = frame.minX
            var placed: [(part: StatusBarPart, frame: CGRect)] = []
            for part in parts {
                let y = frame.minY + ((frame.height - part.size.height) / 2).rounded()
                placed += part.placed(in: CGRect(x: x, y: y, width: part.size.width, height: part.size.height))
                x += part.width + gap
            }
            return placed
        case .column(let rows, let gap):
            var y = frame.minY + ((frame.height - size.height) / 2).rounded()
            var placed: [(part: StatusBarPart, frame: CGRect)] = []
            for row in rows {
                placed += row.placed(in: CGRect(x: frame.minX, y: y, width: row.size.width, height: row.size.height))
                y += row.size.height + gap
            }
            return placed
        default:
            return [(self, frame)]
        }
    }

    /// Draws this part, which is no row nor column, in `frame`.
    func draw(in frame: CGRect) {
        guard alpha > 0, width > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if shown != nil {
            // Only what is open shows; the words may stand taller than their line.
            NSBezierPath(rect: CGRect(x: frame.minX, y: frame.minY - frame.height, width: width, height: frame.height * 3)).addClip()
        }
        if alpha < 1 {
            context.setAlpha(alpha)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        switch kind {
        case .symbol(let image, let color):
            StatusBarParts.tint(image, centredIn: frame, color: color)
        case .dot(let color):
            color.setFill()
            NSBezierPath(ovalIn: frame).fill()
        case .text(let text, let lineHeight):
            // A line lower than the words leaves them standing over it equally above and below, as CSS does.
            let natural = ceil(text.size().height)
            let y = lineHeight.map { frame.minY + ($0 - natural) / 2 } ?? frame.minY
            text.draw(at: CGPoint(x: frame.minX, y: y))
        case .meter(let share, let color, let track):
            let radius = frame.height / 2
            let shape = NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius)
            track.setFill()
            shape.fill()
            shape.addClip()
            let filled = CGRect(x: frame.minX, y: frame.minY, width: frame.width * CGFloat(max(4, min(100, share))) / 100, height: frame.height)
            color.setFill()
            NSBezierPath(roundedRect: filled, xRadius: radius, yRadius: radius).fill()
        case .ring(let share, let line, let color, let track):
            let centre = CGPoint(x: frame.midX, y: frame.midY)
            let radius = (frame.width - line) / 2
            let circle = NSBezierPath(ovalIn: frame.insetBy(dx: line / 2, dy: line / 2))
            circle.lineWidth = line
            track.setStroke()
            circle.stroke()
            // From the top, clockwise: in this flipped view the angles grow clockwise.
            let arc = NSBezierPath()
            arc.appendArc(withCenter: centre, radius: radius, startAngle: -90, endAngle: -90 + 360 * CGFloat(max(2, min(100, share))) / 100, clockwise: false)
            arc.lineWidth = line
            arc.lineCapStyle = .round
            color.setStroke()
            arc.stroke()
        case .drawn(let draw):
            draw(frame)
        case .row, .column:
            break
        }
        if alpha < 1 { context.endTransparencyLayer() }
    }
}

@MainActor
extension StatusBarPart {
    /// The icon of `id` in a box of `box` (Lucide's `size`), its line as
    /// thick as Lucide's `strokeWidth` makes it.
    static func icon(_ id: StatusBarItem.ID, box: CGFloat, stroke: CGFloat, color: NSColor) -> StatusBarPart {
        let size = box * StatusBarLook.symbolSize / StatusBarLook.icon
        guard let image = StatusBarParts.symbol(id.symbol, size: size, weight: StatusBarParts.weight(stroke: stroke)) else {
            return StatusBarPart(kind: .drawn { _ in }, size: CGSize(width: box, height: box))
        }
        // A wider symbol (a computer and a phone) keeps its width, so it is not drawn smaller than the others.
        return StatusBarPart(kind: .symbol(image, color), size: CGSize(width: max(box, ceil(image.size.width)), height: box))
    }

    static func dot(_ diameter: CGFloat, _ color: NSColor) -> StatusBarPart {
        StatusBarPart(kind: .dot(color), size: CGSize(width: diameter, height: diameter))
    }

    /// Words. `width`: a box of that width, which longer words pass (the
    /// web's `w-[30px]`). `lineHeight`: see `Kind.text`.
    static func text(_ text: NSAttributedString, width: CGFloat? = nil, lineHeight: CGFloat? = nil) -> StatusBarPart {
        let size = text.size()
        return StatusBarPart(kind: .text(text, lineHeight: lineHeight), size: CGSize(width: width ?? ceil(size.width), height: lineHeight ?? ceil(size.height)))
    }

    static func text(_ string: String, font: NSFont, color: NSColor, width: CGFloat? = nil, lineHeight: CGFloat? = nil) -> StatusBarPart {
        text(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color]), width: width, lineHeight: lineHeight)
    }

    /// The item's value, the web's `Value`: "+26 −2" in the colors of a
    /// diff unless `quiet`, any other value as it is, in `color`.
    static func value(_ item: StatusBarItem, font: NSFont, color: NSColor, quiet: Bool, tokens: StyleTokens, lineHeight: CGFloat? = nil) -> StatusBarPart {
        var part = text(StatusBarParts.value(item, font: font, color: color, quiet: quiet, tokens: tokens), lineHeight: lineHeight)
        part.isValue = true
        return part
    }

    static func meter(_ share: Int, width: CGFloat, height: CGFloat, color: NSColor, track: NSColor) -> StatusBarPart {
        StatusBarPart(kind: .meter(share: share, color: color, track: track), size: CGSize(width: width, height: height))
    }

    static func ring(_ share: Int, size: CGFloat, line: CGFloat, color: NSColor, track: NSColor) -> StatusBarPart {
        StatusBarPart(kind: .ring(share: share, line: line, color: color, track: track), size: CGSize(width: size, height: size))
    }

    static func row(_ parts: [StatusBarPart], gap: CGFloat) -> StatusBarPart {
        let width = parts.reduce(0) { $0 + $1.width } + gap * CGFloat(max(0, parts.count - 1))
        return StatusBarPart(kind: .row(parts, gap: gap), size: CGSize(width: width, height: parts.map(\.size.height).max() ?? 0))
    }

    static func column(_ rows: [StatusBarPart], gap: CGFloat) -> StatusBarPart {
        let height = rows.reduce(0) { $0 + $1.size.height } + gap * CGFloat(max(0, rows.count - 1))
        return StatusBarPart(kind: .column(rows, gap: gap), size: CGSize(width: rows.map(\.width).max() ?? 0, height: height))
    }

    static func drawn(_ size: CGSize, _ draw: @escaping @MainActor (CGRect) -> Void) -> StatusBarPart {
        StatusBarPart(kind: .drawn(draw), size: size)
    }
}

/// What the looks share besides the parts: faces, symbols, the theme's washes.
@MainActor
enum StatusBarParts {
    /// The face of the interface with numbers of one width (`tabular-nums`),
    /// so a count that changes does not move its neighbours.
    static func font(_ tokens: StyleTokens, _ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        let font = tokens.font(size, weight)
        let tabular = font.fontDescriptor.addingAttributes([
            .featureSettings: [
                [NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector]
            ]
        ])
        return NSFont(descriptor: tabular, size: size) ?? font
    }

    /// Lucide draws its lines `strokeWidth` thick on a grid of 24; an SF
    /// Symbol is as thick at these weights.
    static func weight(stroke: CGFloat) -> NSFont.Weight {
        switch stroke {
        case ..<1.75: .regular
        case ..<1.95: .medium
        default: .semibold
        }
    }

    /// The symbol `name`, in the template's black: `tint` colors it. Made once
    /// for each size and weight.
    static func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight) -> NSImage? {
        let key = "\(name) \(size) \(weight.rawValue)"
        if let image = symbols[key] { return image }
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.preferringMonochrome())
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        symbols[key] = image
        return image
    }

    private static var symbols: [String: NSImage] = [:]

    /// `image` in one color, in the middle of `box`. A symbol's second layer
    /// (the screen of a computer) is a line too, as Lucide's are, not a fill.
    static func tint(_ image: NSImage, centredIn box: CGRect, color: NSColor) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let size = image.size
        let rect = CGRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height)
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        color.setFill()
        rect.fill(using: .sourceAtop)
        context.endTransparencyLayer()
    }

    /// The words of `Value`: a diff in the colors of a diff, unless `quiet`.
    static func value(_ item: StatusBarItem, font: NSFont, color: NSColor, quiet: Bool, tokens: StyleTokens) -> NSAttributedString {
        guard !quiet, let diff = item.diff else { return NSAttributedString(string: item.text, attributes: [.font: font, .foregroundColor: color]) }
        let text = NSMutableAttributedString(string: "+\(diff.added)", attributes: [.font: font, .foregroundColor: StatusBarLook.tone(.ok, tokens).color()])
        text.append(NSAttributedString(string: " ", attributes: [.font: font, .foregroundColor: color]))
        text.append(NSAttributedString(string: "\u{2212}\(diff.removed)", attributes: [.font: font, .foregroundColor: StatusBarLook.tone(.error, tokens).color()]))
        return text
    }

    /// The theme's hover wash (`--theme-tint`) and pressed wash (`--theme-press`).
    static func tint(_ tokens: StyleTokens, _ share: CGFloat = 1) -> NSColor { tokens.text.color(tokens.tintAlpha * share) }
    static func press(_ tokens: StyleTokens) -> NSColor { tokens.text.color(tokens.pressAlpha) }

    /// The wash of a look whose items take the tint under the pointer and
    /// the press while pressed or open (`hover:bg-[var(--theme-tint)]
    /// data-[active]:bg-[var(--theme-press)]`); `nil`: none.
    static func wash(_ place: StatusBarPlace, _ tokens: StyleTokens) -> NSColor? {
        if place.active { return press(tokens) }
        return place.lit ? tint(tokens) : nil
    }

    /// Fills `rect` with the wash of `place`, if any.
    static func wash(_ place: StatusBarPlace, _ tokens: StyleTokens, in rect: CGRect, radius: CGFloat) {
        if let color = wash(place, tokens) { fill(rect, radius: radius, color) }
    }

    /// Fills `rect` with `radius` (a pill when it is half the height or more).
    static func fill(_ rect: CGRect, radius: CGFloat, _ color: NSColor) {
        let radius = min(radius, rect.height / 2, rect.width / 2)
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    /// The line along the top of a bar (`inset 0 1px 0 var(--theme-line)`).
    static func topLine(_ bounds: CGRect, _ tokens: StyleTokens) {
        tokens.lineColor.setFill()
        CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: 1).fill(using: .sourceOver)
    }

    /// `color` through CSS's `filter: brightness(amount)`: each channel times
    /// `amount`, at most whole, the same alpha.
    static func bright(_ color: NSColor, _ amount: CGFloat) -> NSColor {
        guard amount != 1, let srgb = color.usingColorSpace(.sRGB) else { return color }
        return NSColor(
            srgbRed: min(1, srgb.redComponent * amount), green: min(1, srgb.greenComponent * amount), blue: min(1, srgb.blueComponent * amount),
            alpha: srgb.alphaComponent)
    }
}

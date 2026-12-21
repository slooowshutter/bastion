import AppKit
import BastionKit

// Card A940. The small parts of the tab "Get started", in the web's look
// (testing-ui/app/onboarding/parts.tsx): the colors of the theme in front,
// the buttons, the marks of the steps, the groups of rows, the agent's face
// and the line glyphs. Every number is the web's, named here once.

/// The web's values for the tab, read from the theme in front.
@MainActor
enum GS {
    static var tokens: StyleTokens { Theme.style }
    static var text: NSColor { tokens.text.color() }
    static var soft: NSColor { tokens.soft.color() }
    /// The web's `mute` is the theme's `soft` (theme-explorer.tsx).
    static var mute: NSColor { tokens.soft.color() }
    static var faint: NSColor { tokens.faint.color() }
    static var accent: NSColor { tokens.accent.color() }
    static var ink: NSColor { tokens.window.color() }
    static var work: NSColor { tokens.work.color() }
    static var line: NSColor { tokens.lineColor }
    static var tint: NSColor { tokens.text.color(tokens.tintAlpha) }
    static var press: NSColor { tokens.text.color(tokens.pressAlpha) }
    /// `color-mix(raised 38%, work)`: a group of rows lifts off the work.
    static var group: NSColor { Theme.mix(tokens.raised.color(), tokens.work.color(), 0.38) }
    /// The right side's ground: `color-mix(window 45%, work)` is the web's
    /// well; the page sits on the work itself since the A930 review.
    /// Card A958: the web writes its three warm and green colors by hand (`o.green`, `o.apricot`,
    /// `#E9C29C`); here each comes from the theme. The green of a step that is done: the app's green of what
    /// is done and added (`Theme.Color.add`, the same in every theme as the states' colors are).
    static var green: NSColor { Theme.Color.add }
    /// The words of a tool that waits for its login (the web's `#E9C29C`): apricot over the text.
    static var warm: NSColor { Theme.GetStarted.warm }
    /// The web's one warm object (`o.apricot`): between the orange and the amber of the states, as the chat's.
    static var apricot: NSColor { Theme.Chat.approvalWarm }
    /// A dark field of the small window (the web's black at 25 percent): the theme's dark glass, its window
    /// at half (`Theme.Chat.approvalBoxFill`).
    static var glass: NSColor { Theme.Chat.approvalBoxFill }

    /// The main button under the pointer: the theme's `text` brighter by 8 percent, as the web's
    /// `hover:brightness-[1.08]` (parts.tsx 80), each channel at most full.
    static var primaryHover: NSColor {
        let text = tokens.text
        func part(_ value: UInt8) -> UInt8 { UInt8(min(255, (Double(value) * 1.08).rounded())) }
        return RGB(red: part(text.red), green: part(text.green), blue: part(text.blue)).color()
    }

    /// `max(6px, --theme-panel-radius)`: a flush theme still has soft cards.
    static var groupRadius: CGFloat { max(6, CGFloat(tokens.panelRadius)) }
    /// The theme's button corner: 8 in Graphite, 3 in Cursor, a pill in Pill themes.
    static func buttonRadius(height: CGFloat) -> CGFloat { tokens.corner(tokens.spec.buttonRadius, height: height) }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont { tokens.font(size, weight) }
    static func mono(_ size: CGFloat) -> NSFont { Theme.Font.mono(size) }

    // MARK: Sizes (v2-checklist.tsx)

    /// `grid-cols-[minmax(380px,420px)_1fr]`.
    static let columnWidth: CGFloat = 420
    static let columnPadX: CGFloat = 32
    static let columnTop: CGFloat = 36
    static let columnBottom: CGFloat = 28
    /// The page at the right: `max-w-[700px] px-12 pt-10`, 820 for the window's picture.
    static let pageWidth: CGFloat = 700
    static let pictureWidth: CGFloat = 820
    static let pagePadX: CGFloat = 48
    static let pageTop: CGFloat = 40
    static let pageBottom: CGFloat = 48
    /// Rows of a group: `px-4 py-3.5`.
    static let rowPadX: CGFloat = 16
    static let rowPadY: CGFloat = 14
}

// MARK: - Labels

@MainActor
func gsLabel(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular, color: NSColor, mono: Bool = false) -> NSTextField {
    let field = shellLabel(text, font: mono ? GS.mono(size) : GS.font(size, weight), color: color)
    field.lineBreakMode = .byTruncatingTail
    return field
}

/// A paragraph that wraps, its lines `line` apart.
@MainActor
func gsParagraph(_ text: String, _ size: CGFloat, color: NSColor, line: CGFloat, weight: NSFont.Weight = .regular) -> DialogParagraph {
    let field = DialogText.wrapping(size: size, weight: weight, color: color, line: line)
    field.font = GS.font(size, weight)
    field.set(text, color: color)
    return field
}

/// A view that knows how high it is at a width.
@MainActor
protocol GSSized: AnyObject {
    func height(forWidth width: CGFloat) -> CGFloat
}

extension DialogParagraph: GSSized {}
extension DialogCommandBox: GSSized {}

/// The height of any view of a stack at `width`.
@MainActor
func gsHeight(_ view: NSView, _ width: CGFloat) -> CGFloat {
    if let sized = view as? GSSized { return sized.height(forWidth: width) }
    if let field = view as? NSTextField { return fittedSize(field).height }
    return view.frame.height
}

/// Views one under the other at its whole width, `spacing` apart, or each
/// with the space before it in `gaps`.
@MainActor
final class GSStack: FlippedView, GSSized {
    var spacing: CGFloat
    /// The space before the view at that index, instead of `spacing`.
    var gaps: [Int: CGFloat] = [:]
    var inset = NSEdgeInsetsZero

    init(spacing: CGFloat = 0, _ views: [NSView] = []) {
        self.spacing = spacing
        super.init(frame: .zero)
        views.forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func height(forWidth width: CGFloat) -> CGFloat {
        let inner = width - inset.left - inset.right
        var total = inset.top + inset.bottom
        for (index, view) in subviews.enumerated() {
            total += (index == 0 ? 0 : gaps[index] ?? spacing) + gsHeight(view, inner)
        }
        return ceil(total)
    }

    override func layout() {
        super.layout()
        let inner = bounds.width - inset.left - inset.right
        var y = inset.top
        for (index, view) in subviews.enumerated() {
            if index > 0 { y += gaps[index] ?? spacing }
            let height = gsHeight(view, inner)
            view.frame = NSRect(x: inset.left, y: y, width: inner, height: height)
            y += height
        }
    }
}

// MARK: - Buttons

/// The web's `Button` of parts.tsx: `primary` is the theme's text color
/// with the window's ink (`h-9 px-4`, 13.5 medium); `secondary` the text at
/// 9 percent; `quiet` only words in `soft`, washed under the pointer.
@MainActor
final class GSButton: HoverControl, GSSized {
    enum Kind { case primary, secondary, quiet }
    enum Size { case small, medium, full }

    let kind: Kind
    let size: GSButton.Size
    /// Drawn off, with a reason in its tooltip, and nothing on a press.
    var isOff = false {
        didSet { refresh() }
    }

    init(_ title: String, kind: Kind, size: GSButton.Size = .medium, id: String? = nil) {
        self.kind = kind
        self.size = size
        super.init()
        self.title = title
        if let id { identifier = NSUserInterfaceItemIdentifier(id) }
        setAccessibilityLabel(title)
        refresh()
    }

    private var height: CGFloat { size == .full ? 44 : size == .small ? 30 : 36 }
    private var pad: CGFloat { size == .small ? 12 : 16 }
    private var titleFont: NSFont {
        size == .full ? GS.font(15, .semibold) : GS.font(size == .small ? 13 : 13.5, kind == .primary ? .medium : .regular)
    }

    var width: CGFloat { shellTextSize(title, font: titleFont).width + 2 * pad }
    func height(forWidth width: CGFloat) -> CGFloat { height }

    private func refresh() {
        let color: NSColor
        switch kind {
        case .primary: color = GS.ink
        case .secondary: color = GS.text
        case .quiet: color = isHovered && !isOff ? GS.text : GS.soft
        }
        attributedTitle = NSAttributedString(string: title, attributes: [.font: titleFont, .foregroundColor: color])
        alphaValue = isOff ? 0.4 : 1
        setAccessibilityEnabled(!isOff)
        needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        refresh()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        refresh()
    }

    /// A press of an off button does nothing: its tooltip says why.
    func press() {
        guard !isOff else { return }
        onPress?()
    }

    override func accessibilityPerformPress() -> Bool {
        press()
        return !isOff
    }

    override func mouseDown(with event: NSEvent) {
        guard !isOff else { return }
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        let radius = size == .full ? HomeOverviewMetrics.listRadius : GS.buttonRadius(height: rect.height)
        let fill: NSColor?
        switch kind {
        case .primary: fill = isHovered && !isOff ? GS.primaryHover : GS.text
        case .secondary: fill = GS.tokens.text.color(isHovered && !isOff ? 0.14 : 0.09)
        case .quiet: fill = isHovered && !isOff ? GS.tint : nil
        }
        if let fill {
            fill.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        }
        super.draw(dirtyRect)
    }
}

// MARK: - Marks

/// The mark of a step: done (a check on `text` at 14 percent), in front (a
/// ring of the accent), still to do (a ring of `text` at 20 percent).
@MainActor
final class GSStepMark: NSView {
    enum State { case done, now, todo }
    var state: State {
        didSet { needsDisplay = true }
    }

    init(_ state: State) {
        self.state = state
        super.init(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let box = NSRect(x: 0, y: (bounds.height - 18) / 2, width: 18, height: 18)
        switch state {
        case .done:
            GS.tokens.text.color(0.14).setFill()
            NSBezierPath(ovalIn: box).fill()
            GSGlyph.check.draw(in: box, size: 11, color: GS.text, width: 2.6)
        case .now:
            let ring = NSBezierPath(ovalIn: box.insetBy(dx: 1, dy: 1))
            ring.lineWidth = 2
            GS.accent.setStroke()
            ring.stroke()
        case .todo:
            let ring = NSBezierPath(ovalIn: box.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 1.5
            GS.tokens.text.color(0.2).setStroke()
            ring.stroke()
        }
    }
}

/// The web's `Done`: a green check in a soft disc of 20.
@MainActor
final class GSDone: NSView {
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Ready")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        GS.green.withAlphaComponent(0.16).setFill()
        NSBezierPath(ovalIn: bounds).fill()
        GSGlyph.check.draw(in: bounds, size: 12.4, color: GS.green, width: 2.2)
    }
}

/// The web's `Spinner`: a ring at 28 percent with a quarter in `soft` that
/// turns; still when nothing moves (`Motion.moves`: Motion "Less", or
/// "System" with the Mac's Reduce motion).
@MainActor
final class GSSpinner: NSView {
    init(size: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        let line: CGFloat = 1.5
        let path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: size, height: size).insetBy(dx: line / 2, dy: line / 2), transform: nil)
        let track = CAShapeLayer()
        let head = CAShapeLayer()
        for (layer, color) in [(track, GS.soft.withAlphaComponent(0.28)), (head, GS.soft)] {
            layer.frame = CGRect(x: 0, y: 0, width: size, height: size)
            layer.path = path
            layer.fillColor = nil
            layer.lineWidth = line
            layer.strokeColor = color.cgColor
            self.layer?.addSublayer(layer)
        }
        head.strokeEnd = 0.25
        head.lineCap = .round
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityLabel("Working")
        // Card A940b: the owner's Motion over the Mac's Reduce motion (A941).
        guard Motion.moves else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = -2 * CGFloat.pi
        turn.duration = 1.4
        turn.repeatCount = .infinity
        head.add(turn, forKey: "turn")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

// MARK: - The agent's face

/// The pixel mark that stands for an agent (affectUI's Avatar, the web's
/// `AgentMark`): a 3 by 3 pattern mirrored left to right, made from a seed,
/// in the accent, on a rounded tile.
@MainActor
final class GSFace: NSView {
    let seed: String
    let tile: Bool

    init(seed: String, size: CGFloat, tile: Bool = true) {
        self.seed = seed
        self.tile = tile
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("The mark of \(seed)")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// The web's `markPattern`: the same face for the same seed.
    static func pattern(_ seed: String) -> [Bool] {
        var hash: UInt32 = 0
        for scalar in seed.unicodeScalars { hash = hash &* 31 &+ scalar.value }
        for round in 0..<64 {
            let bits = (hash >> UInt32(round % 26)) & 63
            let cells = (0..<3).flatMap { row -> [Bool] in
                let a = (bits >> UInt32(row * 2)) & 1 == 1
                let b = (bits >> UInt32(row * 2 + 1)) & 1 == 1
                return [a, b, a]
            }
            if cells.filter({ $0 }).count >= 5 { return cells }
            hash = hash &* 1_103_515_245 &+ 12345
        }
        return [true, false, true, false, true, false, true, false, true]
    }

    override func draw(_ dirtyRect: NSRect) {
        let side = min(bounds.width, bounds.height)
        let box = NSRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        if tile {
            let radius = side * 0.3
            let shape = NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius)
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            NSGradient(colors: [GS.tokens.raised.color(), Theme.mix(GS.tokens.raised.color(), GS.tokens.window.color(), 0.7)])?.draw(in: box, angle: -90)
            NSGraphicsContext.restoreGraphicsState()
            Depth.band(of: box, radius: radius, inset: 1, color: GS.line)
        }
        let square = side * (tile ? 0.135 : 0.28)
        let gap = square * 0.5
        let grid = square * 3 + gap * 2
        let origin = CGPoint(x: box.midX - grid / 2, y: box.midY - grid / 2)
        GS.accent.setFill()
        for (index, on) in Self.pattern(seed).enumerated() where on {
            let cell = NSRect(x: origin.x + CGFloat(index % 3) * (square + gap), y: origin.y + CGFloat(index / 3) * (square + gap), width: square, height: square)
            NSBezierPath(roundedRect: cell, xRadius: square / 4, yRadius: square / 4).fill()
        }
    }
}

// MARK: - Glyphs

/// The line glyphs of the tab that the dialogs do not have: Lucide's, on
/// its grid of 24.
enum GSGlyph {
    case check, folder, branch, pullRequest, lock, refresh, studio, laptop, server, play

    @MainActor
    func draw(in box: CGRect, size: CGFloat, color: NSColor, width: CGFloat = DockMetrics.iconStroke) {
        let scale = size / 24
        let pen = Pen(origin: CGPoint(x: box.midX - size / 2, y: box.midY - size / 2), scale: scale)
        switch self {
        case .check:
            pen.move(20, 6)
            pen.line(9, 17)
            pen.line(4, 12)
        case .folder:
            // `folder-git-2`'s folder: `M9 20H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h3.9a2 2 0 0 1 1.69.9l.81 1.2a2 2 0 0 0 1.67.9H20a2 2 0 0 1 2 2v5`.
            pen.move(9, 20)
            pen.line(4, 20)
            pen.arc(4, 18, 2, 2, from: 90, to: 180)
            pen.line(2, 5)
            pen.arc(4, 5, 2, 2, from: 180, to: 270)
            pen.line(7.9, 3)
            pen.curve(to: (9.59, 3.9), (8.57, 3), (9.2, 3.34))
            pen.line(10.4, 5.1)
            pen.curve(to: (12.07, 6), (10.77, 5.66), (11.4, 6))
            pen.line(20, 6)
            pen.arc(20, 8, 2, 2, from: 270, to: 360)
            pen.line(22, 13)
            // The branch in its corner: two rings and a line.
            pen.circle(14, 20, 2)
            pen.circle(20, 20, 2)
            pen.move(14, 18)
            pen.line(14, 13)
            pen.move(20, 18)
            pen.curve(to: (15.5, 13.6), (20, 15.4), (17.8, 13.6))
        case .branch:
            pen.move(6, 3)
            pen.line(6, 15)
            pen.circle(18, 6, 3)
            pen.circle(6, 18, 3)
            pen.move(18, 9)
            pen.curve(to: (9, 18), (18, 14), (14, 18))
        case .pullRequest:
            pen.circle(18, 18, 3)
            pen.circle(6, 6, 3)
            pen.move(13, 6)
            pen.line(16, 6)
            pen.arc(16, 8, 2, 2, from: 270, to: 360)
            pen.line(18, 15)
            pen.move(6, 9)
            pen.line(6, 21)
        case .lock:
            pen.move(5, 11)
            pen.line(19, 11)
            pen.arc(19, 13, 2, 2, from: 270, to: 360)
            pen.line(21, 20)
            pen.arc(19, 20, 2, 2, from: 0, to: 90)
            pen.line(5, 22)
            pen.arc(5, 20, 2, 2, from: 90, to: 180)
            pen.line(3, 13)
            pen.arc(5, 13, 2, 2, from: 180, to: 270)
            pen.move(7, 11)
            pen.line(7, 7)
            pen.arc(12, 7, 5, 5, from: 180, to: 360)
            pen.line(17, 11)
        case .refresh:
            pen.move(21, 12)
            pen.arc(12, 12, 9, 9, from: 0, to: 270)
            pen.curve(to: (18.74, 5.74), (14.52, 3), (16.93, 4))
            pen.line(21, 8)
            pen.move(21, 3)
            pen.line(21, 8)
            pen.line(16, 8)
        case .studio:
            // A Mac Studio: a low box on its foot, two ports at the front.
            pen.move(5.6, 7.5)
            pen.line(18.4, 7.5)
            pen.arc(18.4, 10.1, 2.6, 2.6, from: 270, to: 360)
            pen.line(21, 14.4)
            pen.arc(18.4, 14.4, 2.6, 2.6, from: 0, to: 90)
            pen.line(5.6, 17)
            pen.arc(5.6, 14.4, 2.6, 2.6, from: 90, to: 180)
            pen.line(3, 10.1)
            pen.arc(5.6, 10.1, 2.6, 2.6, from: 180, to: 270)
            pen.move(6.5, 19.5)
            pen.line(17.5, 19.5)
            pen.move(6.6, 13.6)
            pen.line(6.61, 13.6)
            pen.move(8.6, 13.6)
            pen.line(8.61, 13.6)
            pen.move(15.5, 13.6)
            pen.line(17.9, 13.6)
        case .laptop, .server:
            (self == .laptop ? DialogGlyph.laptop : DialogGlyph.server).draw(in: box, size: size, color: color)
            return
        case .play:
            // The web's filled triangle with soft corners, in a box of 12.
            let small = Pen(origin: CGPoint(x: box.midX - size / 2, y: box.midY - size / 2), scale: size / 12)
            small.move(3, 1.8)
            small.line(3, 10.2)
            small.curve(to: (3.9, 10.7), (3, 10.7), (3.5, 11))
            small.line(10.3, 6.5)
            small.curve(to: (10.3, 5.5), (10.7, 6.3), (10.7, 5.7))
            small.line(3.9, 1.3)
            small.curve(to: (3, 1.8), (3.5, 1), (3, 1.3))
            small.path.close()
            color.setFill()
            small.path.fill()
            return
        }
        pen.path.lineWidth = width * scale
        pen.path.lineCapStyle = .round
        pen.path.lineJoinStyle = .round
        color.setStroke()
        pen.path.stroke()
    }
}

/// A glyph drawn in a view, as an image of the theme's colors at each draw.
@MainActor
final class GSGlyphView: NSView {
    let glyph: GSGlyph
    var color: @MainActor () -> NSColor
    let size: CGFloat

    init(_ glyph: GSGlyph, size: CGFloat, color: @escaping @MainActor () -> NSColor) {
        self.glyph = glyph
        self.size = size
        self.color = color
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        glyph.draw(in: bounds, size: size, color: color())
    }
}

/// The web's `Tile`: a rounded square on `press`, its glyph in `soft`; with
/// `accent`, on the accent at 14 percent and in the accent.
@MainActor
final class GSTile: NSView {
    let glyph: GSGlyph
    let accent: Bool

    init(_ glyph: GSGlyph, size: CGFloat, accent: Bool = false) {
        self.glyph = glyph
        self.accent = accent
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let side = min(bounds.width, bounds.height)
        let radius = (side * 0.28).rounded()
        (accent ? GS.accent.withAlphaComponent(0.14) : GS.press).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        glyph.draw(in: bounds, size: (side * 0.53).rounded(), color: accent ? GS.accent : GS.soft)
    }
}

// MARK: - Groups

/// The web's `Group`: rows on one lifted surface of `group`, with the card's
/// shadow, the theme's corner, and a line between rows.
@MainActor
final class GSGroup: FlippedView, GSSized {
    init(_ rows: [NSView]) {
        super.init(frame: .zero)
        rows.forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func height(forWidth width: CGFloat) -> CGFloat {
        subviews.reduce(0) { $0 + gsHeight($1, width) }
    }

    override func layout() {
        super.layout()
        var y: CGFloat = 0
        for view in subviews {
            let height = gsHeight(view, bounds.width)
            view.frame = NSRect(x: 0, y: y, width: bounds.width, height: height)
            y += height
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = GS.groupRadius
        Depth.outer(GS.tokens.cardShadow, of: bounds, radius: radius, fill: GS.group)
        GS.group.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        Depth.inner(GS.tokens.cardShadow, of: bounds, radius: radius)
        GS.line.setFill()
        for view in subviews.dropFirst() {
            NSRect(x: 0, y: view.frame.minY, width: bounds.width, height: 1).fill()
        }
    }
}

/// One row of a group: what is at its left, its words, and what is at its
/// right. A row with `onPress` washes under the pointer and is a button for
/// VoiceOver.
@MainActor
final class GSRow: FlippedView, GSSized {
    let lead: NSView?
    let words: GSStack
    let trail: NSView?
    /// Under the words, at their width: a command to copy.
    let foot: NSView?
    var onPress: (@MainActor () -> Void)?
    private var hovered = false {
        didSet { if hovered != oldValue { needsDisplay = true } }
    }
    private let leadSize: CGFloat

    init(lead: NSView?, leadSize: CGFloat = 34, words: [NSView], trail: NSView?, foot: NSView? = nil, id: String? = nil) {
        self.lead = lead
        self.leadSize = leadSize
        self.words = GSStack(spacing: 2, words)
        self.trail = trail
        self.foot = foot
        super.init(frame: .zero)
        if let id { identifier = NSUserInterfaceItemIdentifier(id) }
        [lead, self.words, trail, foot].compactMap { $0 }.forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private var wordsX: CGFloat { GS.rowPadX + (lead == nil ? 0 : leadSize + 14) }

    private func trailWidth() -> CGFloat {
        guard let trail else { return 0 }
        if let button = trail as? GSButton { return button.width }
        if let field = trail as? NSTextField { return fittedSize(field).width }
        return trail.frame.width
    }

    private func wordsWidth(_ width: CGFloat) -> CGFloat {
        let trail = trailWidth()
        return max(0, width - wordsX - GS.rowPadX - (trail > 0 ? trail + 16 : 0))
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        let top = max(leadSize, words.height(forWidth: wordsWidth(width)))
        let foot = self.foot.map { 10 + gsHeight($0, width - wordsX - GS.rowPadX) } ?? 0
        return ceil(top + foot + 2 * GS.rowPadY)
    }

    override func layout() {
        super.layout()
        let wordsWidth = wordsWidth(bounds.width)
        let wordsHeight = words.height(forWidth: wordsWidth)
        let top = max(leadSize, wordsHeight)
        lead?.frame = NSRect(x: GS.rowPadX, y: GS.rowPadY, width: leadSize, height: leadSize)
        words.frame = NSRect(x: wordsX, y: GS.rowPadY + ((top - wordsHeight) / 2).rounded(), width: wordsWidth, height: wordsHeight)
        if let trail {
            let width = trailWidth()
            let height = gsHeight(trail, width)
            trail.frame = NSRect(x: bounds.width - GS.rowPadX - width, y: GS.rowPadY + ((top - height) / 2).rounded(), width: width, height: height)
        }
        if let foot {
            let width = bounds.width - wordsX - GS.rowPadX
            foot.frame = NSRect(x: wordsX, y: GS.rowPadY + top + 10, width: width, height: gsHeight(foot, width))
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        guard onPress != nil else { return }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovered = onPress != nil }
    override func mouseExited(with event: NSEvent) { hovered = false }

    /// A row that is a button keeps the click, so its `mouseUp` comes here.
    override func mouseDown(with event: NSEvent) {
        if onPress == nil { super.mouseDown(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard let onPress, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onPress()
    }

    override func isAccessibilityElement() -> Bool { onPress != nil }
    override func accessibilityRole() -> NSAccessibility.Role? { onPress != nil ? .button : nil }
    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return onPress != nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard hovered else { return }
        GS.tint.setFill()
        bounds.fill()
    }
}

/// A radio of the web's `MacChoice`: the accent with an ink dot when on, a
/// ring in `faint` when off.
@MainActor
final class GSRadio: NSView {
    let on: Bool

    init(on: Bool) {
        self.on = on
        super.init(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let box = NSRect(x: 0, y: (bounds.height - 18) / 2, width: 18, height: 18)
        if on {
            GS.accent.setFill()
            NSBezierPath(ovalIn: box).fill()
            GS.ink.setFill()
            NSBezierPath(ovalIn: box.insetBy(dx: 5.5, dy: 5.5)).fill()
        } else {
            let ring = NSBezierPath(ovalIn: box.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 1.5
            GS.faint.setStroke()
            ring.stroke()
        }
    }
}

/// A small dot and its words: "Ready" in green, or a state of a Mac.
@MainActor
final class GSStatus: FlippedView, GSSized {
    private let dot: NSView
    private let label: NSTextField

    init(_ words: String, dot: NSView) {
        self.dot = dot
        label = gsLabel(words, 12.5, color: GS.soft)
        super.init(frame: .zero)
        addSubview(dot)
        addSubview(label)
        frame.size = NSSize(width: dot.frame.width + 8 + fittedSize(label).width, height: max(18, fittedSize(label).height))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func height(forWidth width: CGFloat) -> CGFloat { frame.height }

    override func layout() {
        super.layout()
        let size = fittedSize(label)
        dot.frame.origin = CGPoint(x: 0, y: ((bounds.height - dot.frame.height) / 2).rounded())
        label.frame = NSRect(x: dot.frame.width + 8, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }
}

/// A round dot of one color, `size` wide.
@MainActor
final class GSDot: NSView {
    let color: @MainActor () -> NSColor

    init(size: CGFloat, color: @escaping @MainActor () -> NSColor) {
        self.color = color
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        color().setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }
}

/// A view of a fixed height that draws nothing: the space of a stack.
@MainActor
final class GSSpace: NSView, GSSized {
    let size: CGFloat

    init(_ size: CGFloat) {
        self.size = size
        super.init(frame: NSRect(x: 0, y: 0, width: 0, height: size))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func height(forWidth width: CGFloat) -> CGFloat { size }
}

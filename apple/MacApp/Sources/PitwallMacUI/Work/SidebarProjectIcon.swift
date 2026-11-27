import AppKit
import PitwallKit

// Part 22, card A2205 (CONTRACTS-22.md 5.2). A project's icon, as a Notion page has one: a glyph in one of Notion's
// colors. No project has an icon of its own yet (`docs/TODO.md` 50.1), so it is chosen from the project's ID and
// never changes between runs. The glyphs are the web's `iconGlyphs` (v11-sidebar.tsx 61-64) in SF Symbols that look
// the same; the colors are Notion's of a page icon, the web's `iconColors` (66). Card A2207 shows the same icon on
// Home's Overview: `ProjectIcon.of(projectID:)` for the glyph and its color, or `ProjectIconView` with the mark.

/// The colors the Sidebar draws with, by the web's names (v11-sidebar.tsx 55-66), each from the theme in front.
@MainActor
enum SidebarColors {
    static var text: NSColor { Theme.Color.text }
    static var soft: NSColor { Theme.Color.soft }
    /// The web's `--theme-mute` is the theme's soft text (theme-explorer.tsx 323).
    static var mute: NSColor { Theme.Color.soft }
    /// The web's `--theme-faint`: the soft text at 65 percent over the window, the tokens' `faint`.
    static var faint: NSColor { Theme.style.faint.color() }
    static var tint: NSColor { Theme.Color.hoverWash }
    static var press: NSColor { Theme.Color.hover }
    static var line: NSColor { Theme.Color.line }
    /// The panel's color, under the agent's mark.
    static var frame: NSColor { Theme.Color.surface }
    /// The web's one warm object: the agent waits for the owner, and the count of Needs you.
    static var apricot: NSColor { Theme.Chat.approvalWarm }
    /// Words on the apricot pill: the window's color, as the status bar writes on its colored bar.
    static var onApricot: NSColor { Theme.style.window.color() }
    static var red: NSColor { Theme.Color.del }
    /// The lines a workspace adds and removes, in the colors of the diff.
    static var added: NSColor { Theme.Color.add }
    static var removed: NSColor { Theme.Color.del }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        Theme.style.font(size, weight)
    }

    /// The face of the theme with digits of one width, as the web's `tabular-nums`.
    static func digits(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        let font = font(size, weight)
        let feature: [NSFontDescriptor.FeatureKey: Int] = [.typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector]
        return NSFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: [feature]]), size: size) ?? font
    }

    /// The corner of a button of `height`: the theme's, as the web's `--theme-button-radius`.
    static func corner(_ height: CGFloat) -> CGFloat {
        Theme.style.corner(Theme.style.spec.buttonRadius, height: height)
    }
}

/// A project's icon: an SF Symbol and its color.
struct ProjectIcon: Equatable {
    let symbol: String
    let color: NSColor

    /// The web's 30 glyphs, in its order: Trophy, Castle, AudioLines, Gauge, Blend, Rocket, Code, Terminal, Globe,
    /// Smartphone, Database, Cloud, Cpu, Bot, Brain, Layers, Box, Zap, Flame, Leaf, Star, Heart, Music, Camera,
    /// Palette, Gamepad2, Dumbbell, ShoppingCart, BookOpen, Map. SF Symbols has no castle, rocket or robot: the
    /// columns of a stately building, the paper plane and a head in profile stand in.
    static let symbols = [
        "trophy", "building.columns", "waveform", "gauge.with.needle", "camera.filters", "paperplane",
        "chevron.left.forwardslash.chevron.right", "terminal", "globe", "iphone", "cylinder.split.1x2", "cloud", "cpu",
        "brain.head.profile", "brain", "square.3.layers.3d", "shippingbox", "bolt", "flame", "leaf", "star", "heart",
        "music.note", "camera", "paintpalette", "gamecontroller", "dumbbell", "cart", "book", "map",
    ]

    /// Notion's colors of a page icon (grey, brown, orange, yellow, green, blue, purple, pink, red): Notion's own,
    /// the same in every theme, as the contract keeps Notion's tones.
    static let colors: [UInt32] = [0x9B9B9B, 0xBA856F, 0xE99A5C, 0xCA9849, 0x64B886, 0x5E9BDD, 0xA57BD9, 0xD46A9F, 0xE0675F]

    /// The icon of the project `projectID`. FNV-1a over its bytes picks the glyph, and what is left of it the color:
    /// Swift's own hash changes at each run, this one never.
    static func of(projectID: String) -> ProjectIcon {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in projectID.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3
        }
        let glyphs = UInt64(symbols.count)
        let symbol = symbols[Int(hash % glyphs)]
        let color = colors[Int((hash / glyphs) % UInt64(colors.count))]
        return ProjectIcon(symbol: symbol, color: NSColor(srgbHex: color))
    }

    /// A workspace whose project the app does not know: a page in the soft text, as the web's `FileText`.
    @MainActor static var unknown: ProjectIcon { ProjectIcon(symbol: "doc.text", color: SidebarColors.soft) }

    /// The glyph as an image in its color, at `point` (a menu's item).
    func image(point: CGFloat = ProjectIconView.point) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: point, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
    }
}

/// A project's icon in its box of 20 (`SidebarMetrics.iconBox`), with the state of its agent on the lower right
/// corner, as a presence dot sits on an avatar (the web's `ProjectIcon`, 139): nothing when idle, the turning arc
/// while it works, else a dot in apricot (needs the owner), red (error) or the text color (unread). The mark stands
/// past the box, on a disc of the panel's color.
@MainActor
final class ProjectIconView: NSView {
    /// The SF Symbol's size that draws as large as the web's Lucide glyph of 16 (it fills 20 of its 24).
    nonisolated static let point: CGFloat = 13.5

    let icon: ProjectIcon
    var state: AgentDot {
        didSet { if state != oldValue { showMark() } }
    }
    private let glyph = NSImageView()
    private(set) var mark: SidebarMarkView?

    /// `projectID` nil: the project is not known.
    init(projectID: String?, state: AgentDot = .idle) {
        icon = projectID.map { ProjectIcon.of(projectID: $0) } ?? .unknown
        self.state = state
        super.init(frame: NSRect(x: 0, y: 0, width: SidebarMetrics.iconBox, height: SidebarMetrics.iconBox))
        wantsLayer = true
        glyph.image = NSImage(systemSymbolName: icon.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Self.point, weight: .regular))
        glyph.contentTintColor = icon.color
        glyph.imageScaling = .scaleNone
        glyph.imageAlignment = .alignCenter
        addSubview(glyph)
        showMark()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ProjectIconView is made in code")
    }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: SidebarMetrics.iconBox, height: SidebarMetrics.iconBox) }
    /// The icon and its mark never take a click: the row does.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func showMark() {
        mark?.removeFromSuperview()
        mark = state == .idle ? nil : SidebarMarkView(dot: state)
        if let mark { addSubview(mark) }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        glyph.frame = bounds
        guard let mark else { return }
        let side = mark.side
        mark.frame = NSRect(
            x: bounds.maxX + SidebarMetrics.markRight - side, y: bounds.maxY + SidebarMetrics.markBelow - side, width: side, height: side)
    }
}

/// The agent's mark on a project's icon (the web's `StateDot` and `Working` on a disc of `p-[2px]`): its tooltip and
/// accessibility label say the state. The arc turns, and stands still with less motion.
@MainActor
final class SidebarMarkView: NSView {
    let dot: AgentDot
    let side: CGFloat

    init(dot: AgentDot) {
        self.dot = dot
        side = (dot == .working ? SidebarMetrics.arc : SidebarMetrics.dot) + 2 * SidebarMetrics.markPad
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        wantsLayer = true
        toolTip = dot.label
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(dot.label)
        if dot == .working { addArc() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SidebarMarkView is made in code")
    }

    override var isFlipped: Bool { true }

    /// The color of the dot: `nil` for the arc.
    var color: NSColor? {
        switch dot {
        case .needsYou: SidebarColors.apricot
        case .error: SidebarColors.red
        case .unread: SidebarColors.text
        case .working, .idle: nil
        }
    }

    /// A ring in the soft text at 30 percent with its top quarter in the text color, as the web's bordered circle
    /// with `borderTopColor`. Only the quarter turns.
    private func addArc() {
        let line = SidebarMetrics.arcLine
        let pad = SidebarMetrics.markPad
        let box = NSRect(x: pad, y: pad, width: SidebarMetrics.arc, height: SidebarMetrics.arc).insetBy(dx: line / 2, dy: line / 2)
        let track = CAShapeLayer()
        track.frame = bounds
        track.path = CGPath(ellipseIn: box, transform: nil)
        track.fillColor = nil
        track.lineWidth = line
        track.strokeColor = SidebarColors.soft.withAlphaComponent(SidebarMetrics.arcTrackAlpha).cgColor
        let head = CAShapeLayer()
        head.frame = bounds
        let quarter = CGMutablePath()
        // The view is flipped, so is its layer: from 225 to 315 degrees is the top quarter.
        quarter.addArc(center: CGPoint(x: box.midX, y: box.midY), radius: box.width / 2, startAngle: 5 * .pi / 4, endAngle: 7 * .pi / 4, clockwise: false)
        head.path = quarter
        head.fillColor = nil
        head.lineWidth = line
        head.strokeColor = SidebarColors.text.cgColor
        if Motion.moves {
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = -2 * CGFloat.pi
            turn.duration = SidebarMetrics.arcTurn
            turn.repeatCount = .infinity
            head.add(turn, forKey: "turn")
        }
        layer?.addSublayer(track)
        layer?.addSublayer(head)
    }

    override func draw(_ dirtyRect: NSRect) {
        SidebarColors.frame.setFill()
        NSBezierPath(ovalIn: bounds).fill()
        guard let color else { return }
        color.setFill()
        let pad = SidebarMetrics.markPad
        NSBezierPath(ovalIn: bounds.insetBy(dx: pad, dy: pad)).fill()
    }
}

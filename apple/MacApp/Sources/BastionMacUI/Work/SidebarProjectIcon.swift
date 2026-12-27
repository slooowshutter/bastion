import AppKit
import BastionKit

// Part 22, card A2205 (CONTRACTS-22.md 5.2), and card A3202 (CONTRACTS-32.md 6 and 8). A project's icon, as a
// Notion page has one: the project's face, its image or its letter tile (`ProjectFaces`). Card A2207 shows the same
// icon on Home's Overview: `ProjectIconView` with the mark.

/// The colors the Sidebar draws with, by the web's names (v11-sidebar.tsx 55-66), each from the theme in front.
@MainActor
enum SidebarColors {
    static var text: NSColor { Theme.Color.text }
    static var soft: NSColor { Theme.Color.soft }
    /// The web's `--theme-mute` is the theme's soft text (theme-explorer.tsx 323).
    static var mute: NSColor { Theme.Color.soft }
    /// The web's `--theme-faint`: the soft text at 65 percent over the window, the tokens' `faint`.
    static var faint: NSColor { Theme.style.faint.color() }
    static var tint: NSColor { Quiet.on ? Theme.Color.text.withAlphaComponent(QuietWash.hover) : Theme.Color.hoverWash }
    static var press: NSColor { Quiet.on ? Theme.Color.text.withAlphaComponent(QuietWash.selected) : Theme.Color.hover }
    static var line: NSColor { Theme.Color.line }
    /// The panel's color, under the agent's mark.
    static var frame: NSColor { Theme.Color.surface }
    /// The web's one warm object: the agent waits for the owner, and the count of Needs you.
    static var apricot: NSColor { Quiet.on ? Quiet.ask : Theme.Chat.approvalWarm }
    /// Words on the apricot pill: the window's color, as the status bar writes on its colored bar.
    static var onApricot: NSColor { Theme.style.window.color() }
    static var red: NSColor { Theme.Color.del }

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
        if Quiet.on { return Quiet.radius }
        return Theme.style.corner(Theme.style.spec.buttonRadius, height: height)
    }
}

/// A project's icon in its box of 20 (`SidebarMetrics.iconBox`): its face at 16 (`SidebarMetrics.glyph`), centered,
/// with the state of its agent on the lower right corner, as a presence dot sits on an avatar (the web's
/// `ProjectIcon`, 139): nothing when idle, the turning arc while it works, else a dot in apricot (needs the owner),
/// red (error) or the text color (unread). The mark stands past the box, on a disc of the panel's color.
@MainActor
final class ProjectIconView: NSView {
    /// The SF Symbol's size that draws as large as the web's Lucide glyph of 16 (it fills 20 of its 24).
    nonisolated static let point: CGFloat = 13.5

    /// Card A3202 (CONTRACTS-32.md section 8): the face it shows, the project's (`ProjectFaces`). nil: the project
    /// is not known, and the view shows the page glyph in the soft text.
    var face: ProjectFace? { shown }
    var state: AgentDot {
        didSet { if state != oldValue { showMark() } }
    }
    /// The face at init: a new face comes with a new view, as the Sidebar makes its rows again at each render.
    private let shown: ProjectFace?
    private let glyph = NSImageView()
    private(set) var mark: SidebarMarkView?

    /// `projectID` nil: the project is not known.
    /// The quiet design's row of a workspace: the state alone, in the middle, and no face.
    fileprivate let dotOnly: Bool

    init(projectID: String?, state: AgentDot = .idle, dotOnly: Bool = false) {
        shown = ProjectFaces.face(of: projectID)
        self.dotOnly = dotOnly
        self.state = state
        super.init(frame: NSRect(x: 0, y: 0, width: SidebarMetrics.iconBox, height: SidebarMetrics.iconBox))
        wantsLayer = true
        if let shown {
            glyph.image = ProjectIconRender.image(of: shown, side: SidebarMetrics.glyph)
        } else {
            // A workspace whose project the app does not know: a page in the soft text, as the web's `FileText`.
            glyph.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Self.point, weight: .regular))
            glyph.contentTintColor = SidebarColors.soft
        }
        glyph.imageScaling = .scaleNone
        glyph.imageAlignment = .alignCenter
        glyph.isHidden = dotOnly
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
        needsDisplay = true
    }

    /// A workspace with nothing to say keeps a faint dot, so every name starts at the same place.
    override func draw(_ dirtyRect: NSRect) {
        guard dotOnly, state == .idle else { return }
        QuietPaint.dot(SidebarColors.faint.withAlphaComponent(0.5), in: bounds)
    }

    override func layout() {
        super.layout()
        glyph.frame = bounds
        guard let mark else { return }
        let side = mark.side
        if dotOnly {
            mark.frame = NSRect(x: ((bounds.width - side) / 2).rounded(), y: ((bounds.height - side) / 2).rounded(), width: side, height: side)
            return
        }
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
        if Quiet.on { return dot == .working ? nil : Quiet.color(of: dot) }
        return switch dot {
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
        head.strokeColor = (Quiet.on ? Quiet.run : SidebarColors.text).cgColor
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
        if let icon = superview as? ProjectIconView, !icon.dotOnly {
            SidebarColors.frame.setFill()
            NSBezierPath(ovalIn: bounds).fill()
        }
        guard let color else { return }
        color.setFill()
        let pad = SidebarMetrics.markPad
        NSBezierPath(ovalIn: bounds.insetBy(dx: pad, dy: pad)).fill()
    }
}

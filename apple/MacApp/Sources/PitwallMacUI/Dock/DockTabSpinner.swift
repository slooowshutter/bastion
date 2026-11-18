import AppKit
import PitwallKit

// Card A925. The mark of a chat whose agent works, on its tab: the web's
// `Working` (v11-graphite-dock.tsx 277), a ring of `Theme.List.arcLine` in
// `soft` at `arcTrackAlpha` with a quarter in `soft` that turns once in
// `arcTurn`, and stands still when the person asked for less motion. The
// tab bar draws itself; this view lies over the tab, so the arc turns with
// no drawing of the bar.

@MainActor
final class DockTabSpinner: NSView {
    private let track = CAShapeLayer()
    private let head = CAShapeLayer()

    /// The colors of the theme in front.
    var tokens: StyleTokens {
        didSet { if tokens != oldValue { applyColors() } }
    }

    init(tokens: StyleTokens) {
        self.tokens = tokens
        let side = Theme.List.arc
        super.init(frame: CGRect(x: 0, y: 0, width: side, height: side))
        wantsLayer = true
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        let line = Theme.List.arcLine
        let path = CGPath(ellipseIn: bounds.insetBy(dx: line / 2, dy: line / 2), transform: nil)
        for shape in [track, head] {
            shape.frame = bounds
            shape.path = path
            shape.fillColor = nil
            shape.lineWidth = line
            layer?.addSublayer(shape)
        }
        head.strokeStart = 0
        head.strokeEnd = 0.25
        head.lineCap = .round
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = -2 * CGFloat.pi
            turn.duration = Theme.List.arcTurn
            turn.repeatCount = .infinity
            head.add(turn, forKey: "turn")
        }
        applyColors()
        toolTip = AgentDot.working.label
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// The tab takes the clicks: the arc lies over it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func applyColors() {
        let soft = tokens.soft.color()
        track.strokeColor = soft.withAlphaComponent(Theme.List.arcTrackAlpha).cgColor
        head.strokeColor = soft.cgColor
    }

    /// The same arc, still, drawn into `box` of the view that draws now.
    static func drawStill(in box: CGRect, color: NSColor) {
        let line = Theme.List.arcLine
        let ring = NSBezierPath(ovalIn: box.insetBy(dx: line / 2, dy: line / 2))
        ring.lineWidth = line
        color.withAlphaComponent(Theme.List.arcTrackAlpha).setStroke()
        ring.stroke()
        // The quarter at the top, as the web's `border-top` (in a flipped view).
        let quarter = NSBezierPath()
        quarter.appendArc(
            withCenter: CGPoint(x: box.midX, y: box.midY), radius: (box.width - line) / 2, startAngle: 225, endAngle: 315)
        quarter.lineWidth = line
        quarter.lineCapStyle = .round
        color.setStroke()
        quarter.stroke()
    }
}

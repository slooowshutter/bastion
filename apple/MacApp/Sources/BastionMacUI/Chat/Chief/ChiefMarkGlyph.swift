import AppKit
import BastionKit

// Card A3002. Chief's mark in the AppKit views of a chat (the strip, the
// head of a prompt, the level chip and its menu): the cells of `ChiefMark`,
// drawn from its shape for a view that is not SwiftUI (`ChiefMark.pattern`
// and `cellRect`), so it is the one mark of CONTRACTS-30.md 10 and draws
// into a picture with no window. Still: a chat shows no thread at work.

@MainActor
final class ChiefMarkGlyph: NSView {
    /// The squares as outlines: a workspace at "Chief drafts".
    var outlined = false {
        didSet { if outlined != oldValue { needsDisplay = true } }
    }
    /// The color of the squares. `nil`: the accent of the theme in front.
    var color: NSColor? {
        didSet { needsDisplay = true }
    }

    init(side: CGFloat, outlined: Bool = false) {
        self.outlined = outlined
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        identifier = NSUserInterfaceItemIdentifier(ChiefMarkID.mark)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let side = min(bounds.width, bounds.height)
        let ink = color ?? ChiefChatColors.accent
        ink.set()
        for index in ChiefMark.pattern.indices where ChiefMark.pattern[index] {
            let rect = ChiefMark.cellRect(index, side: side).offsetBy(dx: (bounds.width - side) / 2, dy: (bounds.height - side) / 2)
            let radius = rect.width / 4
            if outlined {
                // Inside the cell, as `ChiefMark` draws it.
                let line = max(1, rect.width / 4)
                let path = NSBezierPath(
                    roundedRect: rect.insetBy(dx: line / 2, dy: line / 2), xRadius: max(0, radius - line / 2), yRadius: max(0, radius - line / 2))
                path.lineWidth = line
                path.stroke()
            } else {
                NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            }
        }
    }
}

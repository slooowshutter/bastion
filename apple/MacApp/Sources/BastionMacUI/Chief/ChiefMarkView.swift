import AppKit
import BastionKit

// Part 30, card A3001 (CONTRACTS-30.md section 10). Chief's mark where the
// window draws with AppKit: the Sidebar's row "Chief", the end of a
// workspace's row, the title bar of Chief's place. The shape and the twinkle
// are `ChiefMark`'s own (`cellRect`, `opacity`), so it is the mark of every
// other screen; only the drawing is AppKit's.

/// Chief's mark in the accent of the theme in front, centered in the view.
@MainActor
final class ChiefMarkView: NSView {
    /// A thread works: the cells twinkle, as `ChiefMark` does, while the app moves (`Motion.moves`). A picture (a
    /// window that is not on the screen) shows the moment `ChiefMark.pictureTime`.
    var working = false {
        didSet {
            guard working != oldValue else { return }
            follow()
            needsDisplay = true
        }
    }
    /// The squares drawn as outlines: a workspace at "Chief drafts" (10.2 rule 4).
    var outlined = false {
        didSet { if outlined != oldValue { needsDisplay = true } }
    }
    /// The side of the mark, in points.
    let side: CGFloat
    /// Only touched on the main thread: its view's own.
    nonisolated(unsafe) private var timer: Timer?

    init(side: CGFloat) {
        self.side = side
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    deinit {
        timer?.invalidate()
    }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        follow()
    }

    /// The twinkle is drawn again at `ChiefMark.frame` while it works in a window that is on the screen. The timer
    /// stops once the mark is still, out of its window, or gone.
    private func follow() {
        guard working, window != nil, Motion.moves else { return stop() }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: ChiefMark.frame, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard self.working, self.window != nil else { return self.stop() }
                if self.window?.isVisible == true { self.needsDisplay = true }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// The moment of the twinkle to draw: none while still, the clock on the screen, a pinned one in a picture.
    private var time: TimeInterval? {
        guard working, Motion.moves else { return nil }
        return window?.isVisible == true ? Date().timeIntervalSinceReferenceDate : ChiefMark.pictureTime
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = CGRect(x: ((bounds.width - side) / 2).rounded(), y: ((bounds.height - side) / 2).rounded(), width: side, height: side)
        Self.draw(in: rect, color: Theme.style.accent.color(), outlined: outlined, time: time)
    }

    /// Draws the mark in `rect` (a square, in a flipped view), as `ChiefMark` draws it.
    static func draw(in rect: CGRect, color: NSColor, outlined: Bool = false, time: TimeInterval? = nil) {
        for index in ChiefMark.pattern.indices {
            let opacity = ChiefMark.opacity(cell: index, twinklingAt: time)
            guard opacity > 0 else { continue }
            let cell = ChiefMark.cellRect(index, side: rect.width).offsetBy(dx: rect.minX, dy: rect.minY)
            let radius = cell.width / 4
            color.withAlphaComponent(color.alphaComponent * opacity).set()
            if outlined {
                // The line sits inside the cell, so the mark keeps its size.
                let line = max(1, cell.width / 4)
                let path = NSBezierPath(
                    roundedRect: cell.insetBy(dx: line / 2, dy: line / 2), xRadius: max(0, radius - line / 2), yRadius: max(0, radius - line / 2))
                path.lineWidth = line
                path.stroke()
            } else {
                NSBezierPath(roundedRect: cell, xRadius: radius, yRadius: radius).fill()
            }
        }
    }
}

import AppKit
import PitwallKit

// Card A910. A terminal as a tab of the dock: a real `SwiftTermSurface`, in
// the colors of the theme in front.

/// The view of a terminal's tab: its `SwiftTermSurface`, with design 15's
/// room around the text, on the theme's `frame`. The surface is made once,
/// with the view, and lives as long: a tab behind or in another group keeps
/// it and its screen. It takes its bytes once, when it first has its size,
/// so the text wraps at the width of the tab; each new size of the tab
/// (its group made narrower, a drop into another group) fits it again.
@MainActor
final class DockTerminalView: NSView {
    let surface = SwiftTermSurface(frame: NSRect(origin: .zero, size: Theme.Metric.referenceSize))
    private let style: StyleModel
    /// What the terminal shows, until it has its size.
    private var waiting: Data?

    init(feed bytes: Data, style: StyleModel) {
        self.style = style
        waiting = bytes
        super.init(frame: .zero)
        addSubview(surface)
        applyColors()
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    @objc private func styleChanged(_ note: Notification) {
        applyColors()
    }

    /// The theme's `frame` behind the text, `text` for the text that has no
    /// color of its own, and `accent` for the cursor.
    private func applyColors() {
        let tokens = style.tokens
        surface.setColors(background: tokens.frame.color(), text: tokens.text.color(), cursor: tokens.accent.color())
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        style.tokens.frame.color().setFill()
        bounds.fill()
    }

    override func layout() {
        super.layout()
        place()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        place()
    }

    /// The surface in the tab, inside design 15's paddings of a terminal.
    /// The first time it has room, it fits it and takes its bytes.
    private func place() {
        let room = CGRect(
            x: Theme.Metric.terminalPaddingX, y: Theme.Metric.terminalPaddingTop,
            width: max(0, bounds.width - 2 * Theme.Metric.terminalPaddingX),
            height: max(0, bounds.height - Theme.Metric.terminalPaddingTop - Theme.Metric.terminalPaddingBottom))
        if surface.frame != room { surface.frame = room }
        guard let bytes = waiting, !room.isEmpty else { return }
        waiting = nil
        surface.fit()
        surface.feed(bytes)
    }
}

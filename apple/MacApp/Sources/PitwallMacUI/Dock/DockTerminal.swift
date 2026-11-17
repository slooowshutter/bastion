import AppKit
import PitwallKit

// Card A910. A terminal as a tab of the dock: a real `SwiftTermSurface`, in
// the colors of the theme in front. Card A916: in the web's look
// (`SwiftTermSurface.setLook`, `Theme.Code.Web`), with no room above the
// text, whose top dissolves into the ground.

extension SwiftTermSurface {
    /// Card A916. The web's text of a terminal (`TerminalPanel`, 1190).
    func useTheWebsLook() {
        let look = Theme.Code.Web.self
        setLook(font: Theme.Font.mono(look.terminalSize), lineHeight: look.terminalLineHeight, fade: look.terminalFade)
    }
}

/// The view of a terminal's tab: its `SwiftTermSurface` in the web's look,
/// with the room of `Theme.Metric` around the text, on the theme's `frame`.
/// The surface is made once, with the view, and lives as long: a tab behind
/// or in another group keeps it and its screen. It takes its bytes once,
/// when it first has its size, so the text wraps at the width of the tab;
/// each new size of the tab (its group made narrower, a drop into another
/// group) fits it again.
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
        surface.useTheWebsLook()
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

    /// The surface in the tab, inside the paddings of a terminal (the web's
    /// while the dock's window lives). The first time it has room, it fits
    /// it and takes its bytes.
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

/// Card A911. The view of the tab of one of the app's terminals: the view
/// that the app gives for it (its `SwiftTermSurface`, or the surface under
/// the line of an agent's login), in the web's look, with the room of
/// `Theme.Metric` around the text, on the theme's `frame`. The app makes
/// the surface and feeds it; the tab only holds it, so it keeps its screen
/// when the tab goes behind or moves. Each new size of the tab gives the
/// surface a new frame, and the surface tells the app its new grid.
@MainActor
final class DockSurfaceView: NSView {
    let terminalID: String
    /// The view of the terminal in this tab, once the app gave it.
    private(set) var content: NSView?
    private let style: StyleModel

    init(terminalID: String, style: StyleModel) {
        self.terminalID = terminalID
        self.style = style
        super.init(frame: .zero)
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// The terminal's surface, also inside the view of an agent's login.
    var surface: SwiftTermSurface? {
        content as? SwiftTermSurface ?? (content as? LoginTerminalView)?.terminal as? SwiftTermSurface
    }

    /// Puts the view of the terminal here, in the place of the one before.
    func hold(_ view: NSView?) {
        guard content !== view else { return }
        if content?.superview === self { content?.removeFromSuperview() }
        content = view
        guard let view else { return }
        addSubview(view)
        surface?.useTheWebsLook()
        applyColors()
        place()
    }

    @objc private func styleChanged(_ note: Notification) {
        applyColors()
    }

    /// The colors of the theme, as the terminals of the fixture take them
    /// (`DockTerminalView`).
    private func applyColors() {
        let tokens = style.tokens
        surface?.setColors(background: tokens.frame.color(), text: tokens.text.color(), cursor: tokens.accent.color())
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

    /// The view in the tab, inside the paddings of a terminal.
    private func place() {
        let room = CGRect(
            x: Theme.Metric.terminalPaddingX, y: Theme.Metric.terminalPaddingTop,
            width: max(0, bounds.width - 2 * Theme.Metric.terminalPaddingX),
            height: max(0, bounds.height - Theme.Metric.terminalPaddingTop - Theme.Metric.terminalPaddingBottom))
        if let content, content.frame != room { content.frame = room }
    }
}

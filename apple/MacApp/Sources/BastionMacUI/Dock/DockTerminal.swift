import AppKit
import BastionKit

// Card A910. A terminal as a tab of the dock: a real `SwiftTermSurface`, in
// the colors of the theme in front. Card A916: in the web's look
// (`SwiftTermSurface.setLook`, `Theme.Code`), with no room above the
// text, whose top dissolves into the ground. Card A937: at the font size,
// with the cursor and the Copy on select of the Terminal page
// (`TerminalSettings`), which every terminal of the dock follows at once.

extension SwiftTermSurface {
    /// Card A916. The web's text of a terminal (`TerminalPanel`, 1190), in
    /// the font size, the cursor and the Copy on select of `settings`.
    func useTheWebsLook(_ settings: TerminalSettings = .shared) {
        setLook(font: Theme.Font.mono(settings.fontSize), lineHeight: settings.lineHeight, fade: Theme.Code.terminalFade)
        setCursor(settings.cursor, blinks: settings.blinks)
        copiesOnSelect = settings.copiesOnSelect
    }

    /// Both web layouts put the terminal on the dock frame. Notion uses
    /// the secondary text color for its caret, independent of the theme.
    fileprivate func useDockColors(_ tokens: StyleTokens) {
        let cursor = AppearanceSettings.current.layout == .notion ? tokens.soft : tokens.accent
        useLightPalette(tokens.isLight)
        setColors(background: tokens.frame.color(), text: tokens.text.color(), cursor: cursor.color())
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
    /// Card A937. The settings of the Terminal page that the surface follows. A test gives its own.
    var settings = TerminalSettings.shared {
        didSet {
            guard settings !== oldValue else { return }
            NotificationCenter.default.removeObserver(self, name: TerminalSettings.didChange, object: oldValue)
            follow(settings)
        }
    }

    init(feed bytes: Data, style: StyleModel) {
        self.style = style
        waiting = bytes
        super.init(frame: .zero)
        addSubview(surface)
        follow(settings)
        applyColors()
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: AppearanceSettings.layoutDidChange, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    @objc private func styleChanged(_ note: Notification) {
        applyColors()
    }

    /// Takes the look of `settings` now, and each change of them at once.
    private func follow(_ settings: TerminalSettings) {
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged(_:)), name: TerminalSettings.didChange, object: settings)
        surface.useTheWebsLook(settings)
    }

    @objc private func settingsChanged(_ note: Notification) {
        surface.useTheWebsLook(settings)
    }

    private func applyColors() {
        surface.useDockColors(style.tokens)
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

    /// The surface in the tab, inside the web's room around a terminal
    /// (`Theme.Metric.terminalPadding…`). The first time it has room, it
    /// fits it and takes its bytes.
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
    /// Card A937. The settings of the Terminal page that the surface follows. A test gives its own.
    var settings = TerminalSettings.shared {
        didSet {
            guard settings !== oldValue else { return }
            NotificationCenter.default.removeObserver(self, name: TerminalSettings.didChange, object: oldValue)
            follow(settings)
        }
    }

    init(terminalID: String, style: StyleModel) {
        self.terminalID = terminalID
        self.style = style
        super.init(frame: .zero)
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: AppearanceSettings.layoutDidChange, object: nil)
        follow(settings)
    }

    /// Takes the look of `settings` now, and each change of them at once.
    private func follow(_ settings: TerminalSettings) {
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged(_:)), name: TerminalSettings.didChange, object: settings)
        surface?.useTheWebsLook(settings)
    }

    @objc private func settingsChanged(_ note: Notification) {
        surface?.useTheWebsLook(settings)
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
        surface?.useTheWebsLook(settings)
        applyColors()
        place()
    }

    @objc private func styleChanged(_ note: Notification) {
        applyColors()
    }

    private func applyColors() {
        surface?.useDockColors(style.tokens)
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

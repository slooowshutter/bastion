import AppKit
import PitwallKit
import SwiftTerm

// Card A3. The terminal view: `TerminalSurface` on SwiftTerm.
// CONTRACTS.md sections 6.3 and 12.

/// A terminal view. It draws what it is fed and turns keys into bytes. It
/// knows nothing about a connection.
@MainActor
public final class SwiftTermSurface: NSView, TerminalSurface {
    /// The SwiftTerm view that does the drawing and the parsing. It is the
    /// only subview and fills the bounds.
    private let terminalView: SurfaceTerminalView

    private var inputHandler: (@MainActor (Data) -> Void)?
    private var resizeHandler: (@MainActor (_ cols: Int, _ rows: Int) -> Void)?

    /// The notice "Sized by another device. Click to fit." over the top of
    /// the view. Hidden unless `isYielded`.
    private let banner = TerminalYieldBanner()

    /// True while this surface changes its own grid (`reset`, `takeHostSize`).
    /// SwiftTerm tells the delegate at once, and again later on the main
    /// queue. None of these is a change of the frame, so none reaches
    /// `onResize` (CONTRACTS-7.md 11.4).
    private var applyingOwnGrid = false
    /// The last grid that the owner of the surface knows: told through
    /// `onResize`, or set by the app itself. It drops the late repeat of a
    /// size that SwiftTerm tells twice.
    private var knownGrid: TerminalSizeRule.Size?
    /// True when the grid is the one that the frame fits. False after
    /// `reset` and `takeHostSize`, until `fit` or a change of the frame.
    private var gridFitsFrame = true
    /// True while the terminal view has the exact size of the host's grid and
    /// does not fill the surface.
    private var showsHostGrid = false
    /// What one cell and the scroller measure, found once by `measure`.
    private var metrics: CellMetrics?

    /// An empty terminal with the colors and the font of `Theme`, and a
    /// scrollback of `Limits.clientScrollbackLines` lines. Its size in cells
    /// is what `frame` can show. The scrollback limit holds after every
    /// `reset` too.
    public override init(frame: NSRect) {
        terminalView = SurfaceTerminalView(
            frame: NSRect(origin: .zero, size: frame.size),
            font: Theme.Font.mono(Theme.Metric.terminalFontSize))
        super.init(frame: frame)
        terminalView.frame = bounds
        terminalView.autoresizingMask = [.width, .height]
        terminalView.terminalDelegate = self
        terminalView.nativeBackgroundColor = Theme.Color.bg
        terminalView.nativeForegroundColor = Theme.Color.text
        // SwiftTerm's Core Graphics path leaves the default background to the
        // view's layer, and a bitmap capture does not compose a layer, so a
        // screenshot of the sheet would be transparent. An opaque background
        // that is a hair under 1 makes SwiftTerm paint that background itself
        // (see `translucentCellBackgrounds`), and the surface still fills the
        // sheet behind it. The pixels of the capture are opaque.
        terminalView.translucentCellBackgrounds = true
        terminalView.backgroundOpacity = 0.999
        terminalView.changeScrollback(Limits.clientScrollbackLines)
        addSubview(terminalView)
        terminalView.onOwnerUsed = { [weak self] in self?.onOwnerUsed?() }
        banner.onClick = { [weak self] in self?.onOwnerUsed?() }
        addSubview(banner)
        knownGrid = TerminalSizeRule.Size(cols: cols, rows: rows)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("SwiftTermSurface is made in code")
    }

    // `TerminalView.keyDown` is `public`, not `open`, so a subclass outside
    // SwiftTerm cannot override it. The library's own note points at an event
    // monitor ahead of the view for a rebound chord like Shift+Return.
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            removeKeyMonitor()
        } else {
            installKeyMonitor()
        }
    }

    public var cols: Int { terminalView.terminalDimensions.cols }
    public var rows: Int { terminalView.terminalDimensions.rows }

    /// Card A910. The colors of a theme of the dock: the default background
    /// and text, and the cursor. The 16 colors of the terminal's palette,
    /// and the colors that the program writes, stay. Design 15 never calls
    /// it: its terminals keep the colors of `init`.
    public func setColors(background: NSColor, text: NSColor, cursor: NSColor) {
        // The opacity rides on the alpha of the background (see `init`).
        let opacity = terminalView.backgroundOpacity
        terminalView.nativeBackgroundColor = background
        terminalView.backgroundOpacity = opacity
        terminalView.nativeForegroundColor = text
        terminalView.caretColor = cursor
        refreshTerminalSnapshot()
        needsDisplay = true
        terminalView.needsDisplay = true
    }

    // The terminal fills its own default background (see `init`), but a
    // bitmap capture composites no layer, so the sheet paints its own black
    // first and the terminal's text sits on top of it.
    public override func draw(_ dirtyRect: NSRect) {
        // Showing the size of another device: the grid is a black sheet with
        // an edge, on a back one step lighter, so its size can be seen.
        (showsHostGrid ? Theme.Color.surface : Theme.Color.bg).setFill()
        bounds.fill()
        if showsHostGrid {
            let sheet = terminalView.frame
            Theme.Color.bg.setFill()
            sheet.fill()
            Theme.Color.lineStrong.setFill()
            NSRect(x: sheet.maxX, y: sheet.minY - 1, width: 1, height: sheet.height + 1).fill()
            NSRect(x: sheet.minX, y: sheet.minY - 1, width: sheet.width, height: 1).fill()
        }
        super.draw(dirtyRect)
    }

    public func reset(cols: Int, rows: Int) {
        // Exactly the size of the host first, whatever the frame of this view
        // is. A resize before the reset keeps the old grid from spilling into
        // the new scrollback when the buffer is rebuilt.
        terminalView.changeScrollback(Limits.clientScrollbackLines)
        applyingOwnGrid = true
        defer { endOwnGrid() }
        fillFrame()
        terminalView.resize(cols: cols, rows: rows)
        // Back to the start state: normal screen, empty scrollback, modes off.
        terminalView.resetToInitialState()
        // RIS rebuilds the normal buffer from `options.scrollback`. The rebuilt
        // buffer inherits the cursor of the screen that was left, so put the
        // cursor at the top of the new, empty screen.
        terminalView.feed(text: "\u{1b}[H")
        // RIS rebuilds the buffer from `options.scrollback`.
        terminalView.changeScrollback(Limits.clientScrollbackLines)
        refreshTerminalSnapshot()
    }

    public func fit() {
        // Re-run the same measurement SwiftTerm does when the frame changes.
        if showsHostGrid {
            fillFrame()
        } else {
            terminalView.setFrameSize(terminalView.frame.size)
        }
        gridFitsFrame = true
    }

    /// Called when the owner uses this terminal: a click into the view or on
    /// the banner, a key typed into it, a paste. The app answers with
    /// `TerminalSizeRule.ownerUsed()` and sends the size that comes back
    /// (CONTRACTS-7.md 11.4). It is called before the key reaches `onInput`.
    public var onOwnerUsed: (@MainActor () -> Void)?

    /// True while the terminal keeps the size of another device: the banner
    /// shows. The app sets it from `TerminalSizeRule.yielded` after each
    /// answer of the rule. It changes nothing but the banner.
    public var isYielded = false {
        didSet {
            guard isYielded != oldValue else { return }
            banner.isHidden = !isYielded
            needsLayout = true
            placeHostGrid()
        }
    }

    /// The size in cells that the frame of this view fits, also while the
    /// view shows another size. This is `fitted` of `TerminalSizeRule`.
    public var fittedSize: TerminalSizeRule.Size {
        if gridFitsFrame { return TerminalSizeRule.Size(cols: cols, rows: rows) }
        guard let metrics = measure() else { return TerminalSizeRule.Size(cols: cols, rows: rows) }
        return TerminalSizeRule.Size(
            cols: Int((bounds.width - metrics.scroller) / metrics.cell.width),
            rows: Int(bounds.height / metrics.cell.height))
    }

    /// Shows the terminal at the size of the host, for a `terminal_upserted`
    /// that the rule answers with true. The view gets exactly that grid, at
    /// the top left, and the rest of the area stays the background. The
    /// content and the modes of the program stay as they are, and `onResize`
    /// is not called: this is not a change of the frame.
    public func takeHostSize(cols: Int, rows: Int) {
        guard cols != self.cols || rows != self.rows || !showsHostGrid else { return }
        guard let metrics = measure() else { return }
        applyingOwnGrid = true
        defer { endOwnGrid() }
        showsHostGrid = true
        terminalView.autoresizingMask = []
        // A little over the exact size, so rounding down never loses a cell.
        let width = metrics.cell.width * (CGFloat(cols) + 0.01) + metrics.scroller
        let height = metrics.cell.height * (CGFloat(rows) + 0.01)
        terminalView.frame = NSRect(x: 0, y: bounds.height - height, width: width, height: height)
        placeHostGrid()
    }

    /// Puts the host's grid at the top left, under the banner while it
    /// shows. A grid taller than that room moves up just enough that the
    /// row of the cursor is in view, below the banner: the rows above it
    /// go under the banner and off the top, as under the phone's bars.
    private func placeHostGrid() {
        guard showsHostGrid, let metrics = measure() else { return }
        let room = bounds.height - (isYielded ? TerminalYieldBanner.height + 2 * TerminalYieldBanner.inset : 0)
        let cursorRow = CGFloat(terminalView.terminalStateSnapshot().cursor.row)
        let top = max(room, (cursorRow + 1) * metrics.cell.height)
        let origin = NSPoint(x: 0, y: top - terminalView.frame.height)
        guard terminalView.frame.origin != origin else { return }
        applyingOwnGrid = true
        terminalView.setFrameOrigin(origin)
        applyingOwnGrid = false
        needsDisplay = true
    }

    /// The terminal view fills the surface again, as it does when it is not
    /// showing the size of another device.
    private func fillFrame() {
        guard showsHostGrid else { return }
        showsHostGrid = false
        terminalView.autoresizingMask = [.width, .height]
        terminalView.frame = bounds
    }

    /// Ends a change of the grid that the app made: the grid it has now is
    /// the one that the owner knows.
    private func endOwnGrid() {
        applyingOwnGrid = false
        gridFitsFrame = false
        knownGrid = TerminalSizeRule.Size(cols: cols, rows: rows)
    }

    private struct CellMetrics {
        var cell: NSSize
        var scroller: CGFloat
    }

    /// One cell and the scroller, in points. SwiftTerm gives only the size
    /// of a whole grid, so a view that is never shown and never fed gives
    /// two of them. Its own resize never touches the real terminal.
    private func measure() -> CellMetrics? {
        if let metrics { return metrics }
        let probe = SurfaceTerminalView(
            frame: NSRect(origin: .zero, size: bounds.size),
            font: Theme.Font.mono(Theme.Metric.terminalFontSize))
        probe.resize(cols: 10, rows: 10)
        let small = probe.getOptimalFrameSize()
        probe.resize(cols: 20, rows: 20)
        let large = probe.getOptimalFrameSize()
        let cell = NSSize(width: (large.width - small.width) / 10, height: (large.height - small.height) / 10)
        guard cell.width > 0, cell.height > 0 else { return nil }
        let measured = CellMetrics(cell: cell, scroller: small.width - cell.width * 10)
        metrics = measured
        return measured
    }

    public override func setFrameSize(_ newSize: NSSize) {
        // AppKit sets the same size again in many passes of layout.
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        layoutBanner()
        guard changed else { return }
        // The owner changed the frame: the view fills it again and the grid
        // is the one the frame fits. That is a real change of the frame, so
        // it is reported, also when the grid is the one that it shows.
        guard showsHostGrid else { return }
        let before = knownGrid
        fillFrame()
        gridFitsFrame = true
        if knownGrid == before { reportGrid(cols: cols, rows: rows) }
    }

    private func layoutBanner() {
        let size = TerminalYieldBanner.fittingSize
        let width = min(size.width, max(0, bounds.width - 16))
        banner.frame = NSRect(
            x: ((bounds.width - width) / 2).rounded(), y: bounds.height - TerminalYieldBanner.inset - size.height,
            width: width, height: size.height)
    }

    /// Tells the owner a grid that the frame gave the view.
    private func reportGrid(cols: Int, rows: Int) {
        knownGrid = TerminalSizeRule.Size(cols: cols, rows: rows)
        resizeHandler?(cols, rows)
    }

    // A click on the area around a terminal that shows the size of another
    // device is a click into the terminal for the owner.
    public override func mouseDown(with event: NSEvent) {
        onOwnerUsed?()
    }

    public func feed(_ bytes: Data) {
        // A NUL draws nothing and moves nothing.
        let cleaned = bytes.contains(0) ? bytes.filter { $0 != 0 } : bytes
        terminalView.feed(byteArray: ArraySlice(cleaned))
        refreshTerminalSnapshot()
        // The cursor may have moved off the rows in view.
        placeHostGrid()
        terminalView.needsDisplay = true
    }

    /// Brings the terminal view's drawing snapshot up to date with the bytes
    /// just parsed.
    ///
    /// SwiftTerm 1.99.3 draws from a snapshot that only a frame tick refreshes,
    /// and a frame tick waits for a display link. A surface that is not on
    /// screen has no display link, so a `screenLines()` or a screenshot taken
    /// right after `feed` would see the frame before it. Assigning the BiDi
    /// policy runs the same snapshot refresh synchronously, with no resize and
    /// no change to the terminal.
    private func refreshTerminalSnapshot() {
        terminalView.bidiHostPolicy = terminalView.bidiHostPolicy
    }

    public var onInput: (@MainActor (Data) -> Void)? {
        get { inputHandler }
        set { inputHandler = newValue }
    }

    public var onResize: (@MainActor (_ cols: Int, _ rows: Int) -> Void)? {
        get { resizeHandler }
        set { resizeHandler = newValue }
    }

    public func selectedText() -> String? {
        terminalView.getSelection()
    }

    public func screenLines() -> [String] {
        terminalView.terminalStateSnapshot().visibleRows.map(\.text)
    }

    public var scrollbackLineCount: Int {
        guard let snapshot = terminalView.terminalContentSnapshot(
            region: .all, buffer: .active) else { return 0 }
        // Everything retained, minus the screen, is what sits above it.
        return max(0, snapshot.rows.count - snapshot.dimensions.rows)
    }

    /// Selects everything, scrollback included.
    public func selectAll() {
        terminalView.selectAll()
    }

    /// Copies the selection to the pasteboard. Returns false with no
    /// selection.
    @discardableResult
    public func copySelection(to pasteboard: NSPasteboard = .general) -> Bool {
        guard let text = selectedText() else { return false }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        return true
    }

    /// Sends `text` as input, as a paste: inside the bracketed paste marks
    /// when the program asked for them, plain when not.
    public func paste(_ text: String) {
        onOwnerUsed?()
        let bracketed = terminalView.terminalStateSnapshot().bracketedPasteMode
        var out = Data()
        if bracketed { out.append(contentsOf: Self.bracketedPasteStart) }
        out.append(contentsOf: text.utf8)
        if bracketed { out.append(contentsOf: Self.bracketedPasteEnd) }
        inputHandler?(out)
    }

    /// What a key gives as input, or `nil` when the terminal view handles
    /// the key itself. Part 1 has one case: Return with Shift or Option gives
    /// `SpecialKeys.shiftEnter`.
    public static func specialInput(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Data? {
        guard keyCode == returnKeyCode || keyCode == keypadEnterKeyCode else { return nil }
        let flags = modifiers.intersection([.shift, .option, .command, .control])
        guard !flags.contains(.command), !flags.contains(.control) else { return nil }
        guard flags.contains(.shift) || flags.contains(.option) else { return nil }
        return SpecialKeys.shiftEnter
    }

    /// Called by the key monitor when a key is one this surface handles
    /// itself.
    fileprivate func emitSpecialInput(_ bytes: Data) {
        inputHandler?(bytes)
    }

    private var keyMonitor: Any?

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated { self?.handleKeyDown(event) ?? false }
            return consumed ? nil : event
        }
    }

    /// What the key monitor does with a key: the owner used the terminal
    /// (a key with Command is a menu shortcut and does not count, except
    /// Command+V, a paste), and a key that this surface handles itself is
    /// consumed. True: the key is consumed.
    func handleKeyDown(_ event: NSEvent) -> Bool {
        guard event.window === terminalView.window,
              terminalView.window?.firstResponder === terminalView
        else { return false }
        if !event.modifierFlags.contains(.command) || event.keyCode == Self.vKeyCode {
            onOwnerUsed?()
        }
        guard let bytes = SwiftTermSurface.specialInput(
            keyCode: event.keyCode, modifiers: event.modifierFlags)
        else { return false }
        emitSpecialInput(bytes)
        return true
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private static let bracketedPasteStart: [UInt8] = [0x1b, 0x5b, 0x32, 0x30, 0x30, 0x7e]
    private static let bracketedPasteEnd: [UInt8] = [0x1b, 0x5b, 0x32, 0x30, 0x31, 0x7e]
    private static let returnKeyCode: UInt16 = 36
    private static let vKeyCode: UInt16 = 9
    private static let keypadEnterKeyCode: UInt16 = 76
}

extension SwiftTermSurface: TerminalViewDelegate {
    public func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        // SwiftTerm tells a change twice, the second time later and with the
        // size of its moment. Only the size that the grid has now and that
        // the owner does not know yet is news.
        guard !applyingOwnGrid, newCols == cols, newRows == rows,
              knownGrid != TerminalSizeRule.Size(cols: newCols, rows: newRows)
        else { return }
        gridFitsFrame = true
        reportGrid(cols: newCols, rows: newRows)
    }

    public func send(source: TerminalView, data: ArraySlice<UInt8>) {
        inputHandler?(Data(data))
    }

    public func setTerminalTitle(source: TerminalView, title: String) {}

    public func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    public func scrolled(source: TerminalView, position: Double) {}

    public func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

/// The SwiftTerm view under a `SwiftTermSurface`. It exists to keep an
/// answer to a terminal query away from the frame: the host gives the answer,
/// not the view.
///
/// SwiftTerm hands the terminal's own output to `TerminalView.send(source:
/// Terminal:data:)`, and the view forwards it to the delegate on the main
/// queue later. Keys go the other way, through `send(data:)`, so dropping the
/// terminal's send here keeps the answer from ever reaching `onInput`. A flag
/// set only while `feed` runs would not catch it: the hop is asynchronous.
@MainActor
private final class SurfaceTerminalView: TerminalView {
    /// A click into the terminal. The owner of the view hears it before the
    /// terminal does.
    var onOwnerUsed: (@MainActor () -> Void)?

    override func mouseDown(with event: NSEvent) {
        onOwnerUsed?()
        super.mouseDown(with: event)
    }

    nonisolated override func send(source: Terminal, data: ArraySlice<UInt8>) {
        // A terminal query is answered by the host. The surface never sends
        // these bytes back, so drop them here, before they reach the owner.
    }
}

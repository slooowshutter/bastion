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

    // The terminal fills its own default background (see `init`), but a
    // bitmap capture composites no layer, so the sheet paints its own black
    // first and the terminal's text sits on top of it.
    public override func draw(_ dirtyRect: NSRect) {
        Theme.Color.bg.setFill()
        bounds.fill()
        super.draw(dirtyRect)
    }

    public func reset(cols: Int, rows: Int) {
        // Exactly the size of the host first, whatever the frame of this view
        // is. A resize before the reset keeps the old grid from spilling into
        // the new scrollback when the buffer is rebuilt.
        terminalView.changeScrollback(Limits.clientScrollbackLines)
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
        terminalView.setFrameSize(terminalView.frame.size)
    }

    public func feed(_ bytes: Data) {
        // A NUL draws nothing and moves nothing.
        let cleaned = bytes.contains(0) ? bytes.filter { $0 != 0 } : bytes
        terminalView.feed(byteArray: ArraySlice(cleaned))
        refreshTerminalSnapshot()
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
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self,
                      event.window === self.terminalView.window,
                      self.terminalView.window?.firstResponder === self.terminalView,
                      let bytes = SwiftTermSurface.specialInput(
                          keyCode: event.keyCode, modifiers: event.modifierFlags)
                else { return false }
                self.emitSpecialInput(bytes)
                return true
            }
            return consumed ? nil : event
        }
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
    private static let keypadEnterKeyCode: UInt16 = 76
}

extension SwiftTermSurface: TerminalViewDelegate {
    public func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        resizeHandler?(newCols, newRows)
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
    nonisolated override func send(source: Terminal, data: ArraySlice<UInt8>) {
        // A terminal query is answered by the host. The surface never sends
        // these bytes back, so drop them here, before they reach the owner.
    }
}

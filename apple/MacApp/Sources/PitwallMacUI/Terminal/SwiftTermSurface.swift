import AppKit
import PitwallKit

// Card A3. The terminal view: `TerminalSurface` on SwiftTerm.
// CONTRACTS.md sections 6.3 and 12.

/// A terminal view. It draws what it is fed and turns keys into bytes. It
/// knows nothing about a connection.
@MainActor
public final class SwiftTermSurface: NSView, TerminalSurface {
    /// An empty terminal with the colors and the font of `Theme`, and a
    /// scrollback of `Limits.clientScrollbackLines` lines. Its size in cells
    /// is what `frame` can show. The scrollback limit holds after every
    /// `reset` too.
    public override init(frame: NSRect) {
        notBuilt("A3")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("SwiftTermSurface is made in code")
    }

    public var cols: Int { notBuilt("A3") }
    public var rows: Int { notBuilt("A3") }

    public func reset(cols: Int, rows: Int) {
        notBuilt("A3")
    }

    public func fit() {
        notBuilt("A3")
    }

    public func feed(_ bytes: Data) {
        notBuilt("A3")
    }

    public var onInput: (@MainActor (Data) -> Void)? {
        get { notBuilt("A3") }
        set { notBuilt("A3") }
    }

    public var onResize: (@MainActor (_ cols: Int, _ rows: Int) -> Void)? {
        get { notBuilt("A3") }
        set { notBuilt("A3") }
    }

    public func selectedText() -> String? {
        notBuilt("A3")
    }

    public func screenLines() -> [String] {
        notBuilt("A3")
    }

    public var scrollbackLineCount: Int { notBuilt("A3") }

    /// Selects everything, scrollback included.
    public func selectAll() {
        notBuilt("A3")
    }

    /// Copies the selection to the pasteboard. Returns false with no
    /// selection.
    @discardableResult
    public func copySelection(to pasteboard: NSPasteboard = .general) -> Bool {
        notBuilt("A3")
    }

    /// Sends `text` as input, as a paste: inside the bracketed paste marks
    /// when the program asked for them, plain when not.
    public func paste(_ text: String) {
        notBuilt("A3")
    }

    /// What a key gives as input, or `nil` when the terminal view handles
    /// the key itself. Part 1 has one case: Return with Shift or Option gives
    /// `SpecialKeys.shiftEnter`.
    public static func specialInput(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Data? {
        notBuilt("A3")
    }
}

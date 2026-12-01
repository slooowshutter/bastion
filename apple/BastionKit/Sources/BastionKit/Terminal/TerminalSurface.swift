import Foundation

/// A view that draws a terminal. The app talks to this protocol only, so the
/// library behind it can change (ARCHITECTURE.md section 6, "Parts").
/// The SwiftTerm version is `SwiftTermSurface` in MacApp (card A3).
@MainActor
public protocol TerminalSurface: AnyObject {
    /// The size in cells.
    var cols: Int { get }
    var rows: Int { get }

    /// Puts the terminal in its start state with this size: an empty screen,
    /// an empty scrollback, every mode off. The step before a snapshot
    /// (CONTRACTS.md section 6.3).
    func reset(cols: Int, rows: Int)

    /// Sets the size in cells to what the frame of the view can show with
    /// its font. When that changes the size, `onResize` is called. The step
    /// after a snapshot: `reset` gave the view the size of the host, the
    /// snapshot was fed at that size, and now the view takes its own size
    /// back and the app tells the host (CONTRACTS.md section 6.3).
    func fit()

    /// Draws output bytes: a part of a snapshot, or bytes of the log.
    func feed(_ bytes: Data)

    /// Keys and paste of the person, as the bytes for the process. The
    /// surface never calls it for an answer to a terminal query.
    var onInput: (@MainActor (Data) -> Void)? { get set }

    /// The view changed its size in cells.
    var onResize: (@MainActor (_ cols: Int, _ rows: Int) -> Void)? { get set }

    /// The selected text, or `nil` with no selection.
    func selectedText() -> String?

    /// The text of the screen, one string for each row, with no colors. For
    /// tests and for copy.
    func screenLines() -> [String]

    /// The number of lines above the screen that the view holds.
    var scrollbackLineCount: Int { get }
}

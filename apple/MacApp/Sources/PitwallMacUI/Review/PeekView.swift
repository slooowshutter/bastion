import AppKit
import PitwallKit

// Card A25b. The peek: a file that opens as a window over the chat, to
// read it without leaving the chat. Every size, font and color is in
// `Theme.Review`, `Theme.Code` and `Theme.Color`. The code is a `CodeView`
// (card A26b) that cannot be edited. Design 15, lines 538 to 606.

/// What the peek shows. Its owner (card A35) makes it from `read_file`.
public struct PeekModel: Equatable, Sendable {
    /// The path of the file that shows, relative to the workspace.
    public var path = ""
    /// The files of the row of tabs, in the order in which they were
    /// opened. It holds `path`.
    public var openPaths: [String] = []
    /// The text of the file.
    public var text = ""
    /// A line to jump to (from 1), for a click on a line of a diff. `nil`:
    /// the view stays where it is.
    public var line: Int?
    /// The back button is on.
    public var canGoBack = false
    /// A small text in the foot: "Loading…", why the file is read-only, or
    /// why it could not be read. Empty: none.
    public var status = ""
    /// The status is in `del` (the file could not be read), not in `mute`.
    public var statusIsError = false
    /// The machine of the workspace, for the foot. Empty: that part is
    /// not shown.
    public var hostName = ""
    /// "#rrggbb", the color of the machine. Any other text: `Theme.Color.mute`.
    public var hostColorHex = ""

    public init() {}

    /// The language of the colors and of the foot: `CodeLanguage.of(path:)`.
    public var language: CodeLanguage? { CodeLanguage.of(path: path) }
}

/// What the owner did in the peek.
public enum PeekAction: Equatable, Sendable {
    /// The back button: the file that showed before.
    case back
    /// "Open full": the owner of the view shows the file in the editor.
    case openFull
    /// The close button, a click beside the peek, and Escape.
    case close
    /// A click on a tab: its path.
    case selectTab(String)
    /// The "x" of a tab: its path.
    case closeTab(String)
}

/// The identifiers of the views of the peek.
public enum PeekID {
    /// The dark layer over the chat. It is a button.
    public static let scrim = "peek.scrim"
    /// The window of the peek.
    public static let panel = "peek.panel"
    public static let back = "peek.back"
    /// The label of the path.
    public static let path = "peek.path"
    public static let openFull = "peek.openFull"
    public static let close = "peek.close"
    /// A tab of an open file and its "x", by the path.
    public static func tab(_ path: String) -> String { "peek.tab.\(path)" }
    public static func tabClose(_ path: String) -> String { "peek.tabClose.\(path)" }
    /// The `CodeView`.
    public static let code = "peek.code"
    /// The labels of the foot.
    public static let language = "peek.language"
    public static let status = "peek.status"
    public static let host = "peek.host"
}

/// The peek. The view covers the whole middle pane: its owner gives it the
/// frame of the pane.
///
/// The view is "dumb": a click sends an action through `onAction` and
/// changes nothing. Every button is an `NSControl`: `performClick(nil)`
/// clicks it, and `isEnabled` says if it can be clicked. The view lays out
/// with no window on the screen. A label of one line is as wide as its
/// `fittingSize`, or it cuts its text with "…".
///
/// **The scrim** (`PeekID.scrim`) fills the view with `peekScrim`. It is a
/// button with no title and no border: a click on it sends `.close`.
///
/// **The panel** (`PeekID.panel`) is in the middle of the view:
/// `peekWidthShare` of its width and `peekHeightShare` of its height
/// (rounded to whole points), `surface` behind, corners of `peekRadius`, a
/// border of 1 in `lineStrong`, and what is inside is cut at the corners.
/// A click on the panel is no click on the scrim. From the top:
///
/// 1. **The head**, `peekHeadHeight` high, with a line of 1 in `line`
///    under it. From the left, `peekHeadPaddingLeft` from the edge and
///    `peekHeadGap` apart, each centered in the height:
///    - the back button (`PeekID.back`): the SF Symbol `arrow.left` of
///      `peekIcon` in `soft`, with `peekIconPadding` around it. It sends
///      `.back`. With `canGoBack` false it is not enabled and drawn at
///      `peekOffOpacity`;
///    - the icon of the file, `peekIcon` wide, in `soft`: the SF Symbol
///      `doc.text` when the path ends in ".md", `curlybraces` when it ends
///      in ".json", else `doc`;
///    - the path (`PeekID.path`), one label in
///      `Theme.Font.mono(peekPathSize)`: the folder with its "/" in
///      `mute`, then the name (after the last "/") in `text`. A path that
///      is too long is cut at its start (`.byTruncatingHead`): the name
///      always shows.
///
///    From the right, `peekHeadPaddingRight` from the edge:
///    - the close button (`PeekID.close`): `peekButtonHeight` high, with
///      `peekButtonPaddingX` at each side, a key cap "esc" (the look of
///      `Theme.Chat.keyCap…`), `peekButtonGap`, and the SF Symbol `xmark`
///      of `peekIcon` in `soft`. It sends `.close`;
///    - `peekButtonsGap`;
///    - "Open full" (`PeekID.openFull`): `peekButtonHeight` high, with
///      `peekButtonPaddingX` at each side, the SF Symbol
///      `arrow.up.left.and.arrow.down.right` of `peekButtonIcon`,
///      `peekButtonGap`, and the title "Open full" in
///      `Theme.Font.ui(peekButtonSize)`, both in `soft`. It sends `.openFull`.
///
///    The three buttons have corners of 6 and `hoverWash` behind them
///    while the pointer is over them. The path ends `peekHeadGap` before
///    "Open full".
/// 2. **The tabs**, `peekTabsHeight` high, with a line of 1 in `line`
///    under them: one tab for each path of `openPaths`, from
///    `peekTabsPaddingX`, `peekTabGap` apart, centered in the height. A
///    tab (`PeekID.tab(path)`) is `peekTabHeight` high with corners of
///    `peekTabRadius`: `peekTabPaddingLeft`, the name of the file (after
///    the last "/") in `Theme.Font.mono(peekTabSize)`, `peekTabInnerGap`,
///    a button (`PeekID.tabClose(path)`) with the SF Symbol `xmark` of
///    `peekTabClose`, and `peekTabPaddingRight`. The tab of `model.path`
///    has `hover` behind it and is in `text`; the others have nothing
///    behind them and are in `mute`. The tab is a button (an
///    `NSControl`), and its "x" is a button of its own that lies over it:
///    a click on the tab sends `.selectTab(path)`, a click on the "x"
///    sends `.closeTab(path)` and nothing else. Tabs that do
///    not fit scroll sideways, with no scroller shown.
/// 3. **The code**: a `CodeView` with the identifier `PeekID.code`, from
///    the tabs down to the foot, over the whole width, with `isEditable`
///    false, the text `model.text` and the language `model.language`.
/// 4. **The foot**, `peekFootHeight` high, with a line of 1 in `line`
///    above it, its text in `Theme.Font.ui(peekFootSize)`. From the left,
///    `peekFootPaddingX` from the edge and `peekFootGap` apart: the name
///    of the language (`PeekID.language`: `language.name`, or "Plain text"
///    with no language) in `mute`; and, when `status` is not empty, the
///    status (`PeekID.status`) in `mute`, or in `del` with
///    `statusIsError`, cut with "…". At the right, `peekFootPaddingX` from
///    the edge, when `hostName` is not empty: a round dot of `peekFootDot`
///    in the color of the machine, `peekFootDotGap`, and the name of the
///    machine (`PeekID.host`) in `mute`.
@MainActor
public final class PeekView: NSView {
    /// What the view shows. A new value never sends an action.
    ///
    /// The code view gets a new text only when `path` or `text` changed.
    /// The view jumps to `line` (`CodeView.show(line:flash:)` with a
    /// flash) when the new value has a line and its `path`, `text` or
    /// `line` differs from the value before: the same model given twice
    /// does not take the owner back to the line.
    public var model: PeekModel {
        get { notBuilt("A25b") }
        set { notBuilt("A25b") }
    }

    public var onAction: (@MainActor (PeekAction) -> Void)?

    /// A `line` of the first model is shown from the start.
    public init(model: PeekModel) {
        notBuilt("A25b")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("PeekView is made in code")
    }

    /// A key while the peek is open. The owner of the view passes the key
    /// events of the window to it first. Escape (the key code 53): when a
    /// bar of the code view is open (find, go to line), the code view
    /// takes it (`CodeView.handleKey`) and the bar closes; else `.close`
    /// is sent. True in both cases. Every other key goes to
    /// `CodeView.handleKey`, and its answer is the answer (so cmd-F and
    /// cmd-L work in the peek).
    public func handleKey(_ event: NSEvent) -> Bool {
        notBuilt("A25b")
    }
}

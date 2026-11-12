import AppKit
import PitwallKit

// Card A19. The list of a chat: one table row for each `ChatRow`, in the
// look of design 15. Every size, font and color is in `Theme.Chat` and
// `Theme.Color`. The method is the one of candidate A of test D2
// (`tests/chatlist/Sources/CandidateA/`).

/// What the owner did in the list. The list changes nothing by itself: its
/// owner (card A23) acts and gives the list its new values.
public enum ChatListAction: Equatable, Sendable {
    /// The top row is on the screen and the chat has older events.
    case loadOlder
    /// A click on a link. The owner opens it with `NSWorkspace`.
    case openLink(URL)
    /// Open or close a part. The text is a key of `expanded`: the owner
    /// adds it to the set when it is not in it, and removes it else.
    case toggle(String)
    /// "Restore to here" of a message of the owner.
    case restore(n: UInt32)
    /// "Allow" or "Deny" of an approval card.
    case answer(requestID: String, allow: Bool)
}

/// The identifiers of the views of the list: `view.identifier?.rawValue`.
public enum ChatListID {
    /// The `NSTableView`.
    public static let table = "chat.table"
    /// The text of an empty chat.
    public static let empty = "chat.empty"
    /// The cell view of a row (`ChatRow.id`): what the table shows for it.
    public static func row(_ id: String) -> String { "chat.row.\(id)" }
    /// "Restore to here" of a `.user` row.
    public static func restore(_ id: String) -> String { "chat.restore.\(id)" }
    /// "Copy" of a `.text` row with a code block.
    public static func copy(_ id: String) -> String { "chat.copy.\(id)" }
}

/// What one `applyPending` did to the table, as the IDs of the rows.
public struct ChatListChange: Equatable, Sendable {
    /// Rows that the table did not have. The first time: every row.
    public var inserted: [String] = []
    /// Rows that the table had and that are gone.
    public var removed: [String] = []
    /// Rows that stayed and were drawn again: their value changed, or a key
    /// of `expanded` or `host` changed for them.
    public var reloaded: [String] = []

    public init(inserted: [String] = [], removed: [String] = [], reloaded: [String] = []) {
        self.inserted = inserted
        self.removed = removed
        self.reloaded = reloaded
    }
}

/// The list of a chat.
///
/// **The parts.** The view is filled by an `NSScrollView` with `Theme.Color.bg`
/// behind, no border, a vertical scroller of the overlay style that hides
/// by itself, and no horizontal one. Its document is `tableView`: view
/// based, one column as wide as the view, no header, no selection, no grid,
/// `intercellSpacing` zero, `usesAutomaticRowHeights` false, the identifier
/// `ChatListID.table`. The content insets of the scroll view are
/// `Theme.Chat.topPadding` at the top and `Theme.Chat.bottomPadding` at the
/// bottom, set by hand. The view lays out with no window on the screen.
///
/// **The column.** The content of every row is in one column in the middle
/// of the view: `min(Theme.Chat.columnWidth, width of the view)` wide, with
/// `Theme.Chat.sidePadding` inside it at each side. So at 1512 points the
/// content starts at x 432 and is 648 wide. Nothing is drawn outside it.
///
/// **A table row** is one `ChatRow`. Its cell view has the identifier
/// `ChatListID.row(row.id)`. Its height is the gap above it plus the height
/// of its content, and the content is at the bottom of the row. The gap of
/// `row.gapAbove`: `.none` 0, `.message` `gapMessage`, `.block` `gapBlock`,
/// `.paragraph` `gapParagraph`, `.listItem` `gapListItem`.
///
/// **Heights** are cached by row ID, width and the value of the row. Only
/// the rows on the screen are measured. A row that was never on the screen
/// has an estimated height. A new width measures the rows on the screen
/// again.
///
/// **Text.** Every text of the chat can be selected and copied: it is an
/// `NSTextView` that is not editable, draws no background, and has a line
/// fragment padding of 0 and no inset. Its paragraph style sets the line
/// height of `Theme.Chat` as the minimum and the maximum line height. The
/// inline runs of a block (`InlineRun`):
/// - `.bold`: the weight `boldWeight`, in `Theme.Color.text`.
/// - `.italic`: the italic font.
/// - `.code`: `Theme.Font.mono(codeSize)`, in `text`, with `codeBackground`
///   behind it in a shape with corners of `codeRadius`, as high as the line
///   of the code font plus `codePaddingY` above and under. (An
///   `NSLayoutManager` subclass draws it in
///   `fillBackgroundRectArray(_:count:forCharacterRange:color:)`.) The space
///   at the sides of the design is left out.
/// - `.strike`: a line through it.
/// - `link`, when `URL(string:)` takes it and the scheme of the URL is
///   `http`, `https` or `mailto` (in any case of letters): the attribute
///   `.link` with that `URL`, the attribute `.toolTip` with the whole URL
///   as text, the color `text`, and a single line under it in
///   `linkUnderline` (set `linkTextAttributes` of the text view). Every
///   other link (`file:`, `javascript:`, the scheme of an app, a relative
///   URL) is plain text with no attribute: the list checks this again,
///   whatever made the row.
///
///   The delegate of each text view answers
///   `textView(_:clickedOnLink:at:)` with true, always, so AppKit never
///   opens a link by itself. It sends `.openLink(url)` when the link is a
///   `URL` of one of the three schemes, and nothing else.
///
/// A label of one line is as wide as its `fittingSize`: its
/// `intrinsicContentSize` is some points too narrow, and the text is then cut.
///
/// **The look of each row.**
/// - `.user`: the line "You" (`userNameSize`, `mute`), `userNameGap`, the
///   time (`faint`, digits of one width), `userNameLineHeight` high.
///   `userNameBelow` under it, the
///   blocks in `Theme.Font.ui(userTextSize, userTextWeight)`, in `text`,
///   with the line height `userTextLineHeight` and inline code of
///   `userCodeSize`. Its blocks are drawn as the blocks of a text of the
///   agent are, with `gapParagraph` between two blocks and `gapListItem`
///   between two list items. Under the blocks, when it has attachments:
///   `chipsSpace`, then one chip for each, from the left, `chipGap` apart. A
///   chip that does not fit starts a new line `chipGap` lower. A chip is
///   `chipHeight` high with corners of `chipRadius`, `raised` behind,
///   `chipPaddingX` at each side, an SF Symbol of `chipIcon` in `soft`
///   (`photo` when the media type starts with "image/", else `doc`),
///   `chipInnerGap`, and the name (`chipNameSize`, `body`, at most
///   `chipNameMaxWidth` wide, cut with "…" at its end).
///
///   **"Restore to here"**: when `restorePoint` is not `nil`, a button
///   without a border at the right end of the "You" line, with that title
///   in `restoreSize`, `mute` (`text` while the pointer is over it), and
///   the identifier `ChatListID.restore(row.id)`. A click sends
///   `.restore(n: restorePoint)`. Its `alphaValue` is 1 while the pointer
///   is over the row and 0 else. It is never hidden, so a click of a test
///   and VoiceOver reach it. With no restore point there is no such button.
/// - `.text`, by its block:
///   - `.paragraph`: `Theme.Font.ui(textSize)`, in `body`, line height
///     `textLineHeight`.
///   - `.heading`: `heading1Size` for level 1, `heading2Size` for level 2,
///     `heading3Size` for every other level, `headingWeight`, in `text`.
///     The line height is the size times `headingLineHeightFactor`.
///   - `.listItem`: the mark, in `faint`, starts at `depth` times
///     `listLevelIndent`: "•" for a bullet, "<ordinal>." for a number, in
///     the font of the text, on its first line. The text is as a paragraph
///     and starts `listIndent` after the start of the mark.
///   - `.quote`: a bar of `quoteBarWidth` in `line` at the left, as high as
///     the text. The text is as a paragraph, in `soft`, `quoteIndent` from
///     the left.
///   - `.code`: a box with `surface` behind, a border of 1 in `line` and
///     corners of `codeBlockRadius`. Its head is `codeBlockHeadHeight`
///     high: the language at the left (`Theme.Font.mono(codeBlockHeadSize)`,
///     `mute`, nothing when it is empty) and the button "Copy" at the right
///     (the same font and color, no border, the identifier
///     `ChatListID.copy(row.id)`), both `codeBlockPaddingX` from the edge.
///     Under the head a line of 1 in `line`. Then the code in
///     `Theme.Font.mono(codeBlockSize)`, in `body`, line height
///     `codeBlockLineHeight`, with `codeBlockPaddingX` at the sides and
///     `codeBlockPaddingY` above and under. A line of code never wraps: the
///     code scrolls sideways inside its box, with no scroller shown. So the
///     row is `codeBlockHeadHeight` + 1 + 2 times `codeBlockPaddingY` + the
///     count of lines times `codeBlockLineHeight` high, plus 2 for the
///     border. "Copy" clears `pasteboard` and puts the code on it as a
///     string. It sends no action. Its title is "Copied" for 1.5 seconds
///     after a click.
///   - `.table`: a grid with a border of 1 in `line`, corners of
///     `tableRadius`, and lines of 1 in `line` between its rows and its
///     columns. A cell is `Theme.Font.ui(tableTextSize)` on one line of the
///     height `tableLineHeight`, with `tableCellPadding` at each side and
///     half of it above and under. The head is semibold in `text`, the
///     other rows are `body`. A column is as wide as its widest cell. A
///     table that is wider than the column scrolls sideways inside its row.
///   - `.rule`: a line of `ruleHeight` in `line` across the column, with
///     `ruleSpace` above and under it.
/// - `.turnEnd`: one line of the height `turnEndLineHeight`, in
///   `turnEndSize`, digits of one width: the model,
///   the time and the duration in `faint`, then the status, in `del` when
///   `isError` and in `mute` else. Empty parts are left out. `turnEndGap`
///   between two parts.
/// - `.notice`: its text in `noticeSize`, line height `noticeLineHeight`:
///   `info` and every unknown level in `mute`, `warning` in `amber`, `error`
///   in `del`.
/// - `.restored`: its text, as a notice of the level `info`.
/// - `.working`: a row of the height `workingLineHeight`: a dot of
///   `workingDot` in `amber`, `workingGap`, the text in `workingSize`, `mute`. The dot pulses as the working dot of the rail
///   does: its opacity goes from 1 to 0.35 in 0.8 seconds and back, for
///   ever (a `CABasicAnimation` with the key "pulse").
/// - `.tools`, `.reasoning`, `.approval`: the view and the height that
///   `ChatBlockViews` gives for the row, the content width, `expanded` and
///   `host`. Its actions go to `onAction` as they are.
///
/// **A stream.** `setRows` only keeps the rows. `applyPending` puts them in
/// the table, and the list calls it one time for each display frame while
/// rows wait. So a text that changes many times in one frame is drawn one
/// time.
///
/// **The bottom.** The list is "at the bottom" when the end of its content
/// is at most `Theme.Chat.stickDistance` under the visible part. When it is
/// at the bottom before an `applyPending`, it is at the bottom after it:
/// new rows and a row that grows push the content up. When the owner
/// scrolled up, nothing moves under his eyes: the first row on the screen
/// stays where it is, also when rows are added above it. The first rows of
/// a list that had none are shown from the bottom.
@MainActor
public final class ChatListView: NSView {
    /// Every click and every wish of the list. Never called from `setRows`
    /// or from a setter, except for `.loadOlder`.
    public var onAction: (@MainActor (ChatListAction) -> Void)?

    /// Where "Copy" of a code block puts the code. A test gives its own.
    public var pasteboard: NSPasteboard = .general

    /// The machine of the chat, for the approval cards. A new value reloads
    /// every `.approval` row at the next `applyPending`.
    public var host: HostChip? {
        get { notBuilt("A19") }
        set { notBuilt("A19") }
    }

    /// The text of a chat with no row, for example "New chat in ~/code/web.
    /// Ask for a change." It has the identifier `ChatListID.empty`, is in
    /// `Theme.Font.ui(Theme.Chat.emptySize)`, `mute`, centered in the
    /// column, and its top is `Theme.Chat.topPadding` + `Theme.Chat.emptyTop`
    /// under the top of the view. It is hidden while the list has a row.
    public var emptyText: String {
        get { notBuilt("A19") }
        set { notBuilt("A19") }
    }

    /// What is open. The keys: the ID of a `.tools` row (the group is open),
    /// `<item id>#output` (the output of that tool line is open),
    /// `<item id>#all` (that output shows all its lines), the ID of a
    /// `.reasoning` row (its text is open). The list never changes the set:
    /// a click sends `.toggle(key)`, and the owner sets the new set.
    ///
    /// A new value reloads, at the next `applyPending`, the rows of each key
    /// that was added or removed: the row with that ID, or the `.tools` row
    /// with a line whose ID is the part of the key before "#".
    public var expanded: Set<String> {
        get { notBuilt("A19") }
        set { notBuilt("A19") }
    }

    /// The table, for tests. Its rows are those of the last `applyPending`.
    public var tableView: NSTableView { notBuilt("A19") }

    /// What the last `applyPending` did. A test hook: it counts the rows
    /// that were drawn again.
    public private(set) var lastChange = ChatListChange()

    public init() {
        notBuilt("A19")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ChatListView is made in code")
    }

    /// The new rows of the chat. They are kept until the next display
    /// frame, or the next `applyPending`: nothing is drawn here.
    ///
    /// - Parameter hasOlder: `ChatState.hasOlder`. While it is true and the
    ///   top row is on the screen after an `applyPending` or a scroll, the
    ///   list sends `.loadOlder`. It sends it one time, and again only after
    ///   an `applyPending` that inserted or removed a row.
    public func setRows(_ rows: [ChatRow], hasOlder: Bool) {
        notBuilt("A19")
    }

    /// Puts the rows of the last `setRows` in the table now, and reloads
    /// the rows that a new `expanded` or `host` marked. The display frame
    /// calls it. A test calls it after `setRows`.
    ///
    /// The rows are compared by ID with those in the table: a row with a new
    /// ID is inserted, a row whose ID is gone is removed, and a row whose
    /// value is not equal to the one in the table is reloaded with its new
    /// height. Every other row is not touched. Only the first call that has
    /// rows uses `reloadData`. `lastChange` then says what was done. With
    /// nothing to do it is empty.
    public func applyPending() {
        notBuilt("A19")
    }

    /// True when the end of the content is at most
    /// `Theme.Chat.stickDistance` under the visible part, and when the list
    /// has no row.
    public var isAtBottom: Bool { notBuilt("A19") }

    /// Shows the end of the chat.
    public func scrollToBottom() {
        notBuilt("A19")
    }
}

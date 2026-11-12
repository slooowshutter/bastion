import AppKit
import PitwallKit

// Card A20. The rows of a chat that the owner opens and answers: a group of
// tool calls, a reasoning, an approval card. The list (card A19) asks for
// each such row its view and its height. Every size, font and color is in
// `Theme.Chat` and `Theme.Color`.

/// The identifiers of the views of these rows: `view.identifier?.rawValue`.
/// The toggles, the lines, "Show all", "Allow" and "Deny" are `NSControl`s.
public enum ChatBlockID {
    /// The head of a group of tool calls (the ID of the `.tools` row).
    public static func toolsToggle(_ id: String) -> String { "chat.toolsToggle.\(id)" }
    /// One line of an open group (the ID of the `ToolLine`).
    public static func toolLine(_ id: String) -> String { "chat.toolLine.\(id)" }
    /// The text under an open line: its command and its output.
    public static func toolOutput(_ id: String) -> String { "chat.toolOutput.\(id)" }
    /// "Show all <n> lines" under an output.
    public static func showAll(_ id: String) -> String { "chat.showAll.\(id)" }
    /// The line of a reasoning (the ID of the `.reasoning` row).
    public static func reasoningToggle(_ id: String) -> String { "chat.reasoningToggle.\(id)" }
    /// "Allow" of an approval card (the `request_id`).
    public static func allow(_ requestID: String) -> String { "chat.allow.\(requestID)" }
    /// "Deny" of an approval card.
    public static func deny(_ requestID: String) -> String { "chat.deny.\(requestID)" }
    /// The detail line of an approval card: an `NSTextField` that is a label.
    public static func approvalDetail(_ requestID: String) -> String { "chat.approvalDetail.\(requestID)" }
    /// The text of the box of an approval card: an `NSTextView`.
    public static func approvalBox(_ requestID: String) -> String { "chat.approvalBox.\(requestID)" }
    /// The note "<n> lines: scroll to read all" of an approval card.
    public static func approvalLinesNote(_ requestID: String) -> String { "chat.approvalLinesNote.\(requestID)" }
    /// The note "This command holds long runs of spaces." of an approval card.
    public static func approvalSpaceNote(_ requestID: String) -> String { "chat.approvalSpaceNote.\(requestID)" }
    /// The note "The host cut this input: it is too long to show whole." of an approval card.
    public static func approvalCutNote(_ requestID: String) -> String { "chat.approvalCutNote.\(requestID)" }
    /// The hint of the keys on the first approval card.
    public static let hint = "chat.approvalHint"
}

/// The views of the `.tools`, `.reasoning` and `.approval` rows.
///
/// The views are "dumb": a click calls `onAction` and changes nothing. What
/// is open is the set `expanded` that the caller passes (the keys are those
/// of `ChatListView.expanded`), and the caller makes the view again when
/// the set changes. Every thing that can be clicked is an `NSControl` (a
/// button without a border is fine): `performClick(nil)` clicks it, and
/// `isEnabled` says if it can be clicked. A text of one line that does not
/// fit is cut with "…" at its end (`lineBreakMode` `.byTruncatingTail`).
///
/// A label of one line is as wide as its `fittingSize`: its
/// `intrinsicContentSize` is some points too narrow, and the text is then cut.
///
/// **A group of tool calls** (`ToolsRow`).
///
/// The head is `toolHeadHeight` high and is one control with the identifier
/// `toolsToggle(row.id)`. A click sends `.toggle(row.id)`. From the left:
/// the SF Symbol `chevron.right` of `toolChevron` (turned a quarter down
/// when the group is open), `toolGap`, the title in
/// `Theme.Font.ui(toolSize)`. Both are `mute`, and the title is `text`
/// while the pointer is over the head. Then `toolHeadHover` is behind the
/// head, in a shape with corners of `toolHeadRadius`, as wide as the row.
/// At the right end of the head:
/// - One line, by its status: `.done` the SF Symbol `checkmark` of
///   `toolCheck`, `toolCheckGap`, and "done", in `add`. `.failed` "failed"
///   in `del`. `.declined` "denied" in `del`. `.cancelled` "stopped" in
///   `mute`. `.waiting` "waiting" in `orange`. `.running` a spinner of
///   `toolSpinner` (an `NSProgressIndicator` of the spinning style that
///   runs). The words are `ToolLineStatus.label`, in `Theme.Font.ui(toolSize)`.
/// - More lines: "<n> failed" in `del` when `failed` is above 0 (`n` is
///   `failed`). Else a spinner when `running`. Else nothing.
///
/// The group is open when `expanded` holds `row.id`. Then, `toolLinesTop`
/// under the head, its lines follow, each `toolLineHeight` high. A line of
/// 1 in `line` runs down beside them, `toolRuleLeft` from the left, and the
/// lines start `toolRuleIndent` after it. One line is one control with the
/// identifier `toolLine(line.id)`, from the left: the verb
/// (`Theme.Font.ui(toolSize)`, `mute`, never cut) in a column that is the
/// same for all lines of the group: as wide as its widest verb, and at
/// least `toolVerbWidth`. Then `toolGap`, the name
/// (`Theme.Font.mono(toolNameSize)`, `body`, cut with "…" when it does not
/// fit), and at the right end the status: the word of `ToolLineStatus.label`
/// in `Theme.Font.mono(toolMetaSize)` (`.done` and `.cancelled` in `mute`,
/// `.failed` and `.declined` in `del`, `.waiting` in `orange`), or a
/// spinner for `.running`. A click on a line sends
/// `.toggle("<line.id>#output")`. A line with no command and no output is
/// not enabled.
///
/// A line is open when `expanded` holds `<line.id>#output` and the line has
/// a command or an output. Then its detail is under it, as wide as the
/// line: `outputSpace`, a text, the notes, `outputSpace`.
/// - The text has the identifier `toolOutput(line.id)`. It is an
///   `NSTextView` that is not editable and can be selected, in
///   `Theme.Font.mono(outputSize)` with the line height `outputLineHeight`.
///   Its first line is "$ <command>" in `body` when the line has a command.
///   Then the lines of the output, in `soft`. Its string is these lines
///   joined with "\n". The lines of an output are
///   its parts between line ends (`Character.isNewline`); an empty part
///   stays a line, but one empty part at the end is dropped, and an empty
///   output has no line. At most `outputPreviewLines` of them are shown,
///   and all of them when `expanded` holds `<line.id>#all`. A line never
///   wraps: the text scrolls sideways inside the detail, with no scroller
///   shown.
/// - The note "Show all <n> lines" (`n` is the count of lines of the
///   output), when lines are left out: a button without a border with the
///   identifier `showAll(line.id)`, in `Theme.Font.ui(outputNoteSize)`,
///   `mute`, one `outputLineHeight` high. A click sends
///   `.toggle("<line.id>#all")`.
/// - The note "The output was cut by the host.", when `outputCut`: a label
///   in `Theme.Font.ui(outputNoteSize)`, `faint`, one `outputLineHeight` high.
///
/// So the height of a group is `toolHeadHeight` when it is closed. Open:
/// `toolHeadHeight` + `toolLinesTop` + for each line `toolLineHeight`, and
/// for each open line 2 times `outputSpace` + `outputLineHeight` times (the
/// lines of the text + 1 for each note).
///
/// **A reasoning** (`ReasoningRow`).
///
/// One line of the height `reasoningLineHeight`, which is one control with
/// the identifier `reasoningToggle(row.id)`: the SF Symbol `circle.dashed`
/// of `reasoningIcon` in `mute`, `reasoningGap`, the title
/// (`Theme.Font.ui(reasoningSize)`, `mute`), `reasoningGap`, the preview in
/// the same font in `faint`, cut with "…" when it does not fit. A click
/// sends `.toggle(row.id)`. The control is not enabled when the row is
/// `redacted` or its text is empty. It is open when `expanded` holds
/// `row.id` and it is enabled: then the preview is not shown, and the whole
/// text is under the line, in `Theme.Font.ui(reasoningSize)`, `mute`, with
/// the line height `reasoningTextLineHeight`, as wide as the row, wrapped,
/// in an `NSTextView` that is not editable and can be selected. The height
/// is `reasoningLineHeight`, plus the height of that text when it is open.
///
/// **An approval card** (`ApprovalRow`).
///
/// The card never hides a part of what the owner allows. A card as wide as
/// the row with `surface` behind, corners of `approvalRadius` and a border
/// of 1 in `approvalWaitingBorder`. Inside the border, `approvalPadding` at
/// each side, from the top:
/// 1. The title line, `approvalTitleHeight` high: the SF Symbol
///    `apple.terminal` of `approvalIcon` in `orange`, `approvalTitleGap`,
///    and the title in `Theme.Font.ui(approvalTitleSize)`, `soft`. With a
///    `host`, the title is followed by " on" ("Run a command on"), then
///    `approvalTitleGap`, a round dot of `approvalHostDot` in the color of
///    the host (`colorHex`; `mute` when it is no color), `approvalHostGap`,
///    and the name of the host in the same size, medium, in `text`. With no
///    host the line ends after the title ("Run a command").
/// 2. With a `summary.detail`: `approvalDetailTop`, then the detail on one
///    line of the height `approvalDetailHeight`: a label with the
///    identifier `approvalDetail(requestID)` in
///    `Theme.Font.ui(approvalDetailSize)`, `soft`, cut with "…" when it does
///    not fit, with the whole detail as its tooltip. It is what the agent
///    says, so it is outside the box.
/// 3. `approvalBoxTop`, then the box: `bg` behind, corners of
///    `approvalBoxRadius`, a line of 1 in `line` inside its edge, and
///    `approvalBoxPaddingX` and `approvalBoxPaddingY` around its text. The
///    text is an `NSTextView` with the identifier `approvalBox(requestID)`
///    that is not editable and can be selected. Its string is the whole
///    input: "$ " when `boxIsCommand`, then `summary.box`, then, with a
///    `summary.body`, one empty line and the body ("\n\n" between the
///    two). Nothing is cut and nothing is left out. It is in
///    `Theme.Font.mono(approvalBoxSize)` with the line height
///    `approvalBoxLineHeight`: "$ " in `mute`, the box in `text`, the body
///    in `soft`. It wraps at the width of the box. The box is as high as
///    its laid out lines, at most `approvalBoxMaxLines` of them. With more
///    lines the text scrolls up and down inside the box (an `NSScrollView`
///    with a vertical scroller of the overlay style), so every line can be
///    reached.
/// 4. The notes, each a label of one line, `approvalNoteHeight` high, in
///    `Theme.Font.ui(approvalNoteSize)`, with `approvalNoteTop` between the
///    box and the first one. In this order, each only when it holds:
///    - More laid out lines than `approvalBoxMaxLines`: "<n> lines: scroll
///      to read all" in `mute`, with the identifier
///      `approvalLinesNote(requestID)`. `n` is the count of laid out lines.
///    - `summary.hasHiddenSpace`: "This command holds long runs of spaces."
///      in `orange`, with the identifier `approvalSpaceNote(requestID)`.
///    - `summary.inputCut`: "The host cut this input: it is too long to
///      show whole." in `orange`, with the identifier
///      `approvalCutNote(requestID)`.
/// 5. `approvalButtonsTop`, then the buttons, `approvalButtonHeight` high,
///    round at both ends, `approvalButtonGap` apart, from the left: "Allow"
///    (the identifier `allow(requestID)`, `Theme.Color.text` behind, the
///    word in `Theme.Font.ui(approvalButtonSize, approvalAllowWeight)` in
///    `bg`, `approvalAllowPaddingX` at each side) and "Deny" (the identifier
///    `deny(requestID)`, nothing behind, the word in `approvalDenyWeight`
///    in `soft`, `approvalDenyPaddingX` at each side). "Allow" sends
///    `.answer(requestID: requestID, allow: true)`, "Deny" sends it with
///    false. With `summary.inputCut`, "Allow" is not enabled and has the
///    opacity `approvalOffOpacity`: only "Deny" works. There is no third
///    button (CONTRACTS-3.md section 14, decision 17).
/// 6. On the card with `isFirst`, at the right end of the line of the
///    buttons: the hint, a view with the identifier `hint` that holds the
///    key cap "↵", the word "allow", the key cap "esc" and the word "deny",
///    `hintGap` apart. With `summary.inputCut` it holds only "esc" and
///    "deny". The words are `Theme.Font.ui(hintSize)` in `mute`. A key cap
///    is `Theme.Font.ui(keyCapSize, .medium)` in `soft`, with
///    `keyCapBackground` behind, a border of 1 in `line`, corners of
///    `keyCapRadius`, and `keyCapPaddingX` and `keyCapPaddingY` around its
///    text. The keys themselves are not handled here (card A23, which never
///    allows a row with `inputCut` by a key). A card that is not the first
///    has no such view.
///
/// So the height of a card is 2 times (1 + `approvalPadding`) +
/// `approvalTitleHeight` + with a detail `approvalDetailTop` +
/// `approvalDetailHeight` + `approvalBoxTop` + 2 times `approvalBoxPaddingY`
/// + `approvalBoxLineHeight` times the lines that the box shows (from 1 to
/// `approvalBoxMaxLines`) + for the notes, when there is one,
/// `approvalNoteTop` + `approvalNoteHeight` times their count +
/// `approvalButtonsTop` + `approvalButtonHeight`.
@MainActor
public enum ChatBlockViews {
    /// The view of a `.tools`, `.reasoning` or `.approval` row, with the
    /// frame `(0, 0, width, height(for: row, width: width, expanded:
    /// expanded))` and its parts laid out in it. It does not need a window.
    /// It holds nothing of the gap above the row. For a row of another kind:
    /// an empty view of the height 0.
    ///
    /// - Parameters:
    ///   - width: the width of the content of the column (648 in a wide window).
    ///   - host: the machine of the chat, for an approval card. `nil`: not known.
    ///   - onAction: called for each click, with nothing else done.
    public static func makeView(for row: ChatRow, width: CGFloat, expanded: Set<String>, host: HostChip?, onAction: @escaping @MainActor (ChatListAction) -> Void) -> NSView {
        notBuilt("A20")
    }

    /// The height of the view of `makeView` for the same row, width and
    /// set, exactly: the list caches it. Text is measured with the font,
    /// the width and the line height that the view uses. 0 for a row of
    /// another kind.
    public static func height(for row: ChatRow, width: CGFloat, expanded: Set<String>) -> CGFloat {
        notBuilt("A20")
    }
}

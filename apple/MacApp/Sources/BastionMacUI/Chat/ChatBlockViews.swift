import AppKit
import BastionKit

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
    static func decision(_ id: String) -> String { "chat.decision.\(id)" }
    static func toolInput(_ id: String) -> String { "chat.toolInput.\(id)" }
    /// The output of an open tool. Terminal transcripts include the command.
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
    /// Card A725.
    public static func approvalNewerNote(_ requestID: String) -> String { "chat.approvalNewerNote.\(requestID)" }
    /// Card A38. A button of a card of part 5 (`ApprovalButton.id`).
    public static func choice(_ requestID: String, _ buttonID: String) -> String { "chat.choice.\(requestID).\(buttonID)" }
    /// Card A38. The deny note of a card of part 5: a label.
    public static func denyNote(_ requestID: String) -> String { "chat.denyNote.\(requestID)" }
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
/// `Theme.Font.ui(toolSize)`: the chevron in `mute`, the title in `soft`,
/// `text` while the pointer is over the head. The head reaches
/// `toolHeadInset` out of the column at its left. Then `toolHeadHover` is behind the
/// head, in a shape with corners of `toolHeadRadius`, as wide as the row.
/// Card A925: the title ends `toolGap` before the status at the right end
/// (at the right end itself with no status), cut with "…" at its end when
/// it does not fit, with the whole title as its tooltip then; with less
/// room than a "…" it is hidden. The status keeps to the room after the
/// chevron: in a pane at its narrowest "done" leaves its check alone, and
/// a word is cut with "…".
/// At the right end of the head:
/// - One line, by its status: `.done` the SF Symbol `checkmark` of
///   `toolCheck` in `add`, `toolCheckGap`, and "done" in `mute`. `.failed` "failed"
///   in `del`. `.declined` "denied" in `del`. `.cancelled` "stopped" in
///   `mute`. `.waiting` "waiting" in `orange`. `.running` a spinner of
///   `toolSpinner` (an `NSProgressIndicator` of the spinning style that
///   runs). The words are `ToolLineStatus.label`, in `Theme.Font.ui(toolSize)`.
/// - More lines: "<n> failed" in `del` when `failed` is above 0 (`n` is
///   `failed`). Else a spinner when `running`. Else nothing.
///
/// The group is open when `expanded` holds `row.id`. Then, `toolLinesTop`
/// under the head, its lines follow, each `toolLineHeight` high, in a box
/// on `toolBox` with corners of `toolBoxRadius`, `toolBoxPaddingX` at its
/// sides and `toolBoxPaddingY` above them. One line is one control with the
/// identifier `toolLine(line.id)`, from the left: the verb
/// (`Theme.Font.ui(toolSize)`, `mute`, never cut) in a column that is the
/// same for all lines of the group: as wide as its widest verb, and at
/// least `toolVerbWidth`. Then `toolLineGap`, the name in `text`, cut with
/// "…" when it does not fit: a file by its last part in
/// `Theme.Font.ui(toolPathSize)`, else `Theme.Font.mono(toolNameSize)`. At
/// the right end the status: nothing for `.done`, the word of
/// `ToolLineStatus.label` in `Theme.Font.ui(toolMetaSize)` (`.cancelled` in
/// `mute`, `.failed` and `.declined` in `del`, `.waiting` in `orange`), or
/// a spinner for `.running`. A click on a line sends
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
/// `toolHeadHeight` + `toolLinesTop` + 2 times `toolBoxPaddingY` + for each
/// line `toolLineHeight`, and
/// for each open line 2 times `outputSpace` + `outputLineHeight` times (the
/// lines of the text + 1 for each note).
///
/// **A reasoning** (`ReasoningRow`).
///
/// A disclosure and first-line preview when there is text. The open
/// summary wraps under the title and is selectable. A hidden or empty
/// thought has no disclosure and never supplies text to accessibility.
///
/// **An approval card** (`ApprovalRow`).
///
/// The card never hides a part of what the owner allows. A card at the left
/// of the row, at most `approvalMaxWidth` wide, in the web's warm look
/// (`makeApproval`): corners of `approvalRadius`, a ring of 1 in
/// `approvalWarm` at 20 percent. Inside the ring, `approvalPadding` at each
/// side, from the top:
/// 1. The title line, `approvalTitleHeight` high: a round dot of
///    `approvalIcon` in `approvalWarm` with a ring of `approvalDotRing`,
///    `approvalTitleGap`, the title in `Theme.Font.ui(approvalTitleSize,
///    .medium)`, `text`, and with a `host` "on <name>" in
///    `approvalWarmSoft`, `approvalTitleGap` after it. Card A925: the
///    title stays whole and "on <name>" is cut first, with "…" at its end
///    and its whole text as its tooltip; when not even "on", the first
///    letter of the name and "…" fit, it is left out and the title's
///    tooltip is "<title> on <name>". A title too long for the line alone
///    is cut with "…" too.
/// 2. With a `summary.detail`: `approvalDetailTop`, then the detail on one
///    line of the height `approvalDetailHeight`: a label with the
///    identifier `approvalDetail(requestID)` in
///    `Theme.Font.ui(approvalDetailSize)`, `soft`, cut with "…" when it does
///    not fit, with the whole detail as its tooltip. It is what the agent
///    says, so it is outside the box.
/// 3. `approvalBoxTop`, then the box: `approvalBoxFill` behind, corners of
///    `approvalBoxRadius`, and `approvalBoxPaddingX` and `approvalBoxPaddingY` around its text. The
///    text is an `NSTextView` with the identifier `approvalBox(requestID)`
///    that is not editable and can be selected. Its string is the whole
///    input: "$ " when `boxIsCommand`, then `summary.box`, then, with a
///    `summary.body`, one empty line and the body ("\n\n" between the
///    two). Nothing is cut and nothing is left out. It is in
///    `Theme.Font.mono(approvalBoxSize)` with the line height
///    `approvalBoxLineHeight`: "$ " in `approvalWarm` at 75 percent, the box in `text`, the body
///    in `soft`. It wraps at the width of the box. The box is as high as
///    its laid out lines, at most `approvalBoxMaxLines` of them. With more
///    lines the text scrolls up and down inside the box (an `NSScrollView`
///    with a vertical scroller of the overlay style), so every line can be
///    reached.
/// 4. The notes, each a label of one line, `approvalNoteHeight` high, in
///    `Theme.Font.ui(approvalNoteSize)`, with `approvalNoteTop` between the
///    box and the first one (card A925: cut with "…" at the inner right
///    edge, with its whole text as its tooltip). In this order, each only
///    when it holds:
///    - More laid out lines than `approvalBoxMaxLines`: "<n> lines: scroll
///      to read all" in `mute`, with the identifier
///      `approvalLinesNote(requestID)`. `n` is the count of laid out lines.
///    - `summary.hasHiddenSpace`: "This command holds long runs of spaces."
///      in `orange`, with the identifier `approvalSpaceNote(requestID)`.
///    - `summary.inputCut`: "The host cut this input: it is too long to
///      show whole." in `orange`, with the identifier
///      `approvalCutNote(requestID)`.
///    - `summary.needsNewerApp` (card A725, CONTRACTS-7.md 2.6):
///      `needsNewerApp` in `orange`, with the identifier
///      `approvalNewerNote(requestID)`. The buttons that this build knows
///      still answer.
/// 5. `approvalButtonsTop`, then the buttons, `approvalButtonHeight` high,
///    with corners of `approvalButtonRadius`: "Allow" at the left (the
///    identifier `allow(requestID)`, `Theme.Color.text` behind, the word in
///    `Theme.Font.ui(approvalButtonSize, approvalAllowWeight)` in `bg`,
///    `approvalAllowPaddingX` at each side) and "Deny" at the right end
///    (the identifier `deny(requestID)`, nothing behind, the word in
///    `approvalDenyWeight` in `approvalWarmSoft`, `approvalDenyPaddingX` at
///    each side). A3134: when both do not fit, "Deny" takes the next row.
///    "Allow" sends
///    `.answer(requestID: requestID, allow: true)`, "Deny" sends it with
///    false. With `summary.inputCut`, "Allow" is not enabled and has the
///    opacity `approvalOffOpacity`: only "Deny" works. There is no third
///    button (CONTRACTS-3.md section 14, decision 17). A request of part 5
///    has other buttons: see "The buttons of part 5".
///
///    An engine question (`engineQuestion` is set, CONTRACTS-4.md 11.5) has
///    an `EngineQuestionButtons` in place of these two, as wide as the
///    card inside its padding and as high as its `fittingSize` at that
///    `width` (card A925: its buttons wrap): the server
///    of the request (the title is the top line of the card), then "Allow once", "Always" and
///    "Deny", only those of its options. A click sends
///    `.decide(requestID: requestID, option: option)`. With
///    `summary.inputCut`, "Allow once" and "Always" are not enabled and
///    have the opacity `approvalOffOpacity`.
/// No hint of the keys: the keys themselves are handled by card A23, which
/// never allows a row with `inputCut` by a key.
///
/// **The buttons of part 5 (card A38).** A row with `buttons` (a request
/// of part 5, CONTRACTS-5.md 18.3) has, in the place of step 5:
/// - `approvalButtonsTop`, then one button for each entry of `buttons`, in
///   order, from the left, `approvalButtonGap` apart, `approvalButtonHeight`
///   high, with corners of `approvalButtonRadius`. A button has the identifier
///   `choice(requestID, button.id)` and its `title`. The first of the style
///   `.allow` is the look of "Allow" (`Theme.Color.text` behind, the title
///   in `approvalAllowWeight` in `bg`, `approvalAllowPaddingX` at each
///   side), a later one the web's "Always allow" (`hover` behind, `text`,
///   `approvalSecondaryPaddingX`); `.deny` is the look of "Deny" (nothing
///   behind, `approvalDenyWeight` in `approvalWarmSoft`,
///   `approvalDenyPaddingX`). A title is never cut. A click sends
///   `.choose(requestID: requestID, answer: button.answer)`.
/// - With `summary.inputCut`, every button of the style `.allow` is not
///   enabled and has the opacity `approvalOffOpacity`; the buttons of the
///   style `.deny` work.
/// - When a button would reach past the inner right edge of the card, it
///   starts a new row at the left, `approvalButtonGap` under the row
///   before. A button that is wider than the inner width alone is on a
///   row of its own. A3134: wrap its title inside the card if needed.
/// - With a `denyNote`: `approvalDenyNoteTop` under the last row of
///   buttons, a label of one line with the identifier
///   `denyNote(requestID)`, `approvalNoteHeight` high, in
///   `Theme.Font.ui(approvalNoteSize)`, `mute`, starting at the left edge
///   of the first button of the style `.deny` (at the inner left edge when
///   none has it), cut with "…" at the inner right edge as the notes are.
/// - The `description` of the request (the reason of the agent) is the
///   `detail` line of step 2, as for every tool: `ApprovalSummary` already
///   puts it there.
///
/// So the height of a card is 2 times (1 + `approvalPadding`) +
/// `approvalTitleHeight` + with a detail `approvalDetailTop` +
/// `approvalDetailHeight` + `approvalBoxTop` + 2 times `approvalBoxPaddingY`
/// + `approvalBoxLineHeight` times the lines that the box shows (from 1 to
/// `approvalBoxMaxLines`) + for the notes, when there is one,
/// `approvalNoteTop` + `approvalNoteHeight` times their count +
/// `approvalButtonsTop` + the measured rows of buttons with `approvalButtonGap`
/// between rows (for an engine question: the height of its `EngineQuestionButtons`),
/// + with a deny note `approvalDenyNoteTop` + `approvalNoteHeight`.
@MainActor
public enum ChatBlockViews {
    /// Card A725. The note of a request with an option that this build does
    /// not know (CONTRACTS-7.md 2.6).
    public static let needsNewerApp = "This request needs a newer Bastion. Update Bastion on this Mac to answer it."
    static let hiddenSpaceNote = "This command holds long runs of spaces."
    static let inputCutNote = "The host cut this input: it is too long to show whole."

    /// The notes of an approval card on what it shows (`summary` as
    /// `shownSummary` gives it): long runs of spaces, an input the host
    /// cut, a request that needs a newer app. The Dashboard's pages show
    /// the same.
    static func notes(of summary: ApprovalSummary) -> [String] {
        var notes: [String] = []
        if summary.hasHiddenSpace { notes.append(hiddenSpaceNote) }
        if summary.inputCut { notes.append(inputCutNote) }
        if summary.needsNewerApp { notes.append(needsNewerApp) }
        return notes
    }

    /// The view of a `.tools`, `.reasoning` or `.approval` row, with the
    /// frame `(0, 0, width, height(for: row, width: width, expanded:
    /// expanded))` and its parts laid out in it. It does not need a window.
    /// It holds nothing of the gap above the row. For a row of another kind:
    /// an empty view of the height 0.
    ///
    /// - Parameters:
    ///   - width: the width of the content of the column (648 in a wide window).
    ///   - host: the machine of the chat, for an approval card. `nil`: not known.
    ///   - off: card A945b. Not `nil`: the workspace of the chat moves or
    ///     moved (CONTRACTS-8.md 7.12). Every button of an approval card is
    ///     off, with the opacity `approvalOffOpacity` and this reason as its
    ///     tooltip.
    ///   - chatSize: card A951. The chat text size of the Appearance page
    ///     (`AppearanceSettings.chatSize`): the title of a tool group and the
    ///     line of what the agent thought keep their ratio to it, as the web's
    ///     text keeps its ratio to `--chat-size`. At `Theme.Chat.textSize`,
    ///     every size is the theme's own.
    ///   - onAction: called for each click, with nothing else done.
    public static func makeView(
        for row: ChatRow, width: CGFloat, expanded: Set<String>, host: HostChip?, off: String? = nil, chatSize: CGFloat = Theme.Chat.textSize,
        onAction: @escaping @MainActor (ChatListAction) -> Void
    ) -> NSView {
        makeView(for: row, width: width, expanded: expanded, host: host, off: off, chatSize: chatSize, notion: false, onAction: onAction)
    }

    static func makeView(
        for row: ChatRow, width: CGFloat, expanded: Set<String>, host: HostChip?, off: String?, chatSize: CGFloat, notion: Bool,
        onAction: @escaping @MainActor (ChatListAction) -> Void
    ) -> NSView {
        let scale = chatSize / Theme.Chat.textSize
        switch row {
        case .tools(let tools):
            return makeTools(tools, width: width, expanded: expanded, scale: scale, notion: notion, onAction: onAction)
        case .reasoning(let reasoning):
            return makeReasoning(reasoning, width: width, expanded: expanded, scale: scale, notion: notion, onAction: onAction)
        case .approval(let approval):
            let card = makeApproval(approval, width: width, expanded: expanded, host: host, notion: notion, onAction: onAction)
            if let off { turnOffButtons(in: card, reason: off) }
            return card
        default:
            return BlockFlipView(frame: NSRect(x: 0, y: 0, width: width, height: 0))
        }
    }

    /// The height of the view of `makeView` for the same row, width and
    /// set, exactly: the list caches it. Text is measured with the font,
    /// the width and the line height that the view uses. 0 for a row of
    /// another kind.
    public static func height(for row: ChatRow, width: CGFloat, expanded: Set<String>, chatSize: CGFloat = Theme.Chat.textSize) -> CGFloat {
        switch row {
        case .tools(let tools):
            return toolsHeight(tools, width: width, expanded: expanded)
        case .reasoning(let reasoning):
            return reasoningHeight(reasoning, width: width, expanded: expanded, scale: chatSize / Theme.Chat.textSize)
        case .approval(let approval):
            return approvalHeight(approval, width: width, expanded: expanded)
        default:
            return 0
        }
    }

    // MARK: - Tool calls

    private static func toolsHeight(_ tools: ToolsRow, width: CGFloat, expanded: Set<String>) -> CGFloat {
        var height: CGFloat
        if Quiet.on {
            if ChatActivity.isHeader(tools) { return Theme.Chat.activityHeight }
            height = CGFloat(tools.lines.count) * Theme.Chat.activityHeight
        } else {
            guard expanded.contains(tools.id) else { return Theme.Chat.toolHeadHeight }
            height = Theme.Chat.toolHeadHeight + Theme.Chat.toolLinesTop + 2 * Theme.Chat.toolBoxPaddingY + CGFloat(tools.lines.count) * Theme.Chat.toolLineHeight
        }
        for line in tools.lines.lazy.map(\.forDisplay) where isLineOpen(line, expanded) {
            height += Quiet.on
                ? toolSections(line, width: max(0, width - Theme.Chat.toolBoxPaddingX), expanded: expanded).height
                : detailHeight(line, expanded)
        }
        return height
    }

    static func makeTools(
        _ tools: ToolsRow, width: CGFloat, expanded: Set<String>, scale: CGFloat, notion: Bool = false,
        fileView: ((String, NSTextField) -> NSView)? = nil, decisions: [String: ChatCommandApproval]? = nil, host: HostChip? = nil,
        showsTimes: Bool = false,
        onAction: @escaping @MainActor (ChatListAction) -> Void
    ) -> NSView {
        let view = BlockFlipView(frame: NSRect(x: 0, y: 0, width: width, height: toolsHeight(tools, width: width, expanded: expanded)))
        let open = expanded.contains(tools.id)

        defer {
            if let decisions {
                for line in tools.lines {
                    if let decision = decisions[line.id] { appendDecision(decision, line: line, host: host, to: view) }
                }
            }
        }

        if Quiet.on {
            if ChatActivity.isHeader(tools) {
                makeActivityHeader(tools, in: view, open: open, scale: scale, onAction: onAction)
                return view
            }
            var y: CGFloat = 0
            let inset = Theme.Chat.toolBoxPaddingX
            let lineWidth = max(0, width - inset)
            view.addSubview(activityRule(x: 0, y: 0, height: view.frame.height))
            for line in tools.lines.lazy.map(\.forDisplay) {
                let row = makeActivityLine(line, width: lineWidth, scale: scale, open: isLineOpen(line, expanded),
                                           showsTimes: showsTimes, fileView: fileView, onAction: onAction)
                row.frame.origin = NSPoint(x: inset, y: y)
                view.addSubview(row)
                y += row.frame.height
                if isLineOpen(line, expanded) {
                    let detail = makeToolSections(line, width: lineWidth, expanded: expanded, onAction: onAction)
                    detail.frame.origin = NSPoint(x: inset, y: y)
                    view.addSubview(detail)
                    y += detail.frame.height
                }
            }
            return view
        }

        let head = HeadControl(id: ChatBlockID.toolsToggle(tools.id))
        head.onClick = { onAction(.toggle(tools.id)) }
        // Card A912. In the web's look the head reaches out of the column at
        // its left, and its chevron stands in line with the text (456).
        let inset = Theme.Chat.toolHeadInset
        head.frame = NSRect(x: -inset, y: 0, width: width + inset, height: Theme.Chat.toolHeadHeight)
        head.wantsLayer = true
        head.layer?.cornerRadius = Theme.Chat.toolHeadRadius
        layoutHead(head, tools: tools, open: open, scale: scale, notion: notion)
        view.addSubview(head)

        guard open else { return view }

        // The web's open group: its lines in a soft box (470).
        var linesTop = Theme.Chat.toolHeadHeight + Theme.Chat.toolLinesTop
        let box = BlockFlipView(frame: NSRect(x: 0, y: linesTop, width: width, height: view.frame.height - linesTop))
        box.wantsLayer = true
        box.layer?.backgroundColor = Theme.Chat.toolBox.cgColor
        box.layer?.cornerRadius = Theme.Chat.toolBoxRadius
        view.addSubview(box)
        let lineX = Theme.Chat.toolBoxPaddingX
        linesTop += Theme.Chat.toolBoxPaddingY
        let lineWidth = width - 2 * lineX

        let column = verbColumn(tools.lines)
        var y = linesTop
        for line in tools.lines.lazy.map(\.forDisplay) {
            let (row, name) = makeToolLine(line, column: column, width: lineWidth, notion: notion, showsTimes: showsTimes, onAction: onAction)
            row.frame.origin = NSPoint(x: lineX, y: y)
            view.addSubview(row)
            // The name is a sibling of the disclosure button so it works even
            // on a step without output, where the disclosure is disabled.
            if let source = line.fileReference, let fileView {
                let link = fileView(source, name)
                link.frame.origin = NSPoint(x: lineX + name.frame.minX, y: y + name.frame.minY)
                name.removeFromSuperview()
                view.addSubview(link)
            }
            y += Theme.Chat.toolLineHeight
            if isLineOpen(line, expanded) {
                let detail = makeToolDetail(line, width: lineWidth, expanded: expanded, onAction: onAction)
                detail.frame.origin = NSPoint(x: lineX, y: y)
                view.addSubview(detail)
                y += detail.frame.height
            }
        }
        return view
    }

    private static func makeActivityHeader(
        _ tools: ToolsRow, in view: NSView, open: Bool, scale: CGFloat, onAction: @escaping @MainActor (ChatListAction) -> Void
    ) {
        let head = HeadControl(id: ChatBlockID.toolsToggle(tools.id))
        head.onClick = { onAction(.toggle(tools.id)) }
        head.frame = view.bounds
        head.wantsLayer = true
        head.drawsHoverBackground = false
        head.focusRingType = .exterior
        head.setAccessibilityExpanded(open)
        view.addSubview(head)

        let height = head.bounds.height
        head.addSubview(disclosure(open: open, notion: false, inset: 0, height: height))
        let title = oneLineLabel(tools.title, font: Theme.Font.ui(Theme.Chat.toolSize * scale), color: Theme.Color.soft, truncating: true)
        let gap = Theme.Chat.toolGap
        let x = Theme.Chat.toolChevron + gap
        var end = head.bounds.width
        var spoken = tools.title
        if tools.running {
            let progress = spinner(Theme.Chat.toolSpinner)
            end -= progress.frame.width
            progress.frame.origin = NSPoint(x: end, y: (height - progress.frame.height) / 2)
            head.addSubview(progress)
            end -= gap
            spoken += ", running"
        }
        if tools.failed > 0 {
            let failed = oneLineLabel("\(tools.failed) failed", font: Theme.Font.ui(Theme.Chat.toolMetaSize), color: Theme.Color.del, truncating: true)
            failed.frame.size.width = min(failed.frame.width, max(0, end - x))
            end -= failed.frame.width
            failed.frame.origin = NSPoint(x: end, y: (height - failed.frame.height) / 2)
            head.addSubview(failed)
            end -= gap
            spoken += ", \(failed.stringValue)"
        }
        head.toolTip = spoken
        head.setAccessibilityLabel(spoken)
        title.frame.size.width = max(0, min(title.frame.width, end - x))
        title.frame.origin = NSPoint(x: x, y: (height - title.frame.height) / 2)
        head.hoverTitle = title
        head.restColor = Theme.Color.soft
        head.addSubview(title)
        if tools.running { animateActivity(title) }

        var next = title.frame.maxX + gap
        var seen = Set<String>()
        for line in tools.lines {
            guard next + Theme.Chat.toolChevron <= end else { break }
            let name = line.activitySymbol
            guard seen.insert(name).inserted else { continue }
            let icon = symbol(name, size: Theme.Chat.toolChevron, color: Theme.Color.mute)
            icon.frame.origin = NSPoint(x: next, y: (height - icon.frame.height) / 2)
            icon.setAccessibilityElement(false)
            head.addSubview(icon)
            next = icon.frame.maxX + Theme.Chat.toolCheckGap
        }
    }

    private static func makeActivityLine(
        _ line: ToolLine, width: CGFloat, scale: CGFloat, open: Bool, showsTimes: Bool,
        fileView: ((String, NSTextField) -> NSView)?, onAction: @escaping @MainActor (ChatListAction) -> Void
    ) -> NSView {
        let height = Theme.Chat.activityHeight
        let row = BlockFlipView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let control = HeadControl(id: ChatBlockID.toolLine(line.id))
        control.frame = row.bounds
        control.wantsLayer = true
        control.layer?.cornerRadius = Quiet.radius
        control.focusRingType = .exterior
        control.isEnabled = hasDetail(line)
        control.onClick = { onAction(.toggle("\(line.id)#output")) }
        if control.isEnabled { control.setAccessibilityExpanded(open) }
        row.addSubview(control)

        let gap = Theme.Chat.toolGap
        let failed = line.status == .failed || line.status == .declined
        let color = failed ? Theme.Color.del : Theme.Color.body
        let icon = symbol(open ? "minus" : line.activitySymbol, size: Theme.Chat.toolChevron,
                          color: failed ? Theme.Color.del : Theme.Color.soft)
        icon.frame.origin = NSPoint(x: gap / 2, y: (height - icon.frame.height) / 2)
        icon.setAccessibilityElement(false)
        control.addSubview(icon)
        if control.isEnabled {
            control.hoverSymbol = icon
            control.restingImage = icon.image
            control.hoveringImage = symbol(open ? "minus" : "plus", size: icon.frame.width, color: color).image
        }

        let label = line.activityLabel
        let detail = ToolCallText.safe(line.hubCall?.tool ?? line.name)
        let hasName = !detail.isEmpty && detail != label
        let result = line.editCount?.accessibilityLabel ?? line.recordedResult
        let spoken = [hasName ? "\(label) \(detail)" : label, line.status == .running ? "running" : line.status.label, result]
            .compactMap { $0 }.joined(separator: ", ")
        control.setAccessibilityLabel(spoken)
        control.toolTip = spoken

        var end = width - gap / 2
        let titleX = icon.frame.maxX + gap
        let title = oneLineLabel(label, font: Theme.Font.ui(Theme.Chat.toolSize * scale), color: color, truncating: true)
        let status = lineStatus(line)
        if showsTimes, let duration = line.recordedDuration {
            let time = oneLineLabel(duration, font: Theme.Font.mono(Theme.Chat.toolMetaSize), color: Theme.Color.mute)
            control.setAccessibilityHelp("Duration \(duration)")
            let statusWidth = status.map { $0.frame.width + gap } ?? 0
            let room = end - titleX - title.frame.width - gap - statusWidth
            if room > time.frame.width + gap + Theme.Chat.toolVerbWidth {
                end -= time.frame.width
                time.frame.origin = NSPoint(x: end, y: (height - time.frame.height) / 2)
                control.addSubview(time)
                end -= gap
            } else {
                control.toolTip = "\(spoken), \(duration)"
            }
        }
        if let status, status.frame.width + gap < end - titleX {
            end -= status.frame.width
            status.frame.origin = NSPoint(x: end, y: (height - status.frame.height) / 2)
            control.addSubview(status)
            end -= gap
        }
        title.frame.size.width = max(0, min(title.frame.width, (end - titleX) / 2))
        title.frame.origin = NSPoint(x: titleX, y: (height - title.frame.height) / 2)
        control.addSubview(title)
        if line.status == .running { animateActivity(title) }
        let chipX = title.frame.maxX + gap
        guard hasName else { return row }
        let file = (detail as NSString).lastPathComponent
        let text = line.isPath && !file.isEmpty ? file : detail
        let font = line.isPath ? Theme.Font.ui(Theme.Chat.toolPathSize * scale) : Theme.Font.mono(Theme.Chat.toolNameSize * scale)
        let name = oneLineLabel(text, font: font, color: failed ? Theme.Color.del : Theme.Color.soft, truncating: true, tooltip: detail)
        let padding = Theme.Chat.toolCheckGap
        name.frame.size.width = min(name.frame.width, max(0, end - chipX - 2 * padding))
        guard name.frame.width > 0 else { return row }
        let content: NSView
        if let source = line.fileReference, source == detail, let fileView {
            // Reserve room for the verified link's glyph. It remains a separate click target.
            name.frame.size.width = end - chipX - 2 * padding
            content = fileView(source, name)
        } else {
            content = name
        }
        content.frame.origin = NSPoint(x: chipX + padding, y: (height - content.frame.height) / 2)
        let chip = BlockFlipView(frame: content.frame.insetBy(dx: -padding, dy: -2))
        chip.wantsLayer = true
        chip.layer?.cornerRadius = 5
        chip.layer?.backgroundColor = (failed ? Theme.Color.del : Theme.Color.text).withAlphaComponent(0.06).cgColor
        if line.isPath {
            chip.layer?.borderWidth = 1
            chip.layer?.borderColor = Theme.Color.line.cgColor
        }
        control.addSubview(chip)
        if content === name { control.addSubview(content) } else { row.addSubview(content) }
        if line.status == .done, let status, status.superview != nil {
            status.frame.origin.x = chip.frame.maxX + gap
        }
        return row
    }

    private static func appendDecision(_ decision: ChatCommandApproval, line: ToolLine, host: HostChip?, to view: NSView) {
        let label = ChatCommandApproval.label(decision.outcome, by: decision.by)
        let title = [label, ChatApprovalOutcome.hostName(host)].compactMap { $0 }.joined(separator: " · ")
        let font = Theme.Font.ui(Theme.Chat.toolMetaSize)
        let text = NSMutableAttributedString(string: title + "   ", attributes: [.font: font, .foregroundColor: Theme.Color.soft])
        text.append(NSAttributedString(string: line.name, attributes: [
            .font: Theme.Font.mono(Theme.Chat.toolNameSize), .foregroundColor: Theme.Color.mute
        ]))
        let field = oneLineLabel("", font: font, color: Theme.Color.soft, truncating: true, tooltip: text.string)
        field.attributedStringValue = text
        field.identifier = NSUserInterfaceItemIdentifier(ChatBlockID.decision(line.id))
        field.setAccessibilityLabel(text.string)
        let height = Theme.Chat.toolLineHeight
        let inset = Theme.Chat.toolBoxPaddingX
        let y = view.frame.height
        view.frame.size.height += height
        field.frame = NSRect(x: inset, y: y + (height - field.fittingSize.height) / 2,
                             width: max(0, view.frame.width - 2 * inset), height: field.fittingSize.height)
        view.addSubview(field)
    }

    private static func disclosure(open: Bool, notion: Bool, inset: CGFloat, height: CGFloat) -> NSImageView {
        let mark = notion ? (open ? "arrowtriangle.down.fill" : "arrowtriangle.right.fill") : (open ? "chevron.down" : "chevron.right")
        let size = notion ? NotionMetrics.caret : Theme.Chat.toolChevron
        let image = symbol(mark, size: size, color: notion ? Theme.Color.soft : Theme.Color.mute)
        image.frame.origin = NSPoint(x: inset + (Theme.Chat.toolChevron - size) / 2, y: (height - size) / 2)
        image.setAccessibilityElement(false)
        return image
    }

    private static func layoutHead(_ head: HeadControl, tools: ToolsRow, open: Bool, scale: CGFloat, notion: Bool) {
        let height = Theme.Chat.toolHeadHeight
        let inset = Theme.Chat.toolHeadInset
        head.addSubview(disclosure(open: open, notion: notion, inset: inset, height: height))

        // The web's title is `soft` (456), `text` under the pointer. Card
        // A951: its size follows the chat text size.
        let rest = tools.running ? Theme.Color.text : Theme.Color.soft
        let font = Theme.Font.ui(Theme.Chat.toolSize * scale)
        let title = oneLineLabel(tools.title, font: font, color: rest, truncating: true)
        let titleX = inset + Theme.Chat.toolChevron + Theme.Chat.toolGap
        let status = headStatus(tools, room: head.frame.width - titleX, scale: scale)
        // Card A925. The state keeps its room at the right end, `toolGap`
        // after the title; the title takes what is left, cut with "…" at
        // its end (the web's `truncate`), and shows only from a "…" up.
        let end = status.map { head.frame.width - $0.frame.width - Theme.Chat.toolGap } ?? head.frame.width
        let titleWidth = max(0, min(title.fittingSize.width, end - titleX))
        if titleWidth < title.fittingSize.width { title.toolTip = tools.title }
        title.isHidden = titleWidth < oneLineLabel("…", font: font, color: rest).fittingSize.width
        title.frame = NSRect(x: titleX, y: (height - title.fittingSize.height) / 2, width: titleWidth, height: title.fittingSize.height)
        head.addSubview(title)
        head.hoverTitle = title
        head.restColor = rest
        head.setAccessibilityExpanded(open)
        var spoken = [tools.title]
        if tools.running { spoken.append("Running") }
        if tools.failed > 0 { spoken.append("\(tools.failed) failed") }
        else if tools.lines.count == 1, let line = tools.lines.first, !tools.running { spoken.append(line.status.label) }
        head.setAccessibilityLabel(spoken.joined(separator: ", "))
        if tools.running { animateActivity(title) }

        if let status {
            status.frame.origin = NSPoint(x: head.frame.width - status.frame.width, y: (height - status.frame.height) / 2)
            head.addSubview(status)
        }
    }

    /// The state at the right end of a head, at most `room` wide (card
    /// A925: in a pane at its narrowest, "done" leaves its check alone and
    /// a word is cut with "…", so the state never reaches the chevron).
    /// Card A951: its words keep their ratio to the title, at the chat text size.
    private static func headStatus(_ tools: ToolsRow, room: CGFloat, scale: CGFloat) -> NSView? {
        let statusFont = Theme.Font.ui(Theme.Chat.toolStatusSize * scale)
        let headHeight = Theme.Chat.toolHeadHeight
        let container = BlockFlipView(frame: NSRect(x: 0, y: 0, width: 0, height: headHeight))
        var x: CGFloat = 0
        func add(_ sub: NSView) {
            sub.frame.origin = NSPoint(x: x, y: (headHeight - sub.frame.height) / 2)
            container.addSubview(sub)
            x += sub.frame.width
        }
        func word(_ text: String, _ color: NSColor) -> NSTextField {
            let label = oneLineLabel(text, font: statusFont, color: color, truncating: true)
            if label.frame.width > room - x {
                label.frame.size.width = max(0, room - x)
                label.toolTip = text
            }
            return label
        }
        if tools.lines.count == 1 {
            switch tools.lines[0].status {
            case .running:
                add(spinner(Theme.Chat.toolSpinner))
            case .done:
                add(symbol("checkmark", size: Theme.Chat.toolCheck, color: Theme.Color.add))
                // The web's check is green and its word quiet (461).
                let done = oneLineLabel("done", font: statusFont, color: Theme.Color.mute)
                if x + Theme.Chat.toolCheckGap + done.frame.width <= room {
                    x += Theme.Chat.toolCheckGap
                    add(done)
                }
            case .failed, .declined:
                add(word(tools.lines[0].status.label, Theme.Color.del))
            case .cancelled:
                add(word(tools.lines[0].status.label, Theme.Color.mute))
            case .waiting:
                add(word(tools.lines[0].status.label, Theme.Color.orange))
            }
        } else if tools.failed > 0 {
            if tools.running && room >= Theme.Chat.toolSpinner + Theme.Chat.toolGap + Theme.Chat.toolVerbWidth {
                add(spinner(Theme.Chat.toolSpinner))
                x += Theme.Chat.toolGap
            }
            add(word("\(tools.failed) failed", Theme.Color.del))
        } else if tools.running {
            add(spinner(Theme.Chat.toolSpinner))
        }
        guard x > 0 else { return nil }
        container.frame.size.width = x
        return container
    }

    private static func verbColumn(_ lines: [ToolLine]) -> CGFloat {
        var widest: CGFloat = 0
        for line in lines {
            widest = max(widest, oneLineLabel(line.verb, font: Theme.Font.ui(Theme.Chat.toolSize), color: Theme.Color.mute).fittingSize.width)
        }
        return max(Theme.Chat.toolVerbWidth, widest)
    }

    private static func makeToolLine(
        _ line: ToolLine, column: CGFloat, width: CGFloat, notion: Bool, showsTimes: Bool, onAction: @escaping @MainActor (ChatListAction) -> Void
    ) -> (NSView, NSTextField) {
        let height = Theme.Chat.toolLineHeight
        let control = BlockControl(id: ChatBlockID.toolLine(line.id))
        control.isEnabled = hasDetail(line)
        control.onClick = { onAction(.toggle("\(line.id)#output")) }
        control.frame = NSRect(x: 0, y: 0, width: width, height: height)
        control.wantsLayer = true

        var status = lineStatus(line)
        let markWidth = Theme.Chat.toolChevron + Theme.Chat.toolGap
        let available = width - column - 2 * Theme.Chat.toolLineGap - (status?.frame.width ?? 0)
        // The extra glyph gives way before a file name or its edit count.
        let showMark = notion && available >= markWidth + Theme.Chat.toolVerbWidth
        let verbX = showMark ? markWidth : 0
        if showMark {
            let kind = line.hubCall.map { AgentsToolKind.server($0.server) } ?? AgentsToolKind(verb: line.verb, name: line.name)
            let icon = symbol(kind.symbol, size: Theme.Chat.toolChevron, color: Theme.Color.soft)
            icon.setAccessibilityElement(false)
            icon.frame.origin.y = (height - icon.frame.height) / 2
            control.addSubview(icon)
        }
        let verb = oneLineLabel(line.verb, font: Theme.Font.ui(Theme.Chat.toolSize), color: Theme.Color.mute)
        verb.frame = NSRect(x: verbX, y: (height - verb.fittingSize.height) / 2, width: verb.fittingSize.width, height: verb.fittingSize.height)
        control.addSubview(verb)
        if line.status == .running { animateActivity(verb) }

        let nameX = verbX + column + Theme.Chat.toolLineGap
        if line.status == .done, let result = line.editCount?.accessibilityLabel ?? line.recordedResult {
            control.setAccessibilityLabel("\(line.verb) \(line.name), \(result)")
            // Keep the file link usable when there is no room for both.
            if width - nameX - (status?.frame.width ?? 0) - Theme.Chat.toolLineGap < Theme.Chat.toolVerbWidth {
                status = nil
            }
        }
        let statusWidth = status?.frame.width ?? 0
        let name: NSTextField
        if line.isPath {
            // The web names a file by its name, in the interface font (418).
            let file = (line.name as NSString).lastPathComponent
            name = oneLineLabel(file.isEmpty ? line.name : file, font: Theme.Font.ui(Theme.Chat.toolPathSize), color: Theme.Color.text, truncating: true, tooltip: line.name)
        } else if let call = line.hubCall {
            let title = "\(call.server)  ·  \(call.tool)"
            let font = Theme.Font.mono(Theme.Chat.toolNameSize)
            // The paragraph of an attributed label controls truncation independently of the field.
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingMiddle
            let text = NSMutableAttributedString(string: title, attributes: [.font: font, .foregroundColor: Theme.Color.text, .paragraphStyle: style])
            text.addAttribute(.foregroundColor, value: Theme.Color.blue, range: NSRange(location: 0, length: call.server.utf16.count))
            name = oneLineLabel(title, font: font, color: Theme.Color.text, truncating: true, tooltip: title)
            name.attributedStringValue = text
            name.lineBreakMode = style.lineBreakMode
            control.toolTip = title
            control.setAccessibilityLabel("\(line.verb) \(call.server), \(call.tool), \(line.status.label)")
        } else {
            name = oneLineLabel(line.name, font: Theme.Font.mono(Theme.Chat.toolNameSize), color: Theme.Color.text, truncating: true)
        }
        var right = width
        if showsTimes, let duration = line.recordedDuration {
            let description = "Duration \(duration)"
            control.setAccessibilityHelp(description)
            let field = oneLineLabel(duration, font: Theme.Font.mono(Theme.Chat.toolMetaSize), color: lineColor(line.status))
            let space = field.frame.width + (status == nil ? 0 : Theme.Chat.toolLineGap)
            // Give up the duration before taking space from the outcome, file link or edit counts.
            if width - nameX - statusWidth - space - Theme.Chat.toolLineGap >= Theme.Chat.toolVerbWidth {
                field.frame.origin = NSPoint(x: width - field.frame.width, y: (height - field.frame.height) / 2)
                field.setAccessibilityElement(false)
                control.addSubview(field)
                right -= space
            } else {
                control.toolTip = [control.toolTip, description].compactMap { $0 }.joined(separator: " · ")
            }
        }
        let nameWidth = max(0, right - nameX - statusWidth - Theme.Chat.toolLineGap)
        name.frame = NSRect(x: nameX, y: (height - name.fittingSize.height) / 2, width: nameWidth, height: name.fittingSize.height)
        control.addSubview(name)

        if let status {
            status.frame.origin = NSPoint(x: right - status.frame.width, y: (height - status.frame.height) / 2)
            control.addSubview(status)
        }
        return (control, name)
    }

    private static func lineStatus(_ line: ToolLine) -> NSView? {
        if line.status == .running { return spinner(Theme.Chat.toolSpinner) }
        if line.status == .done {
            let font = Theme.Font.mono(Theme.Chat.toolMetaSize)
            if let result = line.recordedResult {
                return oneLineLabel(result, font: font, color: Theme.Color.soft)
            }
            guard let count = line.editCount else { return nil }
            let field = oneLineLabel("", font: font, color: Theme.Color.add)
            let text = NSMutableAttributedString(string: count.addedText + " ", attributes: [.font: font, .foregroundColor: Theme.Color.add])
            text.append(NSAttributedString(string: count.removedText, attributes: [.font: font, .foregroundColor: Theme.Color.del]))
            field.attributedStringValue = text
            field.setAccessibilityLabel(count.accessibilityLabel)
            field.frame.size = field.fittingSize
            return field
        }
        return oneLineLabel(line.status.label, font: Theme.Font.ui(Theme.Chat.toolMetaSize), color: lineColor(line.status))
    }

    private static func lineColor(_ status: ToolLineStatus) -> NSColor {
        switch status {
        case .done, .cancelled: return Theme.Color.mute
        case .failed, .declined: return Theme.Color.del
        case .waiting: return Theme.Color.orange
        case .running: return Theme.Color.mute
        }
    }

    /// Quiet uses two independently selectable fields. Measure wrapped
    /// lines with the same container as the text view, including long JSON.
    private struct ToolSections {
        var input: NSAttributedString
        var output: NSAttributedString
        var inputHeight: CGFloat
        var outputHeight: CGFloat
        var more: Bool
        var height: CGFloat
    }

    private static func toolSections(_ line: ToolLine, width: CGFloat, expanded: Set<String>) -> ToolSections {
        let call = LoadedToolCall(line: line, when: 0, inputCut: false, pending: line.status == .running && line.inputJSON.isEmpty && line.command.isEmpty)
        let input: String
        if line.inputJSON.isEmpty && !line.command.isEmpty {
            input = ToolCallText.safe(line.command)
        } else {
            let value = call.input
            input = value == "{}" ? "No arguments." : value
        }
        let output: String
        if line.outputCut {
            output = "Output was cut by the host."
        } else if line.output.isEmpty {
            output = call.output
        } else if line.output.first(where: { !$0.isWhitespace }).map({ $0 == "{" || $0 == "[" }) == true {
            output = ToolCallText.safe(line.output)
        } else {
            // A transcript can contain a long plain-text log or a local server URL.
            output = ToolCallText.hasPrivateContent(line.output) ? "Sensitive content hidden." : line.output
        }
        let room = max(1, width - summaryIndent - Theme.Chat.toolBoxPaddingX)
        let lineHeight = Theme.Chat.outputLineHeight
        let all = showsAll(line, expanded)
        var more = false
        func field(_ value: String, tail: Bool = false) -> (NSAttributedString, CGFloat) {
            let style = paragraphStyle(lineHeight: lineHeight)
            let attr = NSAttributedString(string: value, attributes: [
                .font: Theme.Font.mono(Theme.Chat.outputSize), .foregroundColor: Theme.Color.body, .paragraphStyle: style,
            ])
            let height = wrappedHeight(attr, width: room)
            let preview = CGFloat(Theme.Chat.outputPreviewLines) * lineHeight
            guard height > preview else { return (attr, height) }
            more = true
            guard !all else { return (attr, height) }
            let short = withTextKit(attr, width: room) { layout, container in
                layout.ensureLayout(for: container)
                let rect = NSRect(x: 0, y: tail ? height - preview : 0, width: room, height: preview)
                let glyphs = layout.glyphRange(forBoundingRect: rect, in: container)
                return attr.attributedSubstring(from: layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
            }
            return (short, wrappedHeight(short, width: room))
        }
        let (request, requestHeight) = field(input)
        let transcript = line.command.isEmpty ? output : "$ " + ToolCallText.safe(line.command) + "\n" + output
        let (response, responseHeight) = field(transcript, tail: line.status == .running)
        let height = 4 * Theme.Chat.outputSpace + requestHeight + responseHeight + (more ? 3 : 2) * lineHeight
        return ToolSections(input: request, output: response, inputHeight: requestHeight, outputHeight: responseHeight, more: more, height: height)
    }

    private static func makeToolSections(
        _ line: ToolLine, width: CGFloat, expanded: Set<String>, onAction: @escaping @MainActor (ChatListAction) -> Void
    ) -> NSView {
        let fields = toolSections(line, width: width, expanded: expanded)
        let container = BlockFlipView(frame: NSRect(x: 0, y: 0, width: width, height: fields.height))
        let x = summaryIndent
        let room = max(1, width - x - Theme.Chat.toolBoxPaddingX)
        let gap = Theme.Chat.outputSpace
        let lineHeight = Theme.Chat.outputLineHeight
        container.addSubview(activityRule(y: 0, height: fields.height - gap))

        var y = gap
        func section(_ title: String, _ id: String, _ value: NSAttributedString, _ height: CGFloat) {
            let label = oneLineLabel(title, font: Theme.Font.ui(Theme.Chat.outputNoteSize, .medium), color: Theme.Color.soft, truncating: true)
            label.frame = NSRect(x: x, y: y, width: room, height: lineHeight)
            label.setAccessibilityElement(false)
            container.addSubview(label)
            y += lineHeight
            let text = selectableText(value, frame: NSRect(x: x, y: y, width: room, height: height))
            text.identifier = NSUserInterfaceItemIdentifier(id)
            text.setAccessibilityLabel(title)
            container.addSubview(text)
            y += height + gap
        }
        section("Input", ChatBlockID.toolInput(line.id), fields.input, fields.inputHeight)
        y += gap
        let outputTitle = line.status == .running ? "Output · Running" : "Output"
        section(outputTitle, ChatBlockID.toolOutput(line.id), fields.output, fields.outputHeight)
        if fields.more {
            let button = BlockControl(id: ChatBlockID.showAll(line.id))
            let title = showsAll(line, expanded) ? "Show less" : "Show all"
            button.attributedTitle = NSAttributedString(string: title, attributes: [
                .font: Theme.Font.ui(Theme.Chat.outputNoteSize, .medium), .foregroundColor: Theme.Color.blue,
            ])
            button.setAccessibilityLabel(title)
            button.onClick = { onAction(.toggle("\(line.id)#all")) }
            button.frame = NSRect(x: x, y: y, width: min(room, button.fittingSize.width), height: lineHeight)
            container.addSubview(button)
        }
        return container
    }

    private static func detailHeight(_ line: ToolLine, _ expanded: Set<String>) -> CGFloat {
        2 * Theme.Chat.outputSpace + CGFloat(textLines(line, expanded).count + noteCount(line, expanded)) * Theme.Chat.outputLineHeight
    }

    private static func makeToolDetail(_ line: ToolLine, width: CGFloat, expanded: Set<String>, onAction: @escaping @MainActor (ChatListAction) -> Void) -> NSView {
        let container = BlockFlipView(frame: NSRect(x: 0, y: 0, width: width, height: detailHeight(line, expanded)))
        let lines = textLines(line, expanded)
        let textHeight = CGFloat(lines.count) * Theme.Chat.outputLineHeight

        let text = outputText(line, lines: lines, width: width)
        text.frame = NSRect(x: 0, y: 0, width: text.frame.width, height: textHeight)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: Theme.Chat.outputSpace, width: width, height: textHeight))
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.contentView.drawsBackground = false
        scroll.documentView = text
        container.addSubview(scroll)

        var y = Theme.Chat.outputSpace + textHeight
        if !showsAll(line, expanded) && outputLineCount(line) > Theme.Chat.outputPreviewLines {
            let show = BlockControl(id: ChatBlockID.showAll(line.id))
            show.attributedTitle = NSAttributedString(string: "Show all \(outputLineCount(line)) lines", attributes: [.font: Theme.Font.ui(Theme.Chat.outputNoteSize), .foregroundColor: Theme.Color.mute])
            show.onClick = { onAction(.toggle("\(line.id)#all")) }
            show.frame = NSRect(x: 0, y: y, width: show.fittingSize.width, height: Theme.Chat.outputLineHeight)
            container.addSubview(show)
            y += Theme.Chat.outputLineHeight
        }
        if line.outputCut {
            let note = oneLineLabel("The output was cut by the host.", font: Theme.Font.ui(Theme.Chat.outputNoteSize), color: Theme.Color.faint)
            note.frame = NSRect(x: 0, y: y, width: note.fittingSize.width, height: Theme.Chat.outputLineHeight)
            container.addSubview(note)
        }
        return container
    }

    private static func outputText(_ line: ToolLine, lines: [String], width: CGFloat) -> NSTextView {
        let attr = outputAttributed(line, lines: lines)
        let contentWidth = max(width, unwrappedWidth(attr) + 2)
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: contentWidth, height: CGFloat(lines.count) * Theme.Chat.outputLineHeight))
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.containerSize = NSSize(width: 1_000_000, height: 1_000_000)
        view.isHorizontallyResizable = true
        view.isVerticallyResizable = false
        view.maxSize = NSSize(width: 1_000_000, height: 1_000_000)
        view.textStorage?.setAttributedString(attr)
        view.identifier = NSUserInterfaceItemIdentifier(ChatBlockID.toolOutput(line.id))
        return view
    }

    private static func outputAttributed(_ line: ToolLine, lines: [String]) -> NSAttributedString {
        let mono = Theme.Font.mono(Theme.Chat.outputSize)
        let style = paragraphStyle(lineHeight: Theme.Chat.outputLineHeight)
        let attr = NSMutableAttributedString(string: lines.joined(separator: "\n"), attributes: [.font: mono, .foregroundColor: Theme.Color.soft, .paragraphStyle: style])
        if !line.command.isEmpty {
            let prefix = "$ " + line.command
            attr.addAttribute(.foregroundColor, value: Theme.Color.body, range: NSRange(location: 0, length: (prefix as NSString).length))
        }
        return attr
    }

    private static func hasDetail(_ line: ToolLine) -> Bool { Quiet.on || !line.command.isEmpty || !line.output.isEmpty }

    private static func isLineOpen(_ line: ToolLine, _ expanded: Set<String>) -> Bool {
        expanded.contains("\(line.id)#output") && hasDetail(line)
    }

    private static func showsAll(_ line: ToolLine, _ expanded: Set<String>) -> Bool { expanded.contains("\(line.id)#all") }

    private static func outputLines(_ output: String) -> [String] {
        guard !output.isEmpty else { return [] }
        var parts = output.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }).map(String.init)
        if parts.last == "" { parts.removeLast() }
        return parts
    }

    private static func outputLineCount(_ line: ToolLine) -> Int { outputLines(line.output).count }

    private static func shownOutputLines(_ line: ToolLine, _ expanded: Set<String>) -> [String] {
        let all = outputLines(line.output)
        if showsAll(line, expanded) { return all }
        return Array(all.prefix(Theme.Chat.outputPreviewLines))
    }

    private static func textLines(_ line: ToolLine, _ expanded: Set<String>) -> [String] {
        var lines: [String] = []
        if !line.command.isEmpty {
            lines.append(contentsOf: ("$ " + line.command).components(separatedBy: "\n"))
        }
        lines.append(contentsOf: shownOutputLines(line, expanded))
        return lines
    }

    private static func noteCount(_ line: ToolLine, _ expanded: Set<String>) -> Int {
        var count = 0
        if !showsAll(line, expanded) && outputLineCount(line) > Theme.Chat.outputPreviewLines { count += 1 }
        if line.outputCut { count += 1 }
        return count
    }

    // MARK: - Reasoning

    private static func activityRule(x: CGFloat = Theme.Chat.toolChevron / 2, y: CGFloat, height: CGFloat) -> NSView {
        let rule = BlockFlipView(frame: NSRect(x: x, y: y, width: 1, height: height))
        rule.wantsLayer = true
        rule.layer?.backgroundColor = Theme.Color.lineStrong.cgColor
        rule.setAccessibilityElement(false)
        return rule
    }

    private static var summaryIndent: CGFloat { Theme.Chat.toolChevron + Theme.Chat.toolGap }

    private static func reasoningHeight(_ reasoning: ReasoningRow, width: CGFloat, expanded: Set<String>, scale: CGFloat) -> CGFloat {
        let line = Theme.Chat.reasoningLineHeight * scale
        guard expanded.contains(reasoning.id), !reasoning.redacted, !reasoning.text.isEmpty else { return line }
        return line + wrappedHeight(reasoningAttributed(reasoning.text, scale: scale), width: max(1, width - summaryIndent))
    }

    private static func makeReasoning(
        _ reasoning: ReasoningRow, width: CGFloat, expanded: Set<String>, scale: CGFloat, notion: Bool, onAction: @escaping @MainActor (ChatListAction) -> Void
    ) -> NSView {
        let height = Theme.Chat.reasoningLineHeight * scale
        let font = Theme.Font.ui(Theme.Chat.reasoningSize * scale)
        let view = BlockFlipView(
            frame: NSRect(x: 0, y: 0, width: width, height: reasoningHeight(reasoning, width: width, expanded: expanded, scale: scale)))
        let enabled = !reasoning.redacted && !reasoning.text.isEmpty
        let open = enabled && expanded.contains(reasoning.id)
        let live = reasoning.isStreaming && !reasoning.redacted
        let toggle = HeadControl(id: ChatBlockID.reasoningToggle(reasoning.id))
        toggle.isEnabled = enabled
        toggle.onClick = { onAction(.toggle(reasoning.id)) }
        toggle.frame = NSRect(x: 0, y: 0, width: width, height: height)
        toggle.wantsLayer = true
        toggle.layer?.cornerRadius = Theme.Chat.toolHeadRadius
        if enabled {
            toggle.addSubview(disclosure(open: open, notion: notion, inset: 0, height: height))
            toggle.setAccessibilityExpanded(open)
        } else if live {
            let progress = spinner(Theme.Chat.toolSpinner)
            progress.frame.origin = NSPoint(x: (Theme.Chat.toolChevron - progress.frame.width) / 2, y: (height - progress.frame.height) / 2)
            progress.setAccessibilityElement(false)
            toggle.addSubview(progress)
        }
        let titleText = !enabled && !live && !reasoning.redacted ? "No summary provided" : reasoning.title
        let color = live ? Theme.Color.text : Theme.Color.soft
        let title = oneLineLabel(titleText, font: font, color: color, truncating: true)
        let titleX = enabled || live ? summaryIndent : 0
        title.frame = NSRect(x: titleX, y: (height - title.fittingSize.height) / 2,
                             width: max(0, min(title.fittingSize.width, width - titleX)), height: title.fittingSize.height)
        toggle.addSubview(title)
        toggle.hoverTitle = title
        toggle.restColor = color
        if live { animateActivity(title) }
        toggle.setAccessibilityLabel(titleText)
        if enabled && !open {
            let preview = oneLineLabel(reasoning.preview, font: font, color: Theme.Color.soft, truncating: true)
            let previewX = title.frame.maxX + Theme.Chat.reasoningGap
            preview.frame = NSRect(x: previewX, y: (height - preview.fittingSize.height) / 2, width: max(0, width - previewX), height: preview.fittingSize.height)
            toggle.addSubview(preview)
            toggle.setAccessibilityLabel(titleText + ", " + reasoning.preview)
        }
        view.addSubview(toggle)

        if open {
            view.addSubview(activityRule(y: height, height: view.frame.height - height))
            let attr = reasoningAttributed(reasoning.text, scale: scale)
            let frame = NSRect(x: summaryIndent, y: height, width: max(1, width - summaryIndent), height: view.frame.height - height)
            let text = selectableText(attr, frame: frame)
            view.addSubview(text)
        }
        return view
    }

    private static func selectableText(_ value: NSAttributedString, frame: NSRect) -> NSTextView {
        let text = NSTextView(frame: frame)
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.textContainerInset = .zero
        text.textContainer?.lineFragmentPadding = 0
        text.textContainer?.widthTracksTextView = true
        text.isHorizontallyResizable = false
        text.isVerticallyResizable = false
        text.textStorage?.setAttributedString(value)
        return text
    }

    private static func reasoningAttributed(_ text: String, scale: CGFloat) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: Theme.Font.ui(Theme.Chat.reasoningSize * scale),
            .foregroundColor: Theme.Color.soft,
            .paragraphStyle: paragraphStyle(lineHeight: Theme.Chat.reasoningTextLineHeight * scale),
        ])
    }

    /// The table replaces a streaming label on each delta. Synchronize its
    /// highlight to the media clock so typing never restarts the sweep.
    static func animateActivity(_ title: NSTextField) {
        let width = title.bounds.width
        guard Motion.moves, width > 0 else { return }
        title.wantsLayer = true
        let mask = CAGradientLayer()
        let dim = Theme.Color.text.withAlphaComponent(0.58).cgColor
        mask.colors = [dim, Theme.Color.text.cgColor, dim]
        mask.locations = [0.35, 0.5, 0.65]
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        mask.frame = title.bounds.insetBy(dx: -width, dy: 0)
        title.layer?.mask = mask
        let sweep = CABasicAnimation(keyPath: "transform.translation.x")
        sweep.fromValue = -width
        sweep.toValue = width
        sweep.duration = ChatAgentMark.turnDuration
        let now = CACurrentMediaTime()
        sweep.beginTime = now - now.truncatingRemainder(dividingBy: sweep.duration)
        sweep.repeatCount = .infinity
        mask.add(sweep, forKey: "activity")
    }

    // MARK: - Approval

    /// Card A945b. Every button of an approval card (Allow, Deny, a choice
    /// of part 5, an option of an engine question) off, with the reason.
    /// Its labels are text fields, not buttons: they stay as they are.
    private static func turnOffButtons(in view: NSView, reason: String) {
        for child in view.subviews {
            if let button = child as? NSButton {
                button.isEnabled = false
                button.alphaValue = Theme.Chat.approvalOffOpacity
                button.toolTip = reason
            } else {
                turnOffButtons(in: child, reason: reason)
            }
        }
    }

    private static func approvalHeight(_ approval: ApprovalRow, width: CGFloat, expanded: Set<String>) -> CGFloat {
        _ = expanded
        let summary = shownSummary(approval.summary)
        let inner = min(width, Theme.Chat.approvalMaxWidth) - 2 * (1 + Theme.Chat.approvalPadding)
        let boxTextWidth = inner - 2 * Theme.Chat.approvalBoxPaddingX
        var height = 2 * (1 + Theme.Chat.approvalPadding) + Theme.Chat.approvalTitleHeight
        if summary.detail != nil { height += Theme.Chat.approvalDetailTop + Theme.Chat.approvalDetailHeight }
        height += Theme.Chat.approvalBoxTop + 2 * Theme.Chat.approvalBoxPaddingY + approvalBoxHeight(summary, boxTextWidth: boxTextWidth)
        let notes = approvalNoteCount(summary, boxTextWidth: boxTextWidth)
        if notes > 0 { height += Theme.Chat.approvalNoteTop + CGFloat(notes) * Theme.Chat.approvalNoteHeight }
        height += Theme.Chat.approvalButtonsTop
        if approval.buttons.isEmpty, let question = approval.engineQuestion {
            height += ceil(engineButtons(question, width: inner).fittingSize.height)
        } else {
            height += approvalPlaces(approval.buttons, inner: inner).last?.frame.maxY ?? 0
            if !approval.buttons.isEmpty, approval.denyNote != nil {
                height += Theme.Chat.approvalDenyNoteTop + Theme.Chat.approvalNoteHeight
            }
        }
        return height
    }

    /// Card A912. The approval card in the web's look (503 to 531): at most
    /// `approvalMaxWidth` wide, a warm wash from `orange` at 10.5 percent to
    /// 6 percent, a ring of `orange` at 20 percent and a warm shadow; the
    /// title in `text` after a warm dot, "on <machine>" in `soft`; the box on
    /// `approvalBoxFill` with no line; "Allow" a light pill at the left and
    /// "Deny" a plain word at the right end. No hint of the keys.
    private static func makeApproval(_ approval: ApprovalRow, width: CGFloat, expanded: Set<String>, host: HostChip?, notion: Bool, onAction: @escaping @MainActor (ChatListAction) -> Void) -> NSView {
        let summary = shownSummary(approval.summary)
        let height = approvalHeight(approval, width: width, expanded: expanded)
        let cardWidth = min(width, Theme.Chat.approvalMaxWidth)
        // The row is as wide as the column; the card sits at its left.
        let row = BlockFlipView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let card = BlockFlipView(frame: NSRect(x: 0, y: 0, width: cardWidth, height: height))
        let warm = Quiet.on ? Quiet.ask : notion ? NotionTone.orange.dot.rgb.color() : Theme.Chat.approvalWarm
        let radius = Theme.Chat.approvalRadius
        card.wantsLayer = true
        card.layer?.cornerRadius = radius
        card.layer?.borderWidth = 1
        card.layer?.borderColor = warm.withAlphaComponent(0.2).cgColor
        // The wash is laid on the chat's color, so the card is opaque. The
        // web's warm shadow under the card (506) is not drawn: a row of the
        // list draws nothing outside its bounds.
        let top = Theme.mix(warm, Theme.Color.bg, notion ? NotionTone.orange.wash.alpha : 0.105)
        let wash = WashView(frame: card.bounds, top: top, bottom: notion ? top : Theme.mix(warm, Theme.Color.bg, 0.06), radius: radius)
        card.addSubview(wash)
        if Quiet.on {
            // The quiet design: a plain card, and only its dot has the color of what waits.
            wash.isHidden = true
            card.layer?.borderColor = Theme.Color.line.cgColor
            card.layer?.backgroundColor = Theme.mix(Theme.Color.text, Theme.Color.bg, 0.03).cgColor
        }
        row.addSubview(card)

        let inset = 1 + Theme.Chat.approvalPadding
        let inner = cardWidth - 2 * inset
        var y = inset

        // The title line: a warm dot with a soft ring, the title, the machine.
        let titleHeight = Theme.Chat.approvalTitleHeight
        let dotSize = Theme.Chat.approvalIcon
        let ring = Theme.Chat.approvalDotRing
        let halo = BlockFlipView(frame: NSRect(x: inset - ring, y: y + (titleHeight - dotSize) / 2 - ring, width: dotSize + 2 * ring, height: dotSize + 2 * ring))
        halo.wantsLayer = true
        halo.layer?.cornerRadius = halo.frame.width / 2
        halo.layer?.backgroundColor = warm.withAlphaComponent(Quiet.on ? 0 : 0.18).cgColor
        let dot = BlockFlipView(frame: NSRect(x: ring, y: ring, width: dotSize, height: dotSize))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = dotSize / 2
        dot.layer?.backgroundColor = warm.cgColor
        halo.addSubview(dot)
        card.addSubview(halo)

        var x = inset + dotSize + Theme.Chat.approvalTitleGap
        let title = oneLineLabel(summary.title, font: Theme.Font.ui(Theme.Chat.approvalTitleSize, .medium), color: Theme.Color.text, truncating: true, tooltip: summary.title)
        let titleWidth = min(title.fittingSize.width, inset + inner - x)
        title.frame = NSRect(x: x, y: y + (titleHeight - title.fittingSize.height) / 2, width: titleWidth, height: title.fittingSize.height)
        card.addSubview(title)
        x += titleWidth + Theme.Chat.approvalTitleGap
        if let host {
            // Card A925. The machine gives way first, cut with "…" at its
            // end. With no room for "on" and a first letter of it, it is
            // left out, never shown as "o…"; the title's tooltip names it.
            let font = Theme.Font.ui(Theme.Chat.approvalTitleSize)
            let room = inset + inner - x
            let name = oneLineLabel("on \(host.name)", font: font, color: Theme.Chat.approvalWarmSoft, truncating: true)
            let shortest = oneLineLabel("on \(host.name.prefix(1))…", font: font, color: Theme.Chat.approvalWarmSoft).fittingSize.width
            if room >= min(name.fittingSize.width, shortest) {
                if room < name.fittingSize.width { name.toolTip = name.stringValue }
                name.frame = NSRect(x: x, y: y + (titleHeight - name.fittingSize.height) / 2, width: min(name.fittingSize.width, room), height: name.fittingSize.height)
                card.addSubview(name)
            } else {
                title.toolTip = "\(summary.title) \(name.stringValue)"
            }
        }
        y += titleHeight

        if let detail = summary.detail {
            y += Theme.Chat.approvalDetailTop
            let label = oneLineLabel(detail, font: Theme.Font.ui(Theme.Chat.approvalDetailSize), color: Theme.Color.soft, truncating: true, tooltip: detail)
            label.frame = NSRect(x: inset, y: y + (Theme.Chat.approvalDetailHeight - label.fittingSize.height) / 2, width: inner, height: label.fittingSize.height)
            label.identifier = NSUserInterfaceItemIdentifier(ChatBlockID.approvalDetail(approval.requestID))
            card.addSubview(label)
            y += Theme.Chat.approvalDetailHeight
        }

        y += Theme.Chat.approvalBoxTop
        let boxTextWidth = inner - 2 * Theme.Chat.approvalBoxPaddingX
        let boxHeight = approvalBoxHeight(summary, boxTextWidth: boxTextWidth)
        let box = BlockFlipView(frame: NSRect(x: inset, y: y, width: inner, height: 2 * Theme.Chat.approvalBoxPaddingY + boxHeight))
        box.wantsLayer = true
        box.layer?.backgroundColor = Theme.Chat.approvalBoxFill.cgColor
        box.layer?.cornerRadius = Theme.Chat.approvalBoxRadius
        card.addSubview(box)
        let laidOut = approvalLaidOutLines(summary, boxTextWidth: boxTextWidth)
        box.addSubview(approvalBoxScroll(summary, requestID: approval.requestID, laidOut: laidOut, boxTextWidth: boxTextWidth, boxHeight: boxHeight))
        y += 2 * Theme.Chat.approvalBoxPaddingY + boxHeight

        if approvalNoteCount(summary, boxTextWidth: boxTextWidth) > 0 {
            y += Theme.Chat.approvalNoteTop
            if laidOut > Theme.Chat.approvalBoxMaxLines {
                y = addNote(card, at: y, text: "\(laidOut) lines: scroll to read all", color: Theme.Color.mute, id: ChatBlockID.approvalLinesNote(approval.requestID))
            }
            if summary.hasHiddenSpace {
                y = addNote(card, at: y, text: hiddenSpaceNote, color: Theme.Color.orange, id: ChatBlockID.approvalSpaceNote(approval.requestID))
            }
            if summary.inputCut {
                y = addNote(card, at: y, text: inputCutNote, color: Theme.Color.orange, id: ChatBlockID.approvalCutNote(approval.requestID))
            }
            if summary.needsNewerApp {
                y = addNote(card, at: y, text: needsNewerApp, color: Theme.Color.orange, id: ChatBlockID.approvalNewerNote(approval.requestID))
            }
        }

        if !approval.buttons.isEmpty {
            addPartFiveButtons(approval, to: card, at: y, inner: inner, onAction: onAction)
            return row
        }
        y += Theme.Chat.approvalButtonsTop
        if let question = approval.engineQuestion {
            addEngineButtons(question, to: card, x: inset, y: y, width: inner, inputCut: summary.inputCut, onAction: onAction)
            return row
        }
        let places = approvalPlaces([], inner: inner)
        let allow = approvalButton(places[0], id: ChatBlockID.allow(approval.requestID), x: inset, y: y) {
            onAction(.answer(requestID: approval.requestID, allow: true))
        }
        if summary.inputCut {
            allow.isEnabled = false
            allow.alphaValue = Theme.Chat.approvalOffOpacity
        }
        card.addSubview(allow)
        let deny = approvalButton(places[1], id: ChatBlockID.deny(approval.requestID), x: inset, y: y) {
            onAction(.answer(requestID: approval.requestID, allow: false))
        }
        card.addSubview(deny)
        return row
    }

    /// The text of the box of a card, in its scroll view: see step 3 of the
    /// approval card in the doc comment of `ChatBlockViews`.
    private static func approvalBoxScroll(_ summary: ApprovalSummary, requestID: String, laidOut: Int, boxTextWidth: CGFloat, boxHeight: CGFloat) -> NSScrollView {
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: boxTextWidth, height: CGFloat(max(laidOut, 1)) * Theme.Chat.approvalBoxLineHeight))
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.textContainerInset = .zero
        text.textContainer?.lineFragmentPadding = 0
        text.textContainer?.widthTracksTextView = true
        text.isHorizontallyResizable = false
        text.isVerticallyResizable = true
        text.maxSize = NSSize(width: boxTextWidth, height: 1_000_000)
        text.textStorage?.setAttributedString(approvalBoxAttributed(summary))
        text.identifier = NSUserInterfaceItemIdentifier(ChatBlockID.approvalBox(requestID))
        let scroll = NSScrollView(frame: NSRect(x: Theme.Chat.approvalBoxPaddingX, y: Theme.Chat.approvalBoxPaddingY, width: boxTextWidth, height: boxHeight))
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.contentView.drawsBackground = false
        scroll.documentView = text
        return scroll
    }

    /// Card A38. Adds the buttons of a card of part 5 and its deny note,
    /// starting at `y` (the end of the notes, or of the box), and no hint.
    private static func addPartFiveButtons(_ approval: ApprovalRow, to card: NSView, at y: CGFloat, inner: CGFloat, onAction: @escaping @MainActor (ChatListAction) -> Void) {
        let inset = 1 + Theme.Chat.approvalPadding
        let top = y + Theme.Chat.approvalButtonsTop
        let places = approvalPlaces(approval.buttons, inner: inner)
        let requestID = approval.requestID
        for (button, place) in zip(approval.buttons, places) {
            let isAllow = button.style == .allow
            let view = approvalButton(place, id: ChatBlockID.choice(requestID, button.id), x: inset, y: top) {
                onAction(.choose(requestID: requestID, answer: button.answer))
            }
            if isAllow, approval.summary.inputCut {
                view.isEnabled = false
                view.alphaValue = Theme.Chat.approvalOffOpacity
            }
            card.addSubview(view)
        }
        guard let text = approval.denyNote else { return }
        let firstDeny = zip(approval.buttons, places).first { $0.0.style == .deny }
        let noteX = firstDeny?.1.frame.minX ?? 0
        let note = noteLabel(text, color: Theme.Color.mute, room: inner - noteX)
        let noteY = top + (places.last?.frame.maxY ?? 0) + Theme.Chat.approvalDenyNoteTop
        note.frame.origin = NSPoint(x: inset + noteX, y: noteY)
        note.identifier = NSUserInterfaceItemIdentifier(ChatBlockID.denyNote(requestID))
        card.addSubview(note)
    }

    private struct ApprovalPlace {
        let frame: NSRect
        let title: NSAttributedString
        let fill: NSColor?
        let wrapped: NSSize?
    }

    /// One layout for measurement and drawing. The original pair keeps Deny on the right.
    private static func approvalPlaces(_ buttons: [ApprovalButton], inner: CGFloat) -> [ApprovalPlace] {
        let labels = buttons.isEmpty ? [("Allow", true), ("Deny", false)] : buttons.map { (ChatRows.mark($0.title), $0.style == .allow) }
        var places: [ApprovalPlace] = []
        var allowSeen = false
        var x: CGFloat = 0
        var y: CGFloat = 0
        let gap = Theme.Chat.approvalButtonGap
        for (text, allow) in labels {
            let (weight, color, fill, padding): (NSFont.Weight, NSColor, NSColor?, CGFloat)
            if !allow {
                (weight, color, fill, padding) = (Theme.Chat.approvalDenyWeight, Theme.Chat.approvalWarmSoft, nil, Theme.Chat.approvalDenyPaddingX)
            } else if allowSeen {
                (weight, color, fill, padding) = (.regular, Theme.Color.text, Theme.Color.hover, Theme.Chat.approvalSecondaryPaddingX)
            } else {
                allowSeen = true
                (weight, color, fill, padding) = (Theme.Chat.approvalAllowWeight, Theme.Color.bg, Theme.Color.text, Theme.Chat.approvalAllowPaddingX)
            }
            let font = Theme.Font.ui(Theme.Chat.approvalButtonSize, weight)
            let title = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
            let natural = ceil(title.size().width)
            let wraps = natural + gap > inner || text.contains("\n")
            let width = max(0, wraps ? inner : min(inner, natural + 2 * padding))
            var height = Theme.Chat.approvalButtonHeight
            var wrapped: NSSize?
            if wraps {
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                title.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: title.length))
                let room = max(1, width - gap)
                let lines = ceil(wrappedHeight(title, width: room))
                height += max(0, lines - ceil(font.ascender - font.descender))
                wrapped = NSSize(width: room, height: lines)
            }
            if x > 0, x + width > inner {
                y = (places.last?.frame.maxY ?? 0) + gap
                x = 0
            }
            if buttons.isEmpty && !allow { x = max(0, inner - width) }
            let frame = NSRect(x: x, y: y, width: width, height: height)
            places.append(ApprovalPlace(frame: frame, title: title, fill: fill, wrapped: wrapped))
            x += width + gap
        }
        return places
    }

    /// The buttons of an engine question (CONTRACTS-4.md 11.5): the server
    /// and the options of the request, in place of "Allow" and
    /// "Deny". A button sends `.decide` with its option. With `inputCut`
    /// only "Deny" works, as on the card of the agent.
    private static func addEngineButtons(
        _ question: BNApprovalRequested, to card: NSView, x: CGFloat, y: CGFloat, width: CGFloat, inputCut: Bool,
        onAction: @escaping @MainActor (ChatListAction) -> Void
    ) {
        let buttons = engineButtons(question, width: width)
        let requestID = question.requestID
        buttons.onAnswer = { option in onAction(.decide(requestID: requestID, option: option)) }
        let height = ceil(buttons.fittingSize.height)
        // The fixed-width Allow once button can need some of the padding, even on its own row.
        let room = min(card.bounds.width, max(width, ceil(buttons.fittingSize.width)))
        buttons.frame = NSRect(x: x - (room - width) / 2, y: y, width: room, height: height)
        card.addSubview(buttons)
        buttons.layoutSubtreeIfNeeded()
        if inputCut {
            for id in [NestedRunID.allowOnce(requestID), NestedRunID.always(requestID)] {
                guard let control = control(in: buttons, id: id) else { continue }
                control.isEnabled = false
                control.alphaValue = Theme.Chat.approvalOffOpacity
            }
        }
    }

    /// The buttons of an engine question in rows that fit `width` (card A925).
    private static func engineButtons(_ question: BNApprovalRequested, width: CGFloat) -> EngineQuestionButtons {
        let buttons = EngineQuestionButtons(request: question)
        buttons.width = width
        return buttons
    }

    private static func control(in root: NSView, id: String) -> NSControl? {
        if let control = root as? NSControl, control.identifier?.rawValue == id { return control }
        for child in root.subviews {
            if let hit = control(in: child, id: id) { return hit }
        }
        return nil
    }

    private static func addNote(_ card: NSView, at y: CGFloat, text: String, color: NSColor, id: String) -> CGFloat {
        let inset = 1 + Theme.Chat.approvalPadding
        let note = noteLabel(text, color: color, room: card.frame.width - 2 * inset)
        note.frame.origin = NSPoint(x: inset, y: y)
        note.identifier = NSUserInterfaceItemIdentifier(id)
        card.addSubview(note)
        return y + Theme.Chat.approvalNoteHeight
    }

    /// A note of a card, `approvalNoteHeight` high and at most `room` wide.
    /// Card A925: a longer one is cut with "…" at its end, with its whole
    /// text as its tooltip.
    private static func noteLabel(_ text: String, color: NSColor, room: CGFloat) -> NSTextField {
        let note = oneLineLabel(text, font: Theme.Font.ui(Theme.Chat.approvalNoteSize), color: color, truncating: true)
        let width = note.fittingSize.width
        if room < width { note.toolTip = text }
        note.frame.size = NSSize(width: max(0, min(width, room)), height: Theme.Chat.approvalNoteHeight)
        return note
    }

    private static func approvalButton(_ place: ApprovalPlace, id: String, x: CGFloat, y: CGFloat, onClick: @escaping @MainActor () -> Void) -> BlockControl {
        let button = BlockControl(id: id)
        button.attributedTitle = place.title
        button.frame = place.frame.offsetBy(dx: x, dy: y)
        (button.cell as? PlainTitleCell)?.wrappedTitle = place.wrapped
        if let fill = place.fill {
            button.wantsLayer = true
            button.layer?.backgroundColor = fill.cgColor
            button.layer?.cornerRadius = Theme.Chat.approvalButtonRadius
            button.layer?.masksToBounds = true
        }
        button.onClick = onClick
        return button
    }

    private static func approvalLaidOutLines(_ summary: ApprovalSummary, boxTextWidth: CGFloat) -> Int {
        wrappedLineCount(approvalBoxAttributed(summary), width: boxTextWidth)
    }

    private static func approvalBoxHeight(_ summary: ApprovalSummary, boxTextWidth: CGFloat) -> CGFloat {
        let lines = approvalLaidOutLines(summary, boxTextWidth: boxTextWidth)
        let capped = max(1, min(lines, Theme.Chat.approvalBoxMaxLines))
        return CGFloat(capped) * Theme.Chat.approvalBoxLineHeight
    }

    private static func approvalNoteCount(_ summary: ApprovalSummary, boxTextWidth: CGFloat) -> Int {
        var count = 0
        if approvalLaidOutLines(summary, boxTextWidth: boxTextWidth) > Theme.Chat.approvalBoxMaxLines { count += 1 }
        if summary.hasHiddenSpace { count += 1 }
        if summary.inputCut { count += 1 }
        if summary.needsNewerApp { count += 1 }
        return count
    }

    /// What the card shows for a command approval of Codex. The engine sends
    /// its input as the JSON `{"command":…,"cwd":…}` and no other key
    /// (CONTRACTS-5.md 9.2, `tool_name` `shell`); the card shows "$ <command>"
    /// as the web does, with the script of `<shell> -lc <script>`, and the
    /// folder on the detail line ("in <cwd>", in full: the card does not know
    /// the workspace's folder). The row has no tool name, so the shape is the
    /// test: exactly these two keys, both text, under a title of a tool
    /// ("Use …"). Anything else, an extra key included, shows as it is, whole.
    ///
    /// Card A969. The parse gives back what the JSON escaped (ESC, a
    /// carriage return, a tab): the command and the folder are marked as
    /// `ChatRows` marks an input (`⟨U+001B⟩`), and the note of long runs of
    /// white space is for the text shown, not for the JSON.
    static func shownSummary(_ summary: ApprovalSummary) -> ApprovalSummary {
        guard !summary.boxIsCommand, summary.title.hasPrefix("Use "), let data = summary.box.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            Set(object.keys) == ["command", "cwd"],
            let command = object["command"] as? String, let cwd = object["cwd"] as? String
        else { return summary }
        var shown = summary
        let script = shellScript(of: command) ?? command
        shown.box = ChatRows.mark(script)
        shown.boxIsCommand = true
        shown.hasHiddenSpace = ChatRows.hiddenRuns(script) || ChatRows.hiddenRuns(cwd)
        let folder = cwd.isEmpty ? nil : "in \(ChatRows.mark(cwd))"
        shown.detail = [folder, summary.detail].compactMap { $0 }.joined(separator: " · ")
        if shown.detail?.isEmpty == true { shown.detail = nil }
        return shown
    }

    /// The script of `/bin/zsh`, `/bin/bash` or `/bin/sh` with `-lc` or `-c`
    /// and one more word, when `command` splits into exactly these three
    /// words with no doubt (quotes closed, nothing that a shell would expand
    /// or run outside a quote). Otherwise nil: the card shows the command as
    /// it came.
    static func shellScript(of command: String) -> String? {
        var words: [String] = []
        var word = ""
        var started = false
        var quote: Character?
        var escaped = false
        let unsafe = Set("|&;<>()$`*?[]{}~#!\n\r")
        for char in command {
            if escaped {
                // In double quotes only these four stay escaped; any other keeps its backslash.
                if quote == "\"", !"\\\"$`".contains(char) { word.append("\\") }
                word.append(char)
                escaped = false
            } else if quote == "'" {
                if char == "'" { quote = nil } else { word.append(char) }
            } else if quote == "\"" {
                if char == "\"" {
                    quote = nil
                } else if char == "\\" {
                    escaped = true
                } else if char == "$" || char == "`" {
                    return nil
                } else {
                    word.append(char)
                }
            } else if char == "'" || char == "\"" {
                quote = char
                started = true
            } else if char == "\\" {
                escaped = true
                started = true
            } else if char == " " {
                if started {
                    words.append(word)
                    word = ""
                    started = false
                }
            } else if unsafe.contains(char) || char == "\t" {
                return nil
            } else {
                word.append(char)
                started = true
            }
        }
        if started { words.append(word) }
        guard quote == nil, !escaped, words.count == 3, ["/bin/zsh", "/bin/bash", "/bin/sh"].contains(words[0]),
            words[1] == "-lc" || words[1] == "-c"
        else { return nil }
        return words[2]
    }

    private static func approvalBoxAttributed(_ summary: ApprovalSummary) -> NSAttributedString {
        let mono = Theme.Font.mono(Theme.Chat.approvalBoxSize)
        let style = paragraphStyle(lineHeight: Theme.Chat.approvalBoxLineHeight)
        let result = NSMutableAttributedString()
        func append(_ text: String, _ color: NSColor) {
            result.append(NSAttributedString(string: text, attributes: [.font: mono, .foregroundColor: color, .paragraphStyle: style]))
        }
        // The web's prompt is the warm color of the card, softened (518).
        if summary.boxIsCommand { append("$ ", Theme.Chat.approvalWarm.withAlphaComponent(0.75)) }
        append(summary.box, Theme.Color.text)
        if let body = summary.body { append("\n\n" + body, Theme.Color.soft) }
        return result
    }

    // MARK: - Text measuring

    private static func paragraphStyle(lineHeight: CGFloat) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        return style
    }

    private static func withTextKit<T>(_ text: NSAttributedString, width: CGFloat, _ body: (NSLayoutManager, NSTextContainer) -> T) -> T {
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        return body(layout, container)
    }

    private static func wrappedHeight(_ text: NSAttributedString, width: CGFloat) -> CGFloat {
        withTextKit(text, width: width) { layout, container in
            layout.ensureLayout(for: container)
            return layout.usedRect(for: container).height
        }
    }

    private static func wrappedLineCount(_ text: NSAttributedString, width: CGFloat) -> Int {
        withTextKit(text, width: width) { layout, container in
            layout.ensureLayout(for: container)
            var count = 0
            var index = 0
            while index < layout.numberOfGlyphs {
                var range = NSRange(location: 0, length: 0)
                _ = layout.lineFragmentRect(forGlyphAt: index, effectiveRange: &range)
                if range.length == 0 { break }
                count += 1
                index = NSMaxRange(range)
            }
            return count
        }
    }

    private static func unwrappedWidth(_ text: NSAttributedString) -> CGFloat {
        withTextKit(text, width: 1_000_000) { layout, container in
            layout.ensureLayout(for: container)
            return layout.usedRect(for: container).width
        }
    }

    // MARK: - Small views

    private static func oneLineLabel(_ text: String, font: NSFont, color: NSColor, truncating: Bool = false, tooltip: String? = nil) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = font
        field.textColor = color
        field.maximumNumberOfLines = 1
        field.lineBreakMode = truncating ? .byTruncatingTail : .byClipping
        field.isEditable = false
        field.isSelectable = false
        field.isBezeled = false
        field.drawsBackground = false
        field.cell?.usesSingleLineMode = true
        field.toolTip = tooltip
        field.frame.size = field.fittingSize
        return field
    }

    private static func symbol(_ name: String, size: CGFloat, color: NSColor) -> NSImageView {
        let view = NSImageView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        view.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .regular))
        view.contentTintColor = color
        view.imageScaling = .scaleProportionallyDown
        return view
    }

    private static func spinner(_ size: CGFloat) -> NSProgressIndicator {
        let indicator = NSProgressIndicator(frame: NSRect(x: 0, y: 0, width: size, height: size))
        indicator.style = .spinning
        indicator.controlSize = .small
        indicator.isIndeterminate = true
        indicator.usesThreadedAnimation = false
        if Motion.moves { indicator.startAnimation(nil) }
        return indicator
    }
}

/// A view whose y grows downwards, so the parts lay out from the top.
@MainActor
private class BlockFlipView: NSView {
    override var isFlipped: Bool { true }
}

/// A control without a border. A click calls `onClick` and changes nothing.
@MainActor
private class BlockControl: NSButton {
    var onClick: (@MainActor () -> Void)?

    // The title is drawn as it was set, also when the control is off: AppKit
    // would grey it, and "Allow" on its white pill then could not be read
    // (the lead, after the merge of A20). `alphaValue` shows that it is off.
    override class var cellClass: AnyClass? {
        get { PlainTitleCell.self }
        set {}
    }

    init(id: String) {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(id)
        isBordered = false
        bezelStyle = .regularSquare
        title = ""
        imagePosition = .noImage
        setButtonType(.momentaryChange)
        target = self
        action = #selector(fire)
        focusRingType = .none
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("BlockControl is made in code") }

    @objc private func fire() { onClick?() }

    override var isFlipped: Bool { true }
}

/// The head of a group: the title is `text` while the pointer is over it.
@MainActor
private final class HeadControl: BlockControl {
    var drawsHoverBackground = true
    var hoverTitle: NSTextField?
    var hoverSymbol: NSImageView?
    var restingImage: NSImage?
    var hoveringImage: NSImage?
    /// The title's color while the pointer is not over the head.
    var restColor = Theme.Color.mute

    // The title, symbol and chip belong to the button. Verified file links are siblings.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { setHover(isEnabled) }
    override func mouseExited(with event: NSEvent) { setHover(false) }

    private func setHover(_ on: Bool) {
        if drawsHoverBackground {
            layer?.backgroundColor = on ? Theme.Chat.toolHeadHover.cgColor : NSColor.clear.cgColor
        }
        hoverTitle?.textColor = on ? Theme.Color.text : restColor
        hoverSymbol?.image = on ? hoveringImage : restingImage
    }
}

/// Card A912. The warm wash of a waiting approval card: a gradient from
/// `top` to `bottom`, in the card's corners.
@MainActor
private final class WashView: NSView {
    private let gradient = CAGradientLayer()

    init(frame: NSRect, top: NSColor, bottom: NSColor, radius: CGFloat) {
        super.init(frame: frame)
        gradient.colors = [top.cgColor, bottom.cgColor]
        gradient.cornerRadius = radius
        // The layer of a flipped view is flipped too: its first color is at its top.
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
        wantsLayer = true
    }

    override func makeBackingLayer() -> CALayer { gradient }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("WashView is made in code") }

    override var isFlipped: Bool { true }

    /// The wash takes no click: the parts of the card are over it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Draws the attributed title as it is, centered, in every state.
private final class PlainTitleCell: NSButtonCell {
    var wrappedTitle: NSSize?

    override func drawTitle(_ title: NSAttributedString, withFrame frame: NSRect, in controlView: NSView) -> NSRect {
        let own = attributedTitle
        let size = wrappedTitle ?? own.size()
        let rect = NSRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
        own.draw(in: rect)
        return rect
    }
}

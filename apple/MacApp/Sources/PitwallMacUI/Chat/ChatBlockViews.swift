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
///    button (CONTRACTS-3.md section 14, decision 17). A request of part 5
///    has other buttons: see "The buttons of part 5".
///
///    An engine question (`engineQuestion` is set, CONTRACTS-4.md 11.5) has
///    an `EngineQuestionButtons` in place of these two, as wide as the
///    card inside its padding and as high as its `fittingSize`: the server
///    of the request (the title is the top line of the card), then "Allow once", "Always" and
///    "Deny", only those of its options. A click sends
///    `.decide(requestID: requestID, option: option)`. With
///    `summary.inputCut`, "Allow once" and "Always" are not enabled and
///    have the opacity `approvalOffOpacity`.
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
/// **The buttons of part 5 (card A38).** A row with `buttons` (a request
/// of part 5, CONTRACTS-5.md 18.3) has, in the place of step 5 and step 6:
/// - `approvalButtonsTop`, then one button for each entry of `buttons`, in
///   order, from the left, `approvalButtonGap` apart, `approvalButtonHeight`
///   high, round at both ends. A button has the identifier
///   `choice(requestID, button.id)` and its `title`. The style `.allow` is
///   the look of "Allow" (`Theme.Color.text` behind, the title in
///   `approvalAllowWeight` in `bg`, `approvalAllowPaddingX` at each side);
///   `.deny` is the look of "Deny" (nothing behind, `approvalDenyWeight` in
///   `soft`, `approvalDenyPaddingX`). A title is never cut. A click sends
///   `.choose(requestID: requestID, answer: button.answer)`.
/// - With `summary.inputCut`, every button of the style `.allow` is not
///   enabled and has the opacity `approvalOffOpacity`; the buttons of the
///   style `.deny` work.
/// - When a button would reach past the inner right edge of the card, it
///   starts a new row at the left, `approvalButtonGap` under the row
///   before. A button that is wider than the inner width alone is on a
///   row of its own, as wide as it is.
/// - With a `denyNote`: `approvalDenyNoteTop` under the last row of
///   buttons, a label of one line with the identifier
///   `denyNote(requestID)`, `approvalNoteHeight` high, in
///   `Theme.Font.ui(approvalNoteSize)`, `mute`, starting at the left edge
///   of the first button of the style `.deny` (at the inner left edge when
///   none has it).
/// - No hint, also on the first card: the hint of the keys is for the two
///   buttons of part 3.
/// - The `description` of the request (the reason of the agent) is the
///   `detail` line of step 2, as for every tool: `ApprovalSummary` already
///   puts it there.
///
/// So such a card is as high as a card of part 3, with the height of the
/// line of buttons replaced by `approvalButtonsTop` + the rows times
/// `approvalButtonHeight` + (rows - 1) times `approvalButtonGap`, + with a
/// note `approvalDenyNoteTop` + `approvalNoteHeight`.
///
/// So the height of a card is 2 times (1 + `approvalPadding`) +
/// `approvalTitleHeight` + with a detail `approvalDetailTop` +
/// `approvalDetailHeight` + `approvalBoxTop` + 2 times `approvalBoxPaddingY`
/// + `approvalBoxLineHeight` times the lines that the box shows (from 1 to
/// `approvalBoxMaxLines`) + for the notes, when there is one,
/// `approvalNoteTop` + `approvalNoteHeight` times their count +
/// `approvalButtonsTop` + `approvalButtonHeight` (for an engine question:
/// the height of its `EngineQuestionButtons`).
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
        switch row {
        case .tools(let tools):
            return makeTools(tools, width: width, expanded: expanded, onAction: onAction)
        case .reasoning(let reasoning):
            return makeReasoning(reasoning, width: width, expanded: expanded, onAction: onAction)
        case .approval(let approval):
            return makeApproval(approval, width: width, expanded: expanded, host: host, onAction: onAction)
        default:
            return BlockFlipView(frame: NSRect(x: 0, y: 0, width: width, height: 0))
        }
    }

    /// The height of the view of `makeView` for the same row, width and
    /// set, exactly: the list caches it. Text is measured with the font,
    /// the width and the line height that the view uses. 0 for a row of
    /// another kind.
    public static func height(for row: ChatRow, width: CGFloat, expanded: Set<String>) -> CGFloat {
        switch row {
        case .tools(let tools):
            return toolsHeight(tools, expanded: expanded)
        case .reasoning(let reasoning):
            return reasoningHeight(reasoning, width: width, expanded: expanded)
        case .approval(let approval):
            return approvalHeight(approval, width: width, expanded: expanded)
        default:
            return 0
        }
    }

    // MARK: - Tool calls

    private static func toolsHeight(_ tools: ToolsRow, expanded: Set<String>) -> CGFloat {
        guard expanded.contains(tools.id) else { return Theme.Chat.toolHeadHeight }
        var height = Theme.Chat.toolHeadHeight + Theme.Chat.toolLinesTop + 2 * Theme.Chat.toolBoxPaddingY + CGFloat(tools.lines.count) * Theme.Chat.toolLineHeight
        for line in tools.lines where isLineOpen(line, expanded) {
            height += detailHeight(line, expanded)
        }
        return height
    }

    private static func makeTools(_ tools: ToolsRow, width: CGFloat, expanded: Set<String>, onAction: @escaping @MainActor (ChatListAction) -> Void) -> NSView {
        let view = BlockFlipView(frame: NSRect(x: 0, y: 0, width: width, height: toolsHeight(tools, expanded: expanded)))
        let open = expanded.contains(tools.id)

        let head = HeadControl(id: ChatBlockID.toolsToggle(tools.id))
        head.onClick = { onAction(.toggle(tools.id)) }
        // Card A912. In the web's look the head reaches out of the column at
        // its left, and its chevron stands in line with the text (456).
        let inset = Theme.Chat.toolHeadInset
        head.frame = NSRect(x: -inset, y: 0, width: width + inset, height: Theme.Chat.toolHeadHeight)
        head.wantsLayer = true
        head.layer?.cornerRadius = Theme.Chat.toolHeadRadius
        layoutHead(head, tools: tools, open: open)
        view.addSubview(head)

        guard open else { return view }

        let web = Theme.Chat.webLook
        var lineX = Theme.Chat.toolRuleLeft + Theme.Chat.toolRuleIndent
        var linesTop = Theme.Chat.toolHeadHeight + Theme.Chat.toolLinesTop
        if web {
            // The web's open group: its lines in a soft box (470).
            let box = BlockFlipView(frame: NSRect(x: 0, y: linesTop, width: width, height: view.frame.height - linesTop))
            box.wantsLayer = true
            box.layer?.backgroundColor = Theme.Chat.toolBox.cgColor
            box.layer?.cornerRadius = Theme.Chat.toolBoxRadius
            view.addSubview(box)
            lineX = Theme.Chat.toolBoxPaddingX
            linesTop += Theme.Chat.toolBoxPaddingY
        } else {
            let rule = BlockFlipView(frame: NSRect(x: Theme.Chat.toolRuleLeft, y: linesTop, width: 1, height: CGFloat(tools.lines.count) * Theme.Chat.toolLineHeight))
            rule.wantsLayer = true
            rule.layer?.backgroundColor = Theme.Color.line.cgColor
            view.addSubview(rule)
        }
        let lineWidth = web ? width - 2 * lineX : width - lineX

        let column = verbColumn(tools.lines)
        var y = linesTop
        for line in tools.lines {
            let row = makeToolLine(line, column: column, width: lineWidth, onAction: onAction)
            row.frame.origin = NSPoint(x: lineX, y: y)
            view.addSubview(row)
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

    private static func layoutHead(_ head: HeadControl, tools: ToolsRow, open: Bool) {
        let height = Theme.Chat.toolHeadHeight
        let inset = Theme.Chat.toolHeadInset
        let chevron = symbol(open ? "chevron.down" : "chevron.right", size: Theme.Chat.toolChevron, color: Theme.Color.mute)
        chevron.frame.origin = NSPoint(x: inset, y: (height - chevron.frame.height) / 2)
        head.addSubview(chevron)

        // The web's title is `soft` (456), design 15's `mute`; both are `text` under the pointer.
        let rest = Theme.Chat.webLook ? Theme.Color.soft : Theme.Color.mute
        let title = oneLineLabel(tools.title, font: Theme.Font.ui(Theme.Chat.toolSize), color: rest)
        let titleWidth = title.fittingSize.width
        title.frame = NSRect(x: inset + Theme.Chat.toolChevron + Theme.Chat.toolGap, y: (height - title.fittingSize.height) / 2, width: titleWidth, height: title.fittingSize.height)
        head.addSubview(title)
        head.hoverTitle = title
        head.restColor = rest

        if let status = headStatus(tools) {
            status.frame.origin = NSPoint(x: head.frame.width - status.frame.width, y: (height - status.frame.height) / 2)
            head.addSubview(status)
        }
    }

    private static func headStatus(_ tools: ToolsRow) -> NSView? {
        let headHeight = Theme.Chat.toolHeadHeight
        let container = BlockFlipView(frame: NSRect(x: 0, y: 0, width: 0, height: headHeight))
        var x: CGFloat = 0
        func add(_ sub: NSView) {
            sub.frame.origin = NSPoint(x: x, y: (headHeight - sub.frame.height) / 2)
            container.addSubview(sub)
            x += sub.frame.width
        }
        if tools.lines.count == 1 {
            switch tools.lines[0].status {
            case .running:
                add(spinner(Theme.Chat.toolSpinner))
            case .done:
                add(symbol("checkmark", size: Theme.Chat.toolCheck, color: Theme.Color.add))
                x += Theme.Chat.toolCheckGap
                // The web's check is green and its word quiet (461).
                add(oneLineLabel("done", font: Theme.Font.ui(Theme.Chat.toolStatusSize), color: Theme.Chat.webLook ? Theme.Color.mute : Theme.Color.add))
            case .failed, .declined:
                add(oneLineLabel(tools.lines[0].status.label, font: Theme.Font.ui(Theme.Chat.toolStatusSize), color: Theme.Color.del))
            case .cancelled:
                add(oneLineLabel(tools.lines[0].status.label, font: Theme.Font.ui(Theme.Chat.toolStatusSize), color: Theme.Color.mute))
            case .waiting:
                add(oneLineLabel(tools.lines[0].status.label, font: Theme.Font.ui(Theme.Chat.toolStatusSize), color: Theme.Color.orange))
            }
        } else if tools.failed > 0 {
            add(oneLineLabel("\(tools.failed) failed", font: Theme.Font.ui(Theme.Chat.toolStatusSize), color: Theme.Color.del))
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

    private static func makeToolLine(_ line: ToolLine, column: CGFloat, width: CGFloat, onAction: @escaping @MainActor (ChatListAction) -> Void) -> NSView {
        let height = Theme.Chat.toolLineHeight
        let control = BlockControl(id: ChatBlockID.toolLine(line.id))
        control.isEnabled = hasDetail(line)
        control.onClick = { onAction(.toggle("\(line.id)#output")) }
        control.frame = NSRect(x: 0, y: 0, width: width, height: height)
        control.wantsLayer = true

        let verb = oneLineLabel(line.verb, font: Theme.Font.ui(Theme.Chat.toolSize), color: Theme.Color.mute)
        verb.frame = NSRect(x: 0, y: (height - verb.fittingSize.height) / 2, width: verb.fittingSize.width, height: verb.fittingSize.height)
        control.addSubview(verb)

        let status = lineStatus(line)
        let statusWidth = status?.frame.width ?? 0
        let name: NSTextField
        if Theme.Chat.webLook, line.isPath {
            // The web names a file by its name, in the interface font (418).
            let file = (line.name as NSString).lastPathComponent
            name = oneLineLabel(file.isEmpty ? line.name : file, font: Theme.Font.ui(Theme.Chat.toolPathSize), color: Theme.Color.text, truncating: true, tooltip: line.name)
        } else {
            let color = Theme.Chat.webLook ? Theme.Color.text : Theme.Color.body
            name = oneLineLabel(line.name, font: Theme.Font.mono(Theme.Chat.toolNameSize), color: color, truncating: true)
        }
        let nameX = column + Theme.Chat.toolLineGap
        let nameWidth = max(0, width - nameX - statusWidth - Theme.Chat.toolLineGap)
        name.frame = NSRect(x: nameX, y: (height - name.fittingSize.height) / 2, width: nameWidth, height: name.fittingSize.height)
        control.addSubview(name)

        if let status {
            status.frame.origin = NSPoint(x: width - status.frame.width, y: (height - status.frame.height) / 2)
            control.addSubview(status)
        }
        return control
    }

    private static func lineStatus(_ line: ToolLine) -> NSView? {
        if line.status == .running { return spinner(Theme.Chat.toolSpinner) }
        if Theme.Chat.webLook {
            // The web's line ends with its result in `mute` (427). A call
            // that went well says nothing more: only the other states speak.
            guard line.status != .done else { return nil }
            return oneLineLabel(line.status.label, font: Theme.Font.ui(Theme.Chat.toolMetaSize), color: lineColor(line.status))
        }
        let label = oneLineLabel(line.status.label, font: Theme.Font.mono(Theme.Chat.toolMetaSize), color: lineColor(line.status))
        return label
    }

    private static func lineColor(_ status: ToolLineStatus) -> NSColor {
        switch status {
        case .done, .cancelled: return Theme.Color.mute
        case .failed, .declined: return Theme.Color.del
        case .waiting: return Theme.Color.orange
        case .running: return Theme.Color.mute
        }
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

    private static func hasDetail(_ line: ToolLine) -> Bool { !line.command.isEmpty || !line.output.isEmpty }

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
        if !line.command.isEmpty { lines.append("$ " + line.command) }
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

    private static func reasoningHeight(_ reasoning: ReasoningRow, width: CGFloat, expanded: Set<String>) -> CGFloat {
        guard expanded.contains(reasoning.id), !reasoning.redacted, !reasoning.text.isEmpty else { return Theme.Chat.reasoningLineHeight }
        return Theme.Chat.reasoningLineHeight + wrappedHeight(reasoningAttributed(reasoning.text), width: width)
    }

    private static func makeReasoning(_ reasoning: ReasoningRow, width: CGFloat, expanded: Set<String>, onAction: @escaping @MainActor (ChatListAction) -> Void) -> NSView {
        let height = Theme.Chat.reasoningLineHeight
        let view = BlockFlipView(frame: NSRect(x: 0, y: 0, width: width, height: reasoningHeight(reasoning, width: width, expanded: expanded)))
        let open = expanded.contains(reasoning.id) && !reasoning.redacted && !reasoning.text.isEmpty

        let toggle = BlockControl(id: ChatBlockID.reasoningToggle(reasoning.id))
        toggle.isEnabled = !reasoning.redacted && !reasoning.text.isEmpty
        toggle.onClick = { onAction(.toggle(reasoning.id)) }
        toggle.frame = NSRect(x: 0, y: 0, width: width, height: height)

        // Card A912. The web's thought is a sentence with no icon (555):
        // "Thought." in `soft`, then the text in `mute`.
        let web = Theme.Chat.webLook
        var titleX: CGFloat = 0
        if !web {
            let icon = symbol("circle.dashed", size: Theme.Chat.reasoningIcon, color: Theme.Color.mute)
            icon.frame.origin = NSPoint(x: 0, y: (height - icon.frame.height) / 2)
            toggle.addSubview(icon)
            titleX = Theme.Chat.reasoningIcon + Theme.Chat.reasoningGap
        }

        let titleText = web && !reasoning.title.hasSuffix(".") ? reasoning.title + "." : reasoning.title
        let title = oneLineLabel(titleText, font: Theme.Font.ui(Theme.Chat.reasoningSize), color: web ? Theme.Color.soft : Theme.Color.mute)
        let titleWidth = title.fittingSize.width
        title.frame = NSRect(x: titleX, y: (height - title.fittingSize.height) / 2, width: titleWidth, height: title.fittingSize.height)
        toggle.addSubview(title)

        if !open {
            let preview = oneLineLabel(reasoning.preview, font: Theme.Font.ui(Theme.Chat.reasoningSize), color: web ? Theme.Color.mute : Theme.Color.faint, truncating: true)
            let previewX = titleX + titleWidth + Theme.Chat.reasoningGap
            preview.frame = NSRect(x: previewX, y: (height - preview.fittingSize.height) / 2, width: max(0, width - previewX), height: preview.fittingSize.height)
            toggle.addSubview(preview)
        }
        view.addSubview(toggle)

        if open {
            let attr = reasoningAttributed(reasoning.text)
            let textHeight = wrappedHeight(attr, width: width)
            let text = NSTextView(frame: NSRect(x: 0, y: height, width: width, height: textHeight))
            text.isEditable = false
            text.isSelectable = true
            text.drawsBackground = false
            text.textContainerInset = .zero
            text.textContainer?.lineFragmentPadding = 0
            text.textContainer?.widthTracksTextView = true
            text.isHorizontallyResizable = false
            text.isVerticallyResizable = false
            text.textStorage?.setAttributedString(attr)
            view.addSubview(text)
        }
        return view
    }

    private static func reasoningAttributed(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: Theme.Font.ui(Theme.Chat.reasoningSize),
            .foregroundColor: Theme.Color.mute,
            .paragraphStyle: paragraphStyle(lineHeight: Theme.Chat.reasoningTextLineHeight),
        ])
    }

    // MARK: - Approval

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
        if !approval.buttons.isEmpty {
            return height + partFiveButtonsHeight(approval, inner: inner)
        }
        height += Theme.Chat.approvalButtonsTop
        if let question = approval.engineQuestion {
            height += ceil(EngineQuestionButtons(request: question).fittingSize.height)
        } else {
            height += Theme.Chat.approvalButtonHeight
        }
        return height
    }

    private static func makeApproval(_ approval: ApprovalRow, width: CGFloat, expanded: Set<String>, host: HostChip?, onAction: @escaping @MainActor (ChatListAction) -> Void) -> NSView {
        if Theme.Chat.webLook { return makeWebApproval(approval, width: width, expanded: expanded, host: host, onAction: onAction) }
        let summary = shownSummary(approval.summary)
        let card = BlockFlipView(frame: NSRect(x: 0, y: 0, width: width, height: approvalHeight(approval, width: width, expanded: expanded)))
        card.wantsLayer = true
        card.layer?.backgroundColor = Theme.Color.surface.cgColor
        card.layer?.cornerRadius = Theme.Chat.approvalRadius
        card.layer?.borderWidth = 1
        card.layer?.borderColor = Theme.Chat.approvalWaitingBorder.cgColor

        let inset = 1 + Theme.Chat.approvalPadding
        let inner = width - 2 * inset
        var y = inset

        let titleHeight = Theme.Chat.approvalTitleHeight
        let icon = symbol("apple.terminal", size: Theme.Chat.approvalIcon, color: Theme.Color.orange)
        icon.frame.origin = NSPoint(x: inset, y: y + (titleHeight - icon.frame.height) / 2)
        card.addSubview(icon)

        var x = inset + Theme.Chat.approvalIcon + Theme.Chat.approvalTitleGap
        let title = oneLineLabel(summary.title + (host != nil ? " on" : ""), font: Theme.Font.ui(Theme.Chat.approvalTitleSize), color: Theme.Color.soft)
        title.frame = NSRect(x: x, y: y + (titleHeight - title.fittingSize.height) / 2, width: title.fittingSize.width, height: title.fittingSize.height)
        card.addSubview(title)
        x += title.fittingSize.width

        if let host {
            x += Theme.Chat.approvalTitleGap
            let dot = BlockFlipView(frame: NSRect(x: x, y: y + (titleHeight - Theme.Chat.approvalHostDot) / 2, width: Theme.Chat.approvalHostDot, height: Theme.Chat.approvalHostDot))
            dot.wantsLayer = true
            dot.layer?.cornerRadius = Theme.Chat.approvalHostDot / 2
            dot.layer?.backgroundColor = (NSColor(hexString: host.colorHex) ?? Theme.Color.mute).cgColor
            card.addSubview(dot)
            x += Theme.Chat.approvalHostDot + Theme.Chat.approvalHostGap
            let name = oneLineLabel(host.name, font: Theme.Font.ui(Theme.Chat.approvalTitleSize, .medium), color: Theme.Color.text)
            name.frame = NSRect(x: x, y: y + (titleHeight - name.fittingSize.height) / 2, width: name.fittingSize.width, height: name.fittingSize.height)
            card.addSubview(name)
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
        box.layer?.backgroundColor = Theme.Color.bg.cgColor
        box.layer?.cornerRadius = Theme.Chat.approvalBoxRadius
        box.layer?.borderWidth = 1
        box.layer?.borderColor = Theme.Color.line.cgColor
        card.addSubview(box)

        let laidOut = approvalLaidOutLines(summary, boxTextWidth: boxTextWidth)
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
        text.identifier = NSUserInterfaceItemIdentifier(ChatBlockID.approvalBox(approval.requestID))
        let scroll = NSScrollView(frame: NSRect(x: Theme.Chat.approvalBoxPaddingX, y: Theme.Chat.approvalBoxPaddingY, width: boxTextWidth, height: boxHeight))
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.contentView.drawsBackground = false
        scroll.documentView = text
        box.addSubview(scroll)
        y += 2 * Theme.Chat.approvalBoxPaddingY + boxHeight

        let noteCount = approvalNoteCount(summary, boxTextWidth: boxTextWidth)
        if noteCount > 0 {
            y += Theme.Chat.approvalNoteTop
            if laidOut > Theme.Chat.approvalBoxMaxLines {
                y = addNote(card, at: y, text: "\(laidOut) lines: scroll to read all", color: Theme.Color.mute, id: ChatBlockID.approvalLinesNote(approval.requestID))
            }
            if summary.hasHiddenSpace {
                y = addNote(card, at: y, text: "This command holds long runs of spaces.", color: Theme.Color.orange, id: ChatBlockID.approvalSpaceNote(approval.requestID))
            }
            if summary.inputCut {
                y = addNote(card, at: y, text: "The host cut this input: it is too long to show whole.", color: Theme.Color.orange, id: ChatBlockID.approvalCutNote(approval.requestID))
            }
        }

        if !approval.buttons.isEmpty {
            addPartFiveButtons(approval, to: card, at: y, inner: inner, onAction: onAction)
            return card
        }

        y += Theme.Chat.approvalButtonsTop
        if let question = approval.engineQuestion {
            addEngineButtons(question, to: card, x: inset, y: y, width: inner, inputCut: summary.inputCut, isFirst: approval.isFirst, onAction: onAction)
            return card
        }
        let allow = approvalButton("Allow", id: ChatBlockID.allow(approval.requestID), font: Theme.Font.ui(Theme.Chat.approvalButtonSize, Theme.Chat.approvalAllowWeight), color: Theme.Color.bg, fill: Theme.Color.text, paddingX: Theme.Chat.approvalAllowPaddingX) { onAction(.answer(requestID: approval.requestID, allow: true)) }
        if summary.inputCut {
            allow.isEnabled = false
            allow.alphaValue = Theme.Chat.approvalOffOpacity
        }
        allow.frame.origin = NSPoint(x: inset, y: y)
        card.addSubview(allow)

        let deny = approvalButton("Deny", id: ChatBlockID.deny(approval.requestID), font: Theme.Font.ui(Theme.Chat.approvalButtonSize, Theme.Chat.approvalDenyWeight), color: Theme.Color.soft, fill: nil, paddingX: Theme.Chat.approvalDenyPaddingX) { onAction(.answer(requestID: approval.requestID, allow: false)) }
        deny.frame.origin = NSPoint(x: inset + allow.frame.width + Theme.Chat.approvalButtonGap, y: y)
        card.addSubview(deny)

        if approval.isFirst, let hint = makeHint(inputCut: summary.inputCut) {
            hint.frame.origin = NSPoint(x: inset + inner - hint.frame.width, y: y + (Theme.Chat.approvalButtonHeight - hint.frame.height) / 2)
            card.addSubview(hint)
        }
        return card
    }

    /// Card A912. The approval card in the web's look (503 to 531): at most
    /// `approvalMaxWidth` wide, a warm wash from `orange` at 10.5 percent to
    /// 6 percent, a ring of `orange` at 20 percent and a warm shadow; the
    /// title in `text` after a warm dot, "on <machine>" in `soft`; the box on
    /// `approvalBoxFill` with no line; "Allow" a light pill at the left and
    /// "Deny" a plain word at the right end. No hint of the keys: Deny
    /// stands where it was. The parts and their heights are design 15's,
    /// so `approvalHeight` measures both.
    private static func makeWebApproval(_ approval: ApprovalRow, width: CGFloat, expanded: Set<String>, host: HostChip?, onAction: @escaping @MainActor (ChatListAction) -> Void) -> NSView {
        let summary = shownSummary(approval.summary)
        let height = approvalHeight(approval, width: width, expanded: expanded)
        let cardWidth = min(width, Theme.Chat.approvalMaxWidth)
        // The row is as wide as the column; the card sits at its left.
        let row = BlockFlipView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let card = BlockFlipView(frame: NSRect(x: 0, y: 0, width: cardWidth, height: height))
        let warm = Theme.Chat.approvalWarm
        let radius = Theme.Chat.approvalRadius
        card.wantsLayer = true
        card.layer?.cornerRadius = radius
        card.layer?.borderWidth = 1
        card.layer?.borderColor = warm.withAlphaComponent(0.2).cgColor
        // The wash is laid on the chat's color, so the card is opaque. The
        // web's warm shadow under the card (506) is not drawn: a row of the
        // list draws nothing outside its bounds.
        let wash = WashView(frame: card.bounds, top: Theme.mix(warm, Theme.Color.bg, 0.105), bottom: Theme.mix(warm, Theme.Color.bg, 0.06), radius: radius)
        card.addSubview(wash)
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
        halo.layer?.backgroundColor = warm.withAlphaComponent(0.18).cgColor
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
        if let host, x < inset + inner {
            let name = oneLineLabel("on \(host.name)", font: Theme.Font.ui(Theme.Chat.approvalTitleSize), color: Theme.Chat.approvalWarmSoft, truncating: true)
            name.frame = NSRect(x: x, y: y + (titleHeight - name.fittingSize.height) / 2, width: min(name.fittingSize.width, inset + inner - x), height: name.fittingSize.height)
            card.addSubview(name)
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
                y = addNote(card, at: y, text: "This command holds long runs of spaces.", color: Theme.Color.orange, id: ChatBlockID.approvalSpaceNote(approval.requestID))
            }
            if summary.inputCut {
                y = addNote(card, at: y, text: "The host cut this input: it is too long to show whole.", color: Theme.Color.orange, id: ChatBlockID.approvalCutNote(approval.requestID))
            }
        }

        if !approval.buttons.isEmpty {
            addPartFiveButtons(approval, to: card, at: y, inner: inner, onAction: onAction)
            return row
        }
        y += Theme.Chat.approvalButtonsTop
        if let question = approval.engineQuestion {
            addEngineButtons(question, to: card, x: inset, y: y, width: inner, inputCut: summary.inputCut, isFirst: approval.isFirst, onAction: onAction)
            return row
        }
        let allow = approvalButton("Allow", id: ChatBlockID.allow(approval.requestID), font: Theme.Font.ui(Theme.Chat.approvalButtonSize, Theme.Chat.approvalAllowWeight), color: Theme.Color.bg, fill: Theme.Color.text, paddingX: Theme.Chat.approvalAllowPaddingX) { onAction(.answer(requestID: approval.requestID, allow: true)) }
        if summary.inputCut {
            allow.isEnabled = false
            allow.alphaValue = Theme.Chat.approvalOffOpacity
        }
        allow.frame.origin = NSPoint(x: inset, y: y)
        card.addSubview(allow)
        let deny = approvalButton("Deny", id: ChatBlockID.deny(approval.requestID), font: Theme.Font.ui(Theme.Chat.approvalButtonSize, Theme.Chat.approvalDenyWeight), color: Theme.Chat.approvalWarmSoft, fill: nil, paddingX: Theme.Chat.approvalDenyPaddingX) { onAction(.answer(requestID: approval.requestID, allow: false)) }
        deny.frame.origin = NSPoint(x: max(allow.frame.maxX + Theme.Chat.approvalButtonGap, inset + inner - deny.frame.width), y: y)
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

    /// Card A38. The height of the buttons of a card of part 5, from the end
    /// of the notes (or of the box) to the inner edge of the border: see
    /// "The buttons of part 5" in the doc comment of `ChatBlockViews`.
    private static func partFiveButtonsHeight(_ approval: ApprovalRow, inner: CGFloat) -> CGFloat {
        let places = partFiveButtonPlaces(approval.buttons, inner: inner)
        let rows = CGFloat((places.last?.row ?? 0) + 1)
        var height = Theme.Chat.approvalButtonsTop + rows * Theme.Chat.approvalButtonHeight + (rows - 1) * Theme.Chat.approvalButtonGap
        if approval.denyNote != nil { height += Theme.Chat.approvalDenyNoteTop + Theme.Chat.approvalNoteHeight }
        return height
    }

    /// Card A38. Adds the buttons of a card of part 5 and its deny note,
    /// starting at `y` (the end of the notes, or of the box), and no hint.
    private static func addPartFiveButtons(_ approval: ApprovalRow, to card: NSView, at y: CGFloat, inner: CGFloat, onAction: @escaping @MainActor (ChatListAction) -> Void) {
        let inset = 1 + Theme.Chat.approvalPadding
        let top = y + Theme.Chat.approvalButtonsTop
        let places = partFiveButtonPlaces(approval.buttons, inner: inner)
        let requestID = approval.requestID
        let looks = partFiveLooks(approval.buttons)
        for ((button, place), look) in zip(zip(approval.buttons, places), looks) {
            let isAllow = button.style == .allow
            let view = approvalButton(
                button.title, id: ChatBlockID.choice(requestID, button.id), font: look.font, color: look.color, fill: look.fill, paddingX: look.paddingX
            ) { onAction(.choose(requestID: requestID, answer: button.answer)) }
            if isAllow, approval.summary.inputCut {
                view.isEnabled = false
                view.alphaValue = Theme.Chat.approvalOffOpacity
            }
            view.frame.origin = NSPoint(x: inset + place.x, y: top + CGFloat(place.row) * (Theme.Chat.approvalButtonHeight + Theme.Chat.approvalButtonGap))
            card.addSubview(view)
        }
        guard let text = approval.denyNote else { return }
        let firstDeny = zip(approval.buttons, places).first { $0.0.style == .deny }
        let rows = CGFloat((places.last?.row ?? 0) + 1)
        let note = oneLineLabel(text, font: Theme.Font.ui(Theme.Chat.approvalNoteSize), color: Theme.Color.mute)
        let noteY = top + rows * Theme.Chat.approvalButtonHeight + (rows - 1) * Theme.Chat.approvalButtonGap + Theme.Chat.approvalDenyNoteTop
        note.frame = NSRect(x: inset + (firstDeny?.1.x ?? 0), y: noteY, width: note.fittingSize.width, height: Theme.Chat.approvalNoteHeight)
        note.identifier = NSUserInterfaceItemIdentifier(ChatBlockID.denyNote(requestID))
        card.addSubview(note)
    }

    /// The row and the left edge (from the inner left edge) of each button.
    /// The look of each button of a card of part 5: "allow" is the light
    /// pill, "deny" a plain word. Card A912: in the web's look a second
    /// "allow" is the web's "Always allow", `hover` behind and `text`.
    private static func partFiveLooks(_ buttons: [ApprovalButton]) -> [(font: NSFont, color: NSColor, fill: NSColor?, paddingX: CGFloat)] {
        var allowSeen = false
        return buttons.map { button in
            guard button.style == .allow else {
                let quiet = Theme.Chat.webLook ? Theme.Chat.approvalWarmSoft : Theme.Color.soft
                return (Theme.Font.ui(Theme.Chat.approvalButtonSize, Theme.Chat.approvalDenyWeight), quiet, nil, Theme.Chat.approvalDenyPaddingX)
            }
            defer { allowSeen = true }
            if allowSeen, Theme.Chat.webLook {
                return (Theme.Font.ui(Theme.Chat.approvalButtonSize), Theme.Color.text, Theme.Color.hover, Theme.Chat.approvalSecondaryPaddingX)
            }
            return (Theme.Font.ui(Theme.Chat.approvalButtonSize, Theme.Chat.approvalAllowWeight), Theme.Color.bg, Theme.Color.text, Theme.Chat.approvalAllowPaddingX)
        }
    }

    private static func partFiveButtonPlaces(_ buttons: [ApprovalButton], inner: CGFloat) -> [(row: Int, x: CGFloat)] {
        var places: [(row: Int, x: CGFloat)] = []
        var row = 0
        var x: CGFloat = 0
        for (button, look) in zip(buttons, partFiveLooks(buttons)) {
            let width = ceil((button.title as NSString).size(withAttributes: [.font: look.font]).width) + 2 * look.paddingX
            if x > 0, x + width > inner {
                row += 1
                x = 0
            }
            places.append((row, x))
            x += width + Theme.Chat.approvalButtonGap
        }
        return places
    }

    /// The buttons of an engine question (CONTRACTS-4.md 11.5): the server
    /// and the options of the request, in place of "Allow" and
    /// "Deny". A button sends `.decide` with its option. With `inputCut`
    /// only "Deny" works, as on the card of the agent.
    private static func addEngineButtons(
        _ question: PWApprovalRequested, to card: NSView, x: CGFloat, y: CGFloat, width: CGFloat, inputCut: Bool, isFirst: Bool,
        onAction: @escaping @MainActor (ChatListAction) -> Void
    ) {
        let buttons = EngineQuestionButtons(request: question)
        let requestID = question.requestID
        buttons.onAnswer = { option in onAction(.decide(requestID: requestID, option: option)) }
        let height = ceil(buttons.fittingSize.height)
        buttons.frame = NSRect(x: x, y: y, width: width, height: height)
        card.addSubview(buttons)
        buttons.layoutSubtreeIfNeeded()
        if inputCut {
            for id in [NestedRunID.allowOnce(requestID), NestedRunID.always(requestID)] {
                guard let control = control(in: buttons, id: id) else { continue }
                control.isEnabled = false
                control.alphaValue = Theme.Chat.approvalOffOpacity
            }
        }
        if isFirst, !Theme.Chat.webLook, let hint = makeHint(inputCut: inputCut) {
            let rowTop = y + height - Theme.Chat.approvalButtonHeight
            hint.frame.origin = NSPoint(x: x + width - hint.frame.width, y: rowTop + (Theme.Chat.approvalButtonHeight - hint.frame.height) / 2)
            card.addSubview(hint)
        }
    }

    private static func control(in root: NSView, id: String) -> NSControl? {
        if let control = root as? NSControl, control.identifier?.rawValue == id { return control }
        for child in root.subviews {
            if let hit = control(in: child, id: id) { return hit }
        }
        return nil
    }

    private static func addNote(_ card: NSView, at y: CGFloat, text: String, color: NSColor, id: String) -> CGFloat {
        let note = oneLineLabel(text, font: Theme.Font.ui(Theme.Chat.approvalNoteSize), color: color)
        note.frame = NSRect(x: 1 + Theme.Chat.approvalPadding, y: y, width: note.fittingSize.width, height: Theme.Chat.approvalNoteHeight)
        note.identifier = NSUserInterfaceItemIdentifier(id)
        card.addSubview(note)
        return y + Theme.Chat.approvalNoteHeight
    }

    private static func approvalButton(_ title: String, id: String, font: NSFont, color: NSColor, fill: NSColor?, paddingX: CGFloat, onClick: @escaping @MainActor () -> Void) -> BlockControl {
        let button = BlockControl(id: id)
        button.attributedTitle = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: color])
        let textWidth = (title as NSString).size(withAttributes: [.font: font]).width
        button.frame = NSRect(x: 0, y: 0, width: ceil(textWidth) + 2 * paddingX, height: Theme.Chat.approvalButtonHeight)
        if let fill {
            button.wantsLayer = true
            button.layer?.backgroundColor = fill.cgColor
            button.layer?.cornerRadius = Theme.Chat.approvalButtonRadius
            button.layer?.masksToBounds = true
        }
        button.onClick = onClick
        return button
    }

    private static func makeHint(inputCut: Bool) -> NSView? {
        let container = BlockFlipView(frame: .zero)
        container.identifier = NSUserInterfaceItemIdentifier(ChatBlockID.hint)
        var x: CGFloat = 0
        var top = CGFloat.greatestFiniteMagnitude
        var bottom: CGFloat = 0
        func add(_ sub: NSView) {
            sub.frame.origin = NSPoint(x: x, y: 0)
            container.addSubview(sub)
            x += sub.frame.width
            top = min(top, 0)
            bottom = max(bottom, sub.frame.height)
        }
        let parts: [(String, Bool)] = inputCut ? [("esc", true), ("deny", false)] : [("↵", true), ("allow", false), ("esc", true), ("deny", false)]
        var first = true
        for (text, cap) in parts {
            if !first { x += Theme.Chat.hintGap }
            first = false
            add(cap ? keyCap(text) : oneLineLabel(text, font: Theme.Font.ui(Theme.Chat.hintSize), color: Theme.Color.mute))
        }
        guard x > 0 else { return nil }
        let height = bottom
        for sub in container.subviews {
            sub.frame.origin.y = (height - sub.frame.height) / 2
        }
        container.frame = NSRect(x: 0, y: 0, width: x, height: height)
        return container
    }

    private static func keyCap(_ text: String) -> NSView {
        let label = oneLineLabel(text, font: Theme.Font.ui(Theme.Chat.keyCapSize, .medium), color: Theme.Color.soft)
        let cap = BlockFlipView(frame: NSRect(x: 0, y: 0, width: label.fittingSize.width + 2 * Theme.Chat.keyCapPaddingX, height: label.fittingSize.height + 2 * Theme.Chat.keyCapPaddingY))
        cap.wantsLayer = true
        cap.layer?.backgroundColor = Theme.Chat.keyCapBackground.cgColor
        cap.layer?.cornerRadius = Theme.Chat.keyCapRadius
        cap.layer?.borderWidth = 1
        cap.layer?.borderColor = Theme.Color.line.cgColor
        label.frame.origin = NSPoint(x: Theme.Chat.keyCapPaddingX, y: Theme.Chat.keyCapPaddingY)
        cap.addSubview(label)
        return cap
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
    static func shownSummary(_ summary: ApprovalSummary) -> ApprovalSummary {
        guard !summary.boxIsCommand, summary.title.hasPrefix("Use "), let data = summary.box.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            Set(object.keys) == ["command", "cwd"],
            let command = object["command"] as? String, let cwd = object["cwd"] as? String
        else { return summary }
        var shown = summary
        shown.box = shellScript(of: command) ?? command
        shown.boxIsCommand = true
        let folder = cwd.isEmpty ? nil : "in \(cwd)"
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
        if summary.boxIsCommand { append("$ ", Theme.Chat.webLook ? Theme.Chat.approvalWarm.withAlphaComponent(0.75) : Theme.Color.mute) }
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
        indicator.startAnimation(nil)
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
    var hoverTitle: NSTextField?
    /// The title's color while the pointer is not over the head.
    var restColor = Theme.Color.mute

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }

    private func setHover(_ on: Bool) {
        layer?.backgroundColor = on ? Theme.Chat.toolHeadHover.cgColor : NSColor.clear.cgColor
        hoverTitle?.textColor = on ? Theme.Color.text : restColor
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
    override func drawTitle(_ title: NSAttributedString, withFrame frame: NSRect, in controlView: NSView) -> NSRect {
        let own = attributedTitle
        let size = own.size()
        let rect = NSRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
        own.draw(in: rect)
        return rect
    }
}

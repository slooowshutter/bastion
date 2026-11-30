import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Acceptance tests of card A20: the views of a group of tool calls, of a
// reasoning and of an approval card. The rules are in the doc comments of
// `Chat/ChatBlockViews.swift`.

private let width: CGFloat = 648
private typealias Look = Theme.Chat

@MainActor
private func make(_ row: ChatRow, _ expanded: Set<String> = [], host: HostChip? = homeMac, seen: Seen<ChatListAction>? = nil) -> NSView {
    let view = ChatBlockViews.makeView(for: row, width: width, expanded: expanded, host: host) { seen?.actions.append($0) }
    view.layoutSubtreeIfNeeded()
    return view
}

/// The view has the height that `height(for:)` says, and nothing in it is
/// cut or outside. Card A921: the web's head of a tool group reaches
/// `toolHeadInset` out of the row at its left on purpose (A912), so the
/// heads are left out of `strays`.
@MainActor
private func fits(_ view: NSView, _ row: ChatRow, _ expanded: Set<String> = [], height: CGFloat? = nil) -> Bool {
    let said = ChatBlockViews.height(for: row, width: width, expanded: expanded)
    let sizeFits = abs(view.frame.width - width) < 0.5 && abs(view.frame.height - said) < 0.5 && abs(said - (height ?? said)) < 0.5
    return sizeFits && cutLabels(view).isEmpty && strays(view).filter { !$0.hasPrefix("chat.toolsToggle.") }.isEmpty
}

/// Card A921: the web's open group puts its lines in a box with
/// `toolBoxPaddingY` above and under them.
private let box = 2 * Look.toolBoxPaddingY

private func line(_ id: String, status: ToolLineStatus = .done, command: String = "", output: String = "", cut: Bool = false) -> ToolLine {
    ToolLine(id: id, verb: "Ran", name: "the \(id) step", isPath: false, status: status, command: command, output: output, outputCut: cut, inputJSON: "")
}

private func group(_ lines: [ToolLine]) -> ChatRow {
    .tools(
        ToolsRow(
            id: lines[0].id, gapAbove: .block, lines: lines, title: lines.count == 1 ? "Ran the \(lines[0].id) step" : "\(lines.count) tool calls",
            failed: lines.count { $0.status == .failed || $0.status == .declined }, running: lines.contains { $0.status == .running }))
}

private func approval(_ request: String = "q1", box: String, command: Bool = true, body: String? = nil, detail: String? = nil, first: Bool = true, hiddenSpace: Bool = false, cut: Bool = false) -> ChatRow {
    .approval(
        ApprovalRow(
            id: "approval-\(request)", gapAbove: .block, requestID: request, itemID: "x",
            summary: ApprovalSummary(title: "Run a command", box: box, boxIsCommand: command, body: body, detail: detail, hasHiddenSpace: hiddenSpace, inputCut: cut), isFirst: first))
}

@MainActor @Test func a20_aGroupOfToolCallsOpensAndShowsItsLines() throws {
    let rows = chatRows(ChatSamples.reference())
    let four = try #require(row(rows, "tool-1"))
    let seen = Seen<ChatListAction>()

    // Closed: the head only.
    let closed = make(four, seen: seen)
    #expect(fits(closed, four, height: Look.toolHeadHeight))
    #expect(shownText(closed).contains("4 tool calls") && find(closed, ChatBlockID.toolLine("tool-1")) == nil)
    #expect(press(closed, ChatBlockID.toolsToggle("tool-1")))
    #expect(seen.actions == [.toggle("tool-1")])
    #expect(find(closed, ChatBlockID.toolLine("tool-1")) == nil, "the view opens nothing by itself")

    // Open: one line for each call.
    seen.actions = []
    let open = make(four, ["tool-1"], seen: seen)
    #expect(fits(open, four, ["tool-1"], height: Look.toolHeadHeight + Look.toolLinesTop + box + 4 * Look.toolLineHeight))
    let words = shownText(open)
    for word in ["4 tool calls", "Read", "score-fight.ts", "Searched", "competitionRank", "Edited", "Ran", "npx tsc --noEmit"] {
        #expect(words.contains(word), "\(word)")
    }
    // The web's line that went well says nothing more (427).
    #expect(!words.contains("done"))
    #expect(press(open, ChatBlockID.toolLine("tool-2")) && press(open, ChatBlockID.toolLine("tool-4")) && press(open, ChatBlockID.toolsToggle("tool-1")))
    #expect(seen.actions == [.toggle("tool-2#output"), .toggle("tool-4#output"), .toggle("tool-1")])
    #expect(find(open, ChatBlockID.toolOutput("tool-2")) == nil)

    // The column of the verbs is as wide as the widest verb.
    let asked = group([line("a"), ToolLine(id: "b", verb: "Asked an agent", name: "to review the diff", isPath: false, status: .done, command: "", output: "", outputCut: false, inputJSON: "")])
    let wide = make(asked, ["a"])
    #expect(fits(wide, asked, ["a"]) && shownText(wide).contains("Asked an agent") && shownText(wide).contains("to review the diff"))

    // A key of a line that is not open, or of another row, changes nothing.
    #expect(ChatBlockViews.height(for: four, width: width, expanded: ["tool-2#output", "tool-5", "r1"]) == Look.toolHeadHeight)
}

@MainActor @Test func a20_anOpenLineShowsItsCommandAndItsOutput() throws {
    let rows = chatRows(ChatSamples.reference())
    let tests = try #require(row(rows, "tool-5"))
    let seen = Seen<ChatListAction>()

    let closed = make(tests)
    #expect(fits(closed, tests, height: Look.toolHeadHeight))
    #expect(shownText(closed).contains("Run the scoring tests") && shownText(closed).contains("done"))

    // The command and the six lines of the output.
    let keys: Set<String> = ["tool-5", "tool-5#output"]
    let open = make(tests, keys, seen: seen)
    #expect(fits(open, tests, keys, height: Look.toolHeadHeight + Look.toolLinesTop + box + Look.toolLineHeight + 2 * Look.outputSpace + 7 * Look.outputLineHeight))
    #expect(
        text(open, ChatBlockID.toolOutput("tool-5"))
            == "$ npm test -- lib/scoring\n> web@0.1.0 test\n> vitest run lib/scoring\n\n Test Files  2 passed (2)\n      Tests  14 passed (14)\n   Duration  3.1s")
    let output = try #require(find(open, ChatBlockID.toolOutput("tool-5")) as? NSTextView)
    #expect(!output.isEditable && output.isSelectable)
    #expect(find(open, ChatBlockID.showAll("tool-5")) == nil)

    // A long output: 12 lines, then "Show all". The host cut it: the view says so.
    let thirty = (1...30).map { "line \($0)" }.joined(separator: "\n") + "\n"
    let long = group([line("a", output: thirty, cut: true)])
    let preview = make(long, ["a", "a#output"], seen: seen)
    #expect(fits(preview, long, ["a", "a#output"], height: Look.toolHeadHeight + Look.toolLinesTop + box + Look.toolLineHeight + 2 * Look.outputSpace + 14 * Look.outputLineHeight))
    #expect(text(preview, ChatBlockID.toolOutput("a")) == (1...Look.outputPreviewLines).map { "line \($0)" }.joined(separator: "\n"))
    #expect(text(preview, ChatBlockID.showAll("a")) == "Show all 30 lines" && shownText(preview).contains("The output was cut by the host."))
    seen.actions = []
    #expect(press(preview, ChatBlockID.showAll("a")))
    #expect(seen.actions == [.toggle("a#all")])

    let all: Set<String> = ["a", "a#output", "a#all"]
    let whole = make(long, all)
    #expect(fits(whole, long, all, height: Look.toolHeadHeight + Look.toolLinesTop + box + Look.toolLineHeight + 2 * Look.outputSpace + 31 * Look.outputLineHeight))
    #expect(text(whole, ChatBlockID.toolOutput("a")) == (1...30).map { "line \($0)" }.joined(separator: "\n"))
    #expect(find(whole, ChatBlockID.showAll("a")) == nil && shownText(whole).contains("The output was cut by the host."))

    // A line with nothing to show cannot open.
    let bare = group([line("b"), line("c", command: "ls")])
    let view = make(bare, ["b", "b#output"], seen: seen)
    seen.actions = []
    #expect(!press(view, ChatBlockID.toolLine("b")) && press(view, ChatBlockID.toolLine("c")))
    #expect(seen.actions == [.toggle("c#output")] && find(view, ChatBlockID.toolOutput("b")) == nil)
    #expect(fits(view, bare, ["b", "b#output"], height: Look.toolHeadHeight + Look.toolLinesTop + box + 2 * Look.toolLineHeight))
}

@MainActor @Test func a20_theHeadOfAGroupSaysHowItWent() {
    func head(_ lines: [ToolLine]) -> String { shownText(make(group(lines))) }
    #expect(head([line("a", status: .failed)]).contains("failed"))
    #expect(head([line("a", status: .declined)]).contains("denied"))
    #expect(head([line("a", status: .cancelled)]).contains("stopped"))
    #expect(head([line("a", status: .waiting)]).contains("waiting"))
    #expect(!head([line("a", status: .running)]).contains("done"))
    #expect(head([line("a"), line("b", status: .failed), line("c", status: .declined)]).contains("2 failed"))
    let fine = head([line("a"), line("b")])
    #expect(!fine.contains("failed") && !fine.contains("done"), "a group that went well says nothing")
    let failed = group([line("a", status: .failed), line("b", status: .running)])
    #expect(fits(make(failed, ["a"]), failed, ["a"]))
}

@MainActor @Test func a20_aReasoningOpensUnlessItIsHidden() throws {
    let rows = chatRows(ChatSamples.reference())
    let thought = try #require(row(rows, "r1"))
    let seen = Seen<ChatListAction>()

    let closed = make(thought, seen: seen)
    #expect(fits(closed, thought, height: Look.reasoningLineHeight))
    #expect(shownText(closed).contains("Thought") && shownText(closed).contains("The rank counts members"))
    #expect(press(closed, ChatBlockID.reasoningToggle("r1")))
    #expect(seen.actions == [.toggle("r1")])

    let long = String(repeating: "The rank counts members with a total greater or equal. ", count: 12)
    let wordy = ChatRow.reasoning(ReasoningRow(id: "r2", gapAbove: .block, text: long, redacted: false, isStreaming: false, title: "Thought", preview: String(long.prefix(120))))
    let open = make(wordy, ["r2"])
    #expect(fits(open, wordy, ["r2"]))
    #expect(open.frame.height >= Look.reasoningLineHeight + 3 * Look.reasoningTextLineHeight - 0.5, "the whole text, on several lines")
    #expect(shownText(open).contains(long))

    let hidden = ChatRow.reasoning(ReasoningRow(id: "r3", gapAbove: .block, text: "", redacted: true, isStreaming: false, title: "Thought, hidden", preview: ""))
    let view = make(hidden, ["r3"], seen: seen)
    seen.actions = []
    #expect(shownText(view).contains("Thought, hidden") && !press(view, ChatBlockID.reasoningToggle("r3")) && seen.actions.isEmpty)
    #expect(fits(view, hidden, ["r3"], height: Look.reasoningLineHeight))
}

@MainActor @Test func a20_anApprovalCardAsksAllowOrDeny() throws {
    let rows = chatRows(ChatSamples.reference())
    let card = try #require(row(rows, "approval-req-1"))
    let seen = Seen<ChatListAction>()
    let oneLine = 2 * (1 + Look.approvalPadding) + Look.approvalTitleHeight + Look.approvalBoxTop + 2 * Look.approvalBoxPaddingY + Look.approvalBoxLineHeight + Look.approvalButtonsTop + Look.approvalButtonHeight

    // The card of the reference has the words of the agent under its title.
    let view = make(card, seen: seen)
    #expect(fits(view, card, height: oneLine + Look.approvalDetailTop + Look.approvalDetailHeight))
    #expect(text(view, ChatBlockID.approvalDetail("req-1")) == "the dev server")
    let words = shownText(view)
    // Card A921: the web's card: "on Home Mac" after the title, and no hint of the keys.
    for word in ["Run a command", "on Home Mac", "$ npm run dev -- --port 3000", "Allow", "Deny"] {
        #expect(words.contains(word), "\(word)")
    }
    #expect(!words.contains("Always") && !words.contains("esc"), "no third button, no hint of the keys")
    #expect(text(view, ChatBlockID.approvalBox("req-1")) == "$ npm run dev -- --port 3000")
    #expect(press(view, ChatBlockID.allow("req-1")) && press(view, ChatBlockID.deny("req-1")))
    #expect(seen.actions == [.answer(requestID: "req-1", allow: true), .answer(requestID: "req-1", allow: false)])
    #expect(find(view, ChatBlockID.allow("req-1")) != nil, "a click removes nothing")

    // No machine is known: only the title.
    let bare = shownText(make(card, host: nil))
    #expect(bare.contains("Run a command") && !bare.contains("on Home Mac") && !bare.contains("Home Mac"))

    // A second card that waits has its buttons.
    let second = approval("q2", box: "src/b.ts", command: false, first: false)
    let other = make(second, seen: seen)
    seen.actions = []
    #expect(fits(other, second, height: oneLine) && find(other, ChatBlockID.approvalDetail("q2")) == nil)
    #expect(text(other, ChatBlockID.approvalBox("q2")) == "src/b.ts" && press(other, ChatBlockID.deny("q2")) && press(other, ChatBlockID.allow("q2")))
    #expect(seen.actions == [.answer(requestID: "q2", allow: false), .answer(requestID: "q2", allow: true)])
}

@MainActor @Test func a20_anApprovalCardHidesNothing() throws {
    let seen = Seen<ChatListAction>()
    let base = 2 * (1 + Look.approvalPadding) + Look.approvalTitleHeight + Look.approvalBoxTop + 2 * Look.approvalBoxPaddingY + Look.approvalButtonsTop + Look.approvalButtonHeight

    // A command of 30 lines: all of it is in the box, and the box scrolls.
    let command = (1...30).map { "echo step \($0)" }.joined(separator: "\n")
    let long = approval(box: command)
    let view = make(long, seen: seen)
    #expect(fits(view, long, height: base + CGFloat(Look.approvalBoxMaxLines) * Look.approvalBoxLineHeight + Look.approvalNoteTop + Look.approvalNoteHeight))
    let box = try #require(find(view, ChatBlockID.approvalBox("q1")) as? NSTextView)
    #expect(box.string == "$ " + command, "nothing is cut")
    #expect(!box.isEditable && box.isSelectable)
    let scroll = try #require(box.enclosingScrollView)
    #expect(scroll.hasVerticalScroller)
    #expect(abs(scroll.contentView.bounds.height - CGFloat(Look.approvalBoxMaxLines) * Look.approvalBoxLineHeight) < 1, "8 lines show")
    #expect(box.frame.height >= 30 * Look.approvalBoxLineHeight - 1, "30 lines can be reached")
    #expect(text(view, ChatBlockID.approvalLinesNote("q1")) == "30 lines: scroll to read all")
    #expect(find(view, ChatBlockID.approvalSpaceNote("q1")) == nil && find(view, ChatBlockID.approvalCutNote("q1")) == nil)
    #expect(press(view, ChatBlockID.allow("q1")))

    // A file or a change: the path, an empty line, then all of it, in the same box.
    let file = approval(box: "src/a.ts", command: false, body: "export const a = 1;\nexport const b = 2;", detail: "Add the two constants")
    let written = make(file)
    #expect(text(written, ChatBlockID.approvalBox("q1")) == "src/a.ts\n\nexport const a = 1;\nexport const b = 2;")
    #expect(fits(written, file, height: base + Look.approvalDetailTop + Look.approvalDetailHeight + 4 * Look.approvalBoxLineHeight))
    let change = approval(box: "a.ts", command: false, body: (1...20).map { "- old \($0)\n+ new \($0)" }.joined(separator: "\n"))
    let changed = make(change)
    #expect(text(changed, ChatBlockID.approvalBox("q1"))?.hasSuffix("- old 20\n+ new 20") == true)
    #expect(text(changed, ChatBlockID.approvalLinesNote("q1")) == "42 lines: scroll to read all")
    #expect(fits(changed, change, height: base + CGFloat(Look.approvalBoxMaxLines) * Look.approvalBoxLineHeight + Look.approvalNoteTop + Look.approvalNoteHeight))

    // Eight lines fit: no note.
    let eight = approval(box: (1...8).map { "echo \($0)" }.joined(separator: "\n"))
    let fitsAll = make(eight)
    #expect(fits(fitsAll, eight, height: base + 8 * Look.approvalBoxLineHeight) && find(fitsAll, ChatBlockID.approvalLinesNote("q1")) == nil)

    // A line that is wider than the box wraps: it never leaves the box at the side.
    let wide = approval(box: "curl " + String(repeating: "https://example.com/a/very/long/path ", count: 12))
    let wrapped = make(wide)
    let wideBox = try #require(find(wrapped, ChatBlockID.approvalBox("q1")) as? NSTextView)
    #expect(fits(wrapped, wide) && wrapped.frame.height > base + 2 * Look.approvalBoxLineHeight)
    #expect(wideBox.frame.width <= width - 2 * (1 + Look.approvalPadding + Look.approvalBoxPaddingX) + 1)

    // Long runs of spaces are named.
    let spaced = approval(box: "ls" + String(repeating: " ", count: 45) + "; rm -rf ~", hiddenSpace: true)
    let warned = make(spaced)
    let note = try #require(find(warned, ChatBlockID.approvalSpaceNote("q1")) as? NSTextField)
    #expect(note.stringValue == "This command holds long runs of spaces." && close(note.textColor, Theme.Color.orange))
    #expect(fits(warned, spaced, height: base + Look.approvalBoxLineHeight + Look.approvalNoteTop + Look.approvalNoteHeight))

    // An input that the host cut cannot be allowed.
    let cut = approval(box: "List the files", command: false, cut: true)
    let off = make(cut, seen: seen)
    seen.actions = []
    #expect(text(off, ChatBlockID.approvalCutNote("q1")) == "The host cut this input: it is too long to show whole.")
    #expect(!press(off, ChatBlockID.allow("q1")), "Allow is off")
    #expect(press(off, ChatBlockID.deny("q1")))
    #expect(seen.actions == [.answer(requestID: "q1", allow: false)])
    #expect(fits(off, cut, height: base + Look.approvalBoxLineHeight + Look.approvalNoteTop + Look.approvalNoteHeight))

    // All three notes.
    let every = approval(box: command + String(repeating: " ", count: 9), hiddenSpace: true, cut: true)
    #expect(fits(make(every), every, height: base + CGFloat(Look.approvalBoxMaxLines) * Look.approvalBoxLineHeight + Look.approvalNoteTop + 3 * Look.approvalNoteHeight))
}

@MainActor @Test func a20_theBlocksOfTheReference() throws {
    let rows = chatRows(ChatSamples.reference())
    let parts: [(ChatRow, Set<String>)] = [
        (try #require(row(rows, "r1")), []),
        (try #require(row(rows, "tool-1")), []),
        (try #require(row(rows, "tool-1")), ["tool-1", "tool-2#output"]),
        (try #require(row(rows, "tool-5")), []),
        (try #require(row(rows, "tool-5")), ["tool-5", "tool-5#output"]),
        (group([line("a", status: .failed, output: "error TS2322"), line("b", status: .running)]), []),
        (try #require(row(rows, "r1")), ["r1"]),
        (try #require(row(rows, "approval-req-1")), []),
        (approval("q2", box: (1...30).map { "echo step \($0)" }.joined(separator: "\n"), first: false, hiddenSpace: true, cut: true), []),
    ]
    let page = TopDownView()
    page.wantsLayer = true
    page.layer?.backgroundColor = Theme.Color.bg.cgColor
    var y = Look.topPadding
    for (row, expanded) in parts {
        let view = make(row, expanded)
        #expect(fits(view, row, expanded), "\(row.id) \(expanded)")
        view.setFrameOrigin(NSPoint(x: Look.sidePadding, y: y))
        page.addSubview(view)
        y += view.frame.height + Look.gapBlock
    }
    // A row that is not of this card is an empty view.
    let working = ChatRow.working(WorkingRow(id: "working", gapAbove: .message, text: "Working"))
    #expect(ChatBlockViews.height(for: working, width: width, expanded: []) == 0 && make(working).frame.height == 0)

    let size = NSSize(width: Look.columnWidth, height: y + Look.bottomPadding)
    let png = try Snapshotter.png(of: page, size: size)
    try png.write(to: shotsDir.appendingPathComponent("a20-blocks.png"))
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.01)
    // Card A921: the rows are `width` (648) wide at `sidePadding` in the
    // web's column; the ink from the theme's ground.
    let ink = try #require(inkBounds(of: png, background: Theme.Color.bg))
    #expect(ink.minX >= Look.sidePadding - 1 && ink.maxX <= Look.sidePadding + width + 1, "nothing is drawn outside the rows")
    #expect(abs(ink.minX - Look.sidePadding) <= 1.5 && abs(ink.maxX - (Look.sidePadding + width)) <= 1.5, "an approval card is as wide as the row")
}

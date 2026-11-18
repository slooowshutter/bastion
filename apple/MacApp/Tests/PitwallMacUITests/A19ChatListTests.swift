import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A19: the list of a chat. The rules are in the
// doc comments of `Chat/ChatListView.swift`.

private typealias Look = Theme.Chat

/// A list in a window that is never shown, with its rows in the table.
@MainActor
private final class Bench {
    let list = ChatListView()
    let seen = Seen<ChatListAction>()
    var rows: [ChatRow] = []
    private var window: NSWindow?

    init(_ rows: [ChatRow], size: NSSize = Theme.Metric.referenceSize, hasOlder: Bool = false) {
        list.host = homeMac
        list.onAction = { [seen] in seen.actions.append($0) }
        window = host(list, size: size)
        if !rows.isEmpty { set(rows, hasOlder: hasOlder) }
    }

    func set(_ rows: [ChatRow], hasOlder: Bool = false) {
        self.rows = rows
        list.setRows(rows, hasOlder: hasOlder)
        settle()
    }

    func settle() {
        list.applyPending()
        list.layoutSubtreeIfNeeded()
    }

    /// The cell view of a row, also of one that is not on the screen.
    func cell(_ id: String) -> NSView? {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return nil }
        return list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true)
    }

    func height(_ id: String) -> CGFloat {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return -1 }
        return list.tableView.rect(ofRow: index).height
    }

    /// The first row on the screen, and how far its top is above the top of what shows.
    func anchor() -> (id: String, offset: CGFloat)? {
        let table = list.tableView
        let first = table.rows(in: table.visibleRect).location
        guard first >= 0, first < rows.count else { return nil }
        return (rows[first].id, table.rect(ofRow: first).minY - table.visibleRect.minY)
    }
}

private func textRow(_ id: String, _ block: ChatTextBlock, gap: ChatGap = .block) -> ChatRow {
    .text(TextRow(id: id, gapAbove: gap, block: block, isStreaming: false))
}

private func userRow(_ id: String, _ text: String, restorePoint: UInt32?, attachments: [AttachmentChip] = []) -> ChatRow {
    .user(UserRow(id: id, gapAbove: .message, time: "2:21 PM", blocks: [.paragraph([InlineRun(text)])], attachments: attachments, restorePoint: restorePoint))
}

/// The text views under `root`.
@MainActor
private func textViews(_ root: NSView?) -> [NSTextView] {
    guard let root else { return [] }
    if let view = root as? NSTextView { return [view] }
    return root.subviews.flatMap { textViews($0) }
}

@MainActor @Test func a19_theListDrawsTheReferenceChat() throws {
    let rows = chatRows(ChatSamples.reference())
    let bench = Bench(rows)
    let list = bench.list
    let table = list.tableView

    #expect(table.identifier?.rawValue == ChatListID.table && find(list, ChatListID.table) === table)
    #expect(table.numberOfRows == rows.count && !table.usesAutomaticRowHeights)
    #expect(list.lastChange == ChatListChange(inserted: rows.map(\.id)))
    #expect(list.isAtBottom, "a chat opens at its end")
    #expect(bench.seen.actions.isEmpty)
    for row in rows {
        #expect(bench.cell(row.id)?.identifier?.rawValue == ChatListID.row(row.id), "\(row.id)")
    }

    // What each row says. Card A921: the web's owner's message is a bubble
    // with its time under it (no "You"), the card says "on Home Mac".
    let expected: [(String, [String])] = [
        ("prompt-p1", ["2:14 PM", "Two people with 9,000 steps both show #1"]),
        ("r1", ["Thought", "The rank counts members"]),
        ("tool-1", ["4 tool calls"]),
        ("text-1#0", ["Fixed. competitionRank in score-fight.ts:15 now counts only the people above you"]),
        ("text-1#1", ["•", "Ties now sort by user id, so the order never jumps between refreshes."]),
        ("text-1#3", ["•", "2 new tests in score-fight.test.ts:5."]),
        ("tool-5", ["Run the scoring tests", "done"]),
        ("turn-t1", ["Opus 5.5", "2:15 PM", "48s"]),
        ("prompt-p2", ["2:21 PM", "Nice. Start the dev server so I can check the fight page on my laptop.", "Restore to here"]),
        ("text-2#0", ["I want to start the web app on Home Mac. You can open it at http://home-mac:3000 from this laptop or your phone."]),
        ("approval-req-1", ["Run a command", "on Home Mac", "$ npm run dev -- --port 3000", "Allow", "Deny"]),
    ]
    for (id, words) in expected {
        let shown = shownText(bench.cell(id))
        for word in words {
            #expect(shown.contains(word), "\(id): \(word)")
        }
    }
    // The text of the chat can be selected, and not changed.
    let texts = textViews(bench.cell("text-1#0")) + textViews(bench.cell("prompt-p2"))
    #expect(texts.count >= 2 && texts.allSatisfy { $0.isSelectable && !$0.isEditable })

    // A row is as high as its gap and its content.
    let content = min(Look.columnWidth, Theme.Metric.referenceSize.width) - 2 * Look.sidePadding
    #expect(abs(bench.height("tool-1") - (Look.gapBlock + Look.toolHeadHeight)) < 0.5)
    #expect(abs(bench.height("turn-t1") - (Look.gapBlock + Look.turnEndLineHeight)) < 0.5)
    let card = try #require(row(rows, "approval-req-1"))
    #expect(abs(bench.height("approval-req-1") - (Look.gapBlock + ChatBlockViews.height(for: card, width: content, expanded: []))) < 0.5)
    #expect(abs(bench.height("text-2#0") - (Look.gapMessage + Look.textLineHeight)) < 0.5, "one line of text in the web's column of 1024")
    #expect(abs(bench.height("text-1#2") - (Look.gapListItem + Look.textLineHeight)) < 0.5, "the second bullet has one line there too")

    #expect(cutLabels(list).isEmpty, "\(cutLabels(list))")
    #expect(strays(list).filter { !$0.hasPrefix("chat.toolsToggle.") }.isEmpty, "\(strays(list))")

    // The lead puts this picture beside design/reference/v15-chat.png.
    let png = try Snapshotter.png(of: list, size: Theme.Metric.referenceSize)
    try png.write(to: shotsDir.appendingPathComponent("a19-chat.png"))
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.01)
    // The web's column is in the middle: its text goes from 244 to 1268, and
    // the time under the last bubble ends `userTimeRight` before its end
    // (the bubble's quiet `raised` is not told from the ground here).
    let left = (Theme.Metric.referenceSize.width - Look.columnWidth) / 2 + Look.sidePadding
    let right = left + Look.columnWidth - 2 * Look.sidePadding
    let ink = try #require(inkBounds(of: png, maxX: Theme.Metric.referenceSize.width - 24, background: Theme.Color.bg))
    #expect(abs(ink.minX - left) <= 1.5 && abs(ink.maxX - (right - Look.userTimeRight)) <= 1.5, "\(ink)")
}

@MainActor @Test func a19_aNarrowListKeepsItsSidePadding() throws {
    let rows = chatRows(ChatSamples.reference())
    let size = NSSize(width: 400, height: 700)
    let bench = Bench(rows, size: size)
    let card = try #require(row(rows, "approval-req-1"))
    #expect(abs(bench.height("approval-req-1") - (Look.gapBlock + ChatBlockViews.height(for: card, width: size.width - 2 * Look.sidePadding, expanded: []))) < 0.5)
    #expect(bench.height("text-2#0") > Look.gapMessage + 2 * Look.textLineHeight + 1, "the text has more lines in a narrow column")
    let ink = try #require(inkBounds(of: try Snapshotter.png(of: bench.list, size: size), maxX: size.width - Look.sidePadding + 1, background: Theme.Color.bg))
    #expect(abs(ink.minX - Look.sidePadding) <= 1.5 && abs(ink.maxX - (size.width - Look.sidePadding)) <= 1.5, "\(ink)")
    // The web's head of a tool group reaches `toolHeadInset` out of the column (A912).
    #expect(strays(bench.list).filter { !$0.hasPrefix("chat.toolsToggle.") }.isEmpty, "\(strays(bench.list))")
}

@MainActor @Test func a19_everyKindOfBlockHasItsLook() throws {
    let code = "let a = 1\nlet b = 2\n\nprint(a + b) // \(String(repeating: "a long line that does not wrap ", count: 8))"
    let rows: [ChatRow] = [
        userRow("u1", "Look at this", restorePoint: nil, attachments: [AttachmentChip(name: "Screen Shot.png", path: ".context/attachments/a1/Screen Shot.png", mediaType: "image/png")]),
        textRow("t#0", .heading(level: 1, [InlineRun("The rule")]), gap: .message),
        textRow("t#1", .heading(level: 2, [InlineRun("In short")]), gap: .paragraph),
        textRow("t#2", .paragraph([InlineRun("A "), InlineRun("bold", style: .bold), InlineRun(" and an "), InlineRun("italic", style: .italic), InlineRun(" and "), InlineRun("code", style: .code), InlineRun(".")]), gap: .paragraph),
        textRow("t#3", .listItem(ordinal: 3, depth: 0, [InlineRun("third")]), gap: .paragraph),
        textRow("t#4", .listItem(ordinal: nil, depth: 1, [InlineRun("inside")]), gap: .listItem),
        textRow("t#5", .quote([InlineRun("A tie shares its place.")]), gap: .paragraph),
        textRow("t#6", .rule, gap: .paragraph),
        textRow("t#7", .code(language: "swift", code: code), gap: .paragraph),
        textRow("t#8", .table(header: [[InlineRun("Total")], [InlineRun("Rank")]], rows: [[[InlineRun("9,400")], [InlineRun("1", style: .bold)]], [[InlineRun("9,000")], []]]), gap: .paragraph),
        .notice(NoticeRow(id: "n1", gapAbove: .block, level: .error, text: "The agent did not start: the program was not found")),
        .restored(RestoredRow(id: "c1", gapAbove: .block, n: 3, savedAs: 5, text: "Files restored to checkpoint 3. What was there before is checkpoint 5.")),
        .turnEnd(TurnEndRow(id: "e1", gapAbove: .block, model: "Opus 5.5", time: "2:15 PM", duration: "", status: "Failed: no answer", isError: true)),
        .working(WorkingRow(id: "working", gapAbove: .message, text: "Working")),
    ]
    let bench = Bench(rows, size: NSSize(width: 900, height: 1400))
    let expected: [(String, [String])] = [
        ("u1", ["2:21 PM", "Look at this", "Screen Shot.png"]), ("t#0", ["The rule"]), ("t#2", ["A bold and an italic and code."]), ("t#3", ["3.", "third"]), ("t#4", ["•", "inside"]),
        ("t#5", ["A tie shares its place."]), ("t#7", ["swift", "Copy", code]), ("t#8", ["Total", "Rank", "9,400", "1", "9,000"]),
        ("n1", ["The agent did not start: the program was not found"]), ("c1", ["Files restored to checkpoint 3."]), ("e1", ["Opus 5.5", "2:15 PM", "Failed: no answer"]), ("working", ["Working"]),
    ]
    for (id, words) in expected {
        let shown = shownText(bench.cell(id))
        for word in words {
            #expect(shown.contains(word), "\(id): \(word)")
        }
    }
    #expect(find(bench.list, ChatListID.restore("u1")) == nil, "no checkpoint, no button")

    // Heights that the sheet gives.
    #expect(abs(bench.height("t#0") - (Look.gapMessage + Look.heading1Size * Look.headingLineHeightFactor)) < 0.5)
    #expect(abs(bench.height("t#2") - (Look.gapParagraph + Look.textLineHeight)) < 0.5)
    #expect(abs(bench.height("t#4") - (Look.gapListItem + Look.textLineHeight)) < 0.5)
    #expect(abs(bench.height("t#6") - (Look.gapParagraph + 2 * Look.ruleSpace + Look.ruleHeight)) < 0.5)
    #expect(abs(bench.height("t#7") - (Look.gapParagraph + Look.codeBlockHeadHeight + 1 + 2 * Look.codeBlockPaddingY + 4 * Look.codeBlockLineHeight + 2)) < 0.5, "a long line of code does not wrap")
    #expect(abs(bench.height("working") - (Look.gapMessage + Look.workingLineHeight)) < 0.5)
    #expect(abs(bench.height("e1") - (Look.gapBlock + Look.turnEndLineHeight)) < 0.5)
    #expect(strays(bench.list).isEmpty, "\(strays(bench.list))")
    #expect(cutLabels(bench.list).isEmpty, "\(cutLabels(bench.list))")
    let png = try Snapshotter.png(of: bench.list, size: NSSize(width: 900, height: 1400))
    try png.write(to: shotsDir.appendingPathComponent("a19-blocks.png"))
}

@MainActor @Test func a19_aClickSendsItsActionAndChangesNothing() throws {
    let board = testPasteboard("a19")
    let code = "npm test -- lib/scoring\nnpm run lint"
    var rows = chatRows(ChatSamples.reference())
    rows.append(textRow("code#0", .code(language: "sh", code: code)))
    let bench = Bench(rows)
    bench.list.pasteboard = board
    let before = bench.list.expanded

    // "Restore to here" of the second message.
    let message = try #require(bench.cell("prompt-p2"))
    #expect(press(message, ChatListID.restore("prompt-p2")))
    #expect(bench.seen.actions == [.restore(n: 3)])

    // The rows of card A20 send through the list.
    bench.seen.actions = []
    #expect(press(try #require(bench.cell("tool-1")), ChatBlockID.toolsToggle("tool-1")))
    #expect(press(try #require(bench.cell("r1")), ChatBlockID.reasoningToggle("r1")))
    let card = try #require(bench.cell("approval-req-1"))
    #expect(press(card, ChatBlockID.allow("req-1")) && press(card, ChatBlockID.deny("req-1")))
    #expect(bench.seen.actions == [.toggle("tool-1"), .toggle("r1"), .answer(requestID: "req-1", allow: true), .answer(requestID: "req-1", allow: false)])
    #expect(bench.list.expanded == before && bench.list.tableView.numberOfRows == rows.count, "the list changes nothing by itself")
    bench.settle()
    #expect(bench.list.lastChange == ChatListChange())

    // "Copy" of a code block puts the code on the pasteboard, and sends nothing.
    bench.seen.actions = []
    #expect(press(try #require(bench.cell("code#0")), ChatListID.copy("code#0")))
    #expect(board.string(forType: .string) == code && bench.seen.actions.isEmpty)
}

@MainActor @Test func a19_onlyALinkOfTheWebOpens() throws {
    let rows: [ChatRow] = [
        textRow(
            "t#0",
            .paragraph([
                InlineRun("See "), InlineRun("the docs", link: "https://example.com/docs?a=1"), InlineRun(", "), InlineRun("mail", link: "mailto:ana@example.com"), InlineRun(", "),
                InlineRun("a file", link: "file:///etc/passwd"), InlineRun(", "), InlineRun("an app", link: "myapp://do"), InlineRun(", "), InlineRun("a script", link: "javascript:alert(1)"), InlineRun(" and "),
                InlineRun("a path", link: "docs/a.md"), InlineRun("."),
            ])),
        userRow("u1", "plain", restorePoint: nil),
    ]
    let bench = Bench(rows)
    let view = try #require(textViews(bench.cell("t#0")).first)
    let storage = try #require(view.textStorage)
    #expect(view.string.contains("See the docs, mail, a file, an app, a script and a path."))

    func attribute(_ key: NSAttributedString.Key, of words: String) -> Any? {
        let range = (view.string as NSString).range(of: words)
        guard range.location != NSNotFound else { return nil }
        return storage.attribute(key, at: range.location, effectiveRange: nil)
    }
    let docs = try #require(attribute(.link, of: "the docs") as? URL)
    #expect(docs.absoluteString == "https://example.com/docs?a=1")
    #expect(attribute(.toolTip, of: "the docs") as? String == "https://example.com/docs?a=1", "a link shows where it goes")
    #expect((attribute(.link, of: "mail") as? URL)?.absoluteString == "mailto:ana@example.com")
    for words in ["a file", "an app", "a script", "a path", "See "] {
        #expect(attribute(.link, of: words) == nil && attribute(.toolTip, of: words) == nil, "\(words) is plain text")
    }

    // A click: the list never lets AppKit open a link, and it sends only a link of the web or of mail.
    let delegate = try #require(view.delegate)
    func click(_ link: Any) -> Bool {
        delegate.textView?(view, clickedOnLink: link, at: 0) ?? false
    }
    #expect(click(docs))
    #expect(bench.seen.actions == [.openLink(docs)])
    bench.seen.actions = []
    for link in ["file:///etc/passwd", "myapp://do", "javascript:alert(1)", "docs/a.md"] {
        #expect(click(try #require(URL(string: link))), "\(link): taken, so nothing opens it")
        #expect(click(link))
    }
    #expect(click("https://example.com/as-text"), "a link that is no URL value is taken and not sent")
    #expect(bench.seen.actions.isEmpty)
}

@MainActor @Test func a19_anEmptyChatSaysSo() throws {
    let bench = Bench([])
    bench.list.emptyText = "New chat in ~/code/web. Ask for a change."
    bench.settle()
    let label = try #require(find(bench.list, ChatListID.empty))
    #expect(shownText(label) == "New chat in ~/code/web. Ask for a change." && !label.isHiddenOrHasHiddenAncestor)
    // Card A921: the web's empty chat, its title above the text, the two in
    // the middle of the list (was design 15's text `emptyTop` under the top).
    let frame = topFrame(label, in: bench.list)
    let title = topFrame(try #require(find(bench.list, ChatListID.emptyTitle)), in: bench.list)
    #expect(abs(frame.midX - Theme.Metric.referenceSize.width / 2) <= 1 && title.maxY <= frame.minY)
    #expect(abs((title.minY + frame.maxY) / 2 - (bench.list.bounds.height - Look.bottomPadding) / 2) < 2)
    #expect(bench.list.isAtBottom && bench.list.tableView.numberOfRows == 0 && bench.list.lastChange == ChatListChange())

    bench.set(chatRows(ChatSamples.reference()))
    #expect(find(bench.list, ChatListID.empty)?.isHiddenOrHasHiddenAncestor != false, "rows hide it")
    bench.set([])
    #expect(find(bench.list, ChatListID.empty)?.isHiddenOrHasHiddenAncestor == false)
    #expect(bench.list.lastChange.removed.count == 12)
}

@MainActor @Test func a19_aTextThatStreamsReloadsOneRow() throws {
    var state = ChatSamples.streaming()
    let bench = Bench(chatRows(state), size: NSSize(width: 1512, height: 500))
    let table = bench.list.tableView
    #expect(bench.list.isAtBottom && bench.list.lastChange.inserted.count == bench.rows.count)
    let old = bench.height("text-3#0")

    func add(_ text: String) {
        guard case .item(let item)? = state.entries.last?.body else { return }
        var delta = PWItemDelta()
        delta.channel = .text
        delta.text = text
        delta.offset = UInt64(item.text.utf8.count)
        var event = PWAgentEvent()
        event.turnID = "t2"
        event.itemID = "text-3"
        event.body = .itemDelta(delta)
        ChatStore.apply(&state, event)
    }

    // One more piece of the last text: one row is drawn again, and the list stays at the bottom.
    add(" steps. " + String(repeating: "Both rows show #1 now. ", count: 12))
    bench.set(chatRows(state))
    #expect(bench.list.lastChange == ChatListChange(reloaded: ["text-3#0"]))
    #expect(bench.height("text-3#0") > old + Look.textLineHeight - 1, "the row grew")
    #expect(bench.list.isAtBottom)
    #expect(shownText(bench.cell("text-3#0")).contains("Both rows show #1 now."))

    // Many changes before one frame: the table is changed one time, to the last value.
    add(" One.")
    bench.list.setRows(chatRows(state), hasOlder: false)
    #expect(!shownText(bench.cell("text-3#0")).contains("One."), "setRows draws nothing")
    add(" Two.")
    add("\n\n- a new block")
    bench.set(chatRows(state))
    #expect(bench.list.lastChange == ChatListChange(inserted: ["text-3#1"], reloaded: ["text-3#0"]))
    #expect(table.numberOfRows == bench.rows.count && bench.list.isAtBottom)
    #expect(shownText(bench.cell("text-3#0")).contains("One. Two.") && shownText(bench.cell("text-3#1")).contains("a new block"))

    // The same rows again: nothing is touched.
    bench.set(chatRows(state))
    #expect(bench.list.lastChange == ChatListChange())
    bench.settle()
    #expect(bench.list.lastChange == ChatListChange())
    #expect(bench.seen.actions.isEmpty)
}

@MainActor @Test func a19_whatIsOpenComesFromItsOwner() throws {
    let rows = chatRows(ChatSamples.reference())
    let bench = Bench(rows)
    let closed = bench.height("tool-1")

    bench.list.expanded = ["tool-1"]
    #expect(bench.height("tool-1") == closed, "a setter draws nothing")
    bench.settle()
    #expect(bench.list.lastChange == ChatListChange(reloaded: ["tool-1"]))
    // The web's open group: its lines in a box with `toolBoxPaddingY` above and under them.
    #expect(abs(bench.height("tool-1") - (closed + Look.toolLinesTop + 2 * Look.toolBoxPaddingY + 4 * Look.toolLineHeight)) < 0.5)
    #expect(find(try #require(bench.cell("tool-1")), ChatBlockID.toolLine("tool-3")) != nil)

    // The key of a line reloads the row of its group.
    bench.list.expanded = ["tool-1", "tool-2#output", "r1"]
    bench.settle()
    #expect(Set(bench.list.lastChange.reloaded) == ["tool-1", "r1"] && bench.list.lastChange.inserted.isEmpty && bench.list.lastChange.removed.isEmpty)
    #expect(find(try #require(bench.cell("tool-1")), ChatBlockID.toolOutput("tool-2")) != nil)

    bench.list.expanded = ["tool-1", "tool-2#output", "r1"]
    bench.settle()
    #expect(bench.list.lastChange == ChatListChange(), "the same set changes nothing")

    bench.list.expanded = ["no-such-row"]
    bench.settle()
    #expect(Set(bench.list.lastChange.reloaded) == ["tool-1", "r1"])
    #expect(abs(bench.height("tool-1") - closed) < 0.5)

    // A new machine draws the approval cards again.
    bench.list.host = HostChip(id: "work", name: "Work Mac", shortName: "Work", colorHex: "#f59e0b")
    bench.settle()
    #expect(bench.list.lastChange == ChatListChange(reloaded: ["approval-req-1"]))
    #expect(shownText(bench.cell("approval-req-1")).contains("Work Mac"))
    #expect(bench.seen.actions.isEmpty)
}

@MainActor @Test func a19_theListAsksForOlderEventsOneTime() throws {
    let all = chatRows(ChatSamples.reference())
    let bench = Bench(Array(all.prefix(3)), hasOlder: true)
    #expect(bench.seen.actions == [.loadOlder], "the top row is on the screen")
    bench.settle()
    bench.set(Array(all.prefix(3)), hasOlder: true)
    #expect(bench.seen.actions == [.loadOlder], "not again until rows came")
    bench.set(Array(all.prefix(4)), hasOlder: true)
    #expect(bench.seen.actions == [.loadOlder, .loadOlder])
    bench.set(Array(all.prefix(5)), hasOlder: false)
    #expect(bench.seen.actions == [.loadOlder, .loadOlder], "nothing is older")

    // A long chat opens at its end: its top row is not on the screen.
    let long = Bench(chatRows(ChatSamples.long(messages: 40)), size: NSSize(width: 900, height: 600), hasOlder: true)
    #expect(long.list.isAtBottom && long.seen.actions.isEmpty)
}

@MainActor @Test func a19_nothingMovesUnderTheEyesOfAnOwnerWhoScrolledUp() throws {
    let rows = chatRows(ChatSamples.long(messages: 40))
    let size = NSSize(width: 900, height: 600)
    let bench = Bench(rows, size: size)
    let table = bench.list.tableView
    #expect(bench.list.isAtBottom)

    // Up, to the middle of the chat.
    table.scrollRowToVisible(rows.count / 2)
    table.scroll(NSPoint(x: 0, y: table.rect(ofRow: rows.count / 2).minY))
    bench.settle()
    #expect(!bench.list.isAtBottom)
    let before = try #require(bench.anchor())

    // New rows at the end.
    let more = rows + [.notice(NoticeRow(id: "n-new", gapAbove: .block, level: .info, text: "A notice at the end")), .working(WorkingRow(id: "working", gapAbove: .message, text: "Working"))]
    bench.set(more)
    var after = try #require(bench.anchor())
    #expect(after.id == before.id && abs(after.offset - before.offset) <= 1 && !bench.list.isAtBottom)

    // Older rows above.
    let older: [ChatRow] = (0..<30).map { .notice(NoticeRow(id: "n-old-\($0)", gapAbove: .block, level: .info, text: "An older notice, number \($0), with a text long enough to take a line")) }
    bench.set(older + more)
    #expect(bench.list.lastChange == ChatListChange(inserted: older.map(\.id)))
    after = try #require(bench.anchor())
    #expect(after.id == before.id && abs(after.offset - before.offset) <= 1, "\(before) \(after)")

    // Back at the end, the list follows again.
    bench.list.scrollToBottom()
    bench.settle()
    #expect(bench.list.isAtBottom)
    bench.set(older + more + [.notice(NoticeRow(id: "n-last", gapAbove: .block, level: .info, text: "The last one"))])
    #expect(bench.list.isAtBottom)
    #expect(bench.seen.actions.isEmpty)
}

@MainActor @Test func a19_fiveThousandMessagesLayOut() throws {
    var rows = chatRows(ChatSamples.long(messages: 5_000))
    let started = Date()
    let bench = Bench(rows, size: NSSize(width: 1512, height: 945))
    let table = bench.list.tableView
    #expect(table.numberOfRows == rows.count && rows.count > 15_000)
    #expect(bench.list.isAtBottom)
    #expect(Date().timeIntervalSince(started) < 5, "only the rows on the screen are measured")

    // One more piece of the last text reloads one row of all these.
    let last = try #require(rows.lastIndex { if case .text = $0 { true } else { false } })
    rows[last] = textRow(rows[last].id, .paragraph([InlineRun("All 15 tests pass now, and one more sentence came.")]), gap: rows[last].gapAbove)
    let again = Date()
    bench.set(rows)
    #expect(bench.list.lastChange == ChatListChange(reloaded: [rows[last].id]))
    #expect(Date().timeIntervalSince(again) < 1)
    #expect(bench.list.isAtBottom && table.numberOfRows == rows.count)
    let png = try Snapshotter.png(of: bench.list, size: NSSize(width: 1512, height: 945))
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.01)
}

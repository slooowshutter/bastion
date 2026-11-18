import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A924: two chats side by side in the dock. Each chat tab in
// front of a group holds a pane of its own, bound to its chat and watched on
// its host; the chat in front is the one whose pane has the keyboard, else
// the one used last. The windows are the fixture's (`A905Scene`), or design
// 15's sample on the app's dock host joined to a scripted host (`A35Bench`),
// never on the screen, driven as a person's mouse and keyboard drive them.

private let tieRule = Fixture.chatIDs[0]
private let review = Fixture.chatIDs[1]

private func tab(_ chatID: String) -> String { "chat:\(chatID)" }

/// The pane that the tab of a chat holds now. `nil`: none.
@MainActor
private func pane(_ dock: DockView, _ chatID: String) -> ChatPaneView? {
    (dock.panel(tab(chatID))?.view as? DockChatView)?.pane as? ChatPaneView
}

/// The list's table of a pane.
@MainActor
private func table(_ pane: NSView) throws -> NSTableView {
    try #require(find(pane, ChatListID.table) as? NSTableView)
}

/// Types into the composer of a pane, as the owner does.
@MainActor
private func write(_ text: String, in pane: ChatPaneView) throws {
    let view = try #require(pane.composerText)
    view.string = text
    view.didChangeText()
}

/// The cells of the rows that a table shows now, as it holds them.
@MainActor
private func visibleCells(_ table: NSTableView) -> [NSView] {
    let range = table.rows(in: table.visibleRect)
    guard range.location != NSNotFound else { return [] }
    return (range.location..<(range.location + range.length)).compactMap { table.view(atColumn: 0, row: $0, makeIfNecessary: false) }
}

/// The answers that a scripted host got: the chat, the request and the decision of each.
private func answers(_ bench: A35Bench) async -> [[String]] {
    await bench.commands { body -> [String]? in
        if case .answerApproval(let answer) = body { return [answer.chatID, answer.requestID, "\(answer.decision)"] }
        return nil
    }
}

/// A chat of the sample workspace that no sample state holds: its rows
/// come from its stream.
private func liveChat(_ id: String, title: String) -> PWChat {
    var chat = PWChat()
    chat.chatID = id
    chat.workspaceID = Fixture.chatWorkspaceID
    chat.agent = "claude"
    chat.account = "a"
    chat.model = "opus"
    chat.title = title
    chat.createdMs = 1_794_493_390_000
    chat.activeMs = chat.createdMs
    chat.state = .idle
    return chat
}

private func sessionEvent(_ seq: UInt64, turn: String, _ body: PWAgentEvent.OneOf_Body) -> PWAgentEvent {
    var event = PWAgentEvent()
    event.seq = seq
    event.turnID = turn
    event.tsMs = 1_794_493_391_000 + seq
    event.body = body
    return event
}

private func sessionState(_ state: PWSessionState) -> PWAgentEvent.OneOf_Body {
    var changed = PWSessionStateChanged()
    changed.state = state
    return .sessionState(changed)
}

// MARK: - Two chats side by side

@MainActor @Test func a924_aChatTabDraggedToTheRightEdgeShowsItsOwnChatBesideTheOtherAndEachComposerKeepsItsDraft() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let chat = try #require(scene.controller.chat)
    let first = chat.pane
    #expect(chat.shown?.chatID == tieRule && pane(scene.dock, tieRule) === first)
    #expect(pane(scene.dock, review) == nil, "behind its group's front tab: no pane")

    // "Review before merge" dragged onto the right edge of its own group: a new group there.
    let chats = try scene.group(holding: tab(tieRule))
    try A905Pointer(window: scene.window).drag(from: scene.tab(tab(review)), to: CGPoint(x: chats.maxX - 24, y: chats.midY), in: scene.dock)
    scene.root.layoutSubtreeIfNeeded()
    #expect(try scene.groupID(holding: tab(review)) != scene.groupID(holding: tab(tieRule)))
    #expect(try scene.group(holding: tab(review)).minX > scene.group(holding: tab(tieRule)).maxX - 1, "at the right")
    #expect(scene.dock.model.group(holding: tab(tieRule))?.active == tab(tieRule))

    // Each tab holds a pane of its own, on the screen; the first one is the same view.
    let left = try #require(pane(scene.dock, tieRule))
    let right = try #require(pane(scene.dock, review))
    #expect(left === first, "never made again")
    #expect(left !== right)
    #expect(left.window === scene.window && right.window === scene.window)
    // Each shows its own chat: the approval card at the left, the review at the right.
    #expect(isShown(left, ChatBlockID.allow("req-1")) && !isShown(right, ChatBlockID.allow("req-1")))
    #expect(shownText(right).contains("Review the tie-break change before I merge it."))
    #expect(!shownText(left).contains("Review the tie-break change before I merge it."))
    // Both lists hold their rows.
    let states = Fixture.chatStates()
    #expect(try table(left).numberOfRows == chatRows(try #require(states[tieRule])).count)
    #expect(try table(right).numberOfRows == chatRows(try #require(states[review])).count)
    #expect(try table(right).numberOfRows > 0)
    // The drag used the tab: the chat at the right is the chat in front.
    #expect(chat.shown?.chatID == review && chat.pane === right)
    try scene.png().write(to: shotsDir.appendingPathComponent("a924-two-chats-graphite.png"))

    // Each composer keeps its own draft, through a draw of everything.
    try write("Left words", in: left)
    try write("Right words", in: right)
    chat.changed()
    scene.root.layoutSubtreeIfNeeded()
    #expect(left.composerText?.string == "Left words" && right.composerText?.string == "Right words")
    #expect(left.composer.model.draft == "Left words" && right.composer.model.draft == "Right words")

    // The keyboard in the left composer: that chat is the chat in front, and nothing else changes.
    let leftText = try #require(left.composerText)
    scene.window.makeFirstResponder(leftText)
    scene.root.layoutSubtreeIfNeeded()
    #expect(chat.shown?.chatID == tieRule && chat.hasKeyboard && chat.pane === left)
    #expect(pane(scene.dock, tieRule) === left && pane(scene.dock, review) === right)
    #expect(left.composerText?.string == "Left words" && right.composerText?.string == "Right words")
    #expect(isShown(left, ChatBlockID.allow("req-1")))

    // "+" of the right group opens the new chat there, with a pane of its
    // own; the left one stays, and the review behind it gives its pane up.
    let rightGroup = try scene.groupID(holding: tab(review))
    scene.dock.expectTab(in: rightGroup)
    scene.dock.plusSource?.newChat(nil)
    scene.root.layoutSubtreeIfNeeded()
    let made = try #require(chat.shown?.chatID)
    #expect(made != review && made != tieRule)
    #expect(scene.dock.model.group(rightGroup)?.active == tab(made))
    let third = try #require(pane(scene.dock, made))
    #expect(third.window === scene.window && shownText(third).contains("What should we change?"))
    #expect(pane(scene.dock, tieRule) === left && left.window === scene.window)
    #expect(pane(scene.dock, review) == nil)
    #expect(left.composerText?.string == "Left words")
}

// MARK: - The keys and the clicks of the approvals

@MainActor @Test func a924_returnInTheLeftPaneAnswersTheLeftChatAndAClickOnTheRightAllowAnswersTheRight() async throws {
    try await withA35 { bench in
        // "Review before merge" waits on an approval too.
        let states = Fixture.chatStates()
        var reviewState = try #require(states[review])
        var request = try #require(states[tieRule]?.approvals.first?.request)
        request.requestID = "req-review"
        reviewState.approvals.append(ChatApproval(itemID: "item-review", request: request))
        let samples = bench.chat.sampleState
        bench.chat.sampleState = { $0 == review ? reviewState : samples($0) }

        // Its tab into a group of its own, at the right of the chats.
        let view = bench.window.view
        let chats = try #require(view.model.group(holding: tab(tieRule))).id
        view.change(using: tab(review)) { $0.move(tab(review), to: chats, edge: .right) }
        bench.layout()
        let left = try #require(pane(view, tieRule))
        let right = try #require(pane(view, review))
        #expect(isShown(left, ChatBlockID.allow("req-1")) && isShown(right, ChatBlockID.allow("req-review")))
        try await a35Until("both chats are watched") {
            let subscribed = await bench.host.subscribed
            return subscribed.contains("session:\(tieRule)") && subscribed.contains("session:\(review)")
        }

        // Return with the keyboard in the left pane: the left chat's approval only.
        let window = try #require(view.window)
        window.makeFirstResponder(try #require(left.composerText))
        #expect(bench.chat.shown?.chatID == tieRule)
        #expect(bench.chat.handleKey(try bench.key(36, "\r")))
        try await a35Until("the host got the left answer") { await answers(bench).count == 1 }
        #expect(await answers(bench) == [[tieRule, "req-1", "allowOnce"]])

        // Allow of the right pane (its action, as VoiceOver sends it): the
        // right chat's approval, and the right chat is the chat in front.
        #expect(press(right, ChatBlockID.allow("req-review")))
        try await a35Until("the host got the right answer") { await answers(bench).count == 2 }
        #expect(await answers(bench).last == [review, "req-review", "allowOnce"])
        #expect(bench.chat.shown?.chatID == review)

        // The keyboard in the right pane: Escape denies the right chat's approval.
        window.makeFirstResponder(try #require(right.composerText))
        #expect(bench.chat.shown?.chatID == review && bench.chat.hasKeyboard)
        #expect(bench.chat.handleKey(try bench.key(53, "\u{1B}")))
        try await a35Until("the host got the key of the right pane") { await answers(bench).count == 3 }
        #expect(await answers(bench).last == [review, "req-review", "deny"])

        // With text in the right composer, Return belongs to its text: no answer.
        try write("a question", in: right)
        #expect(!bench.chat.handleKey(try bench.key(36, "\r")))
        #expect(await answers(bench).count == 3)

        // The right chat renamed from its tab's menu, in its own group (card A919).
        view.onRename(tab(review), "Review, second pass")
        try await a35Until("the host got the new title") {
            await bench.commands { body -> PWUpdateChat? in if case .updateChat(let update) = body { update } else { nil } }.count == 1
        }
        let update = await bench.commands { body -> PWUpdateChat? in if case .updateChat(let update) = body { update } else { nil } }.first
        #expect(update?.chatID == review && update?.title == "Review, second pass")
    }
}

// MARK: - On the screen

@MainActor @Test func a924_aRowThatComesToTheChatInTheSecondPaneIsReadAndBehindAnotherTabItIsUnread() async throws {
    try await withA35 { bench in
        bench.chat.windowIsKey = { true }
        let live = liveChat("chat-live", title: "Live chat")
        a35ChangeWork(bench) { $0.chats.append(live) }
        // The live chat in a group of its own at the right; "Tie-break rule" in front.
        let view = bench.window.view
        let chats = try #require(view.model.group(holding: tab(tieRule))).id
        view.change(using: tab(live.chatID)) { $0.move(tab(live.chatID), to: chats, edge: .right) }
        bench.chat.send(ChatTabsAction.select(tieRule))
        bench.layout()
        #expect(bench.chat.shown?.chatID == tieRule)
        let right = try #require(pane(view, live.chatID))
        #expect(right.window === view.window)
        #expect(bench.chat.chatsOnScreen == [tieRule, live.chatID])
        try await a35Until("the live chat is watched") { await bench.host.subscribed.contains("session:\(live.chatID)") }

        // A turn of the live chat, with its row, while the window is key.
        await bench.host.resetSession(live)
        var message = PWItemCompleted()
        message.item.itemID = "m1"
        message.item.kind = .assistantText
        message.item.text = "A row for the second pane."
        await bench.host.sendSession(sessionEvent(1, turn: "t1", sessionState(.running)), of: live.chatID)
        await bench.host.sendSession(sessionEvent(2, turn: "t1", .itemCompleted(message)), of: live.chatID)
        await bench.host.sendSession(sessionEvent(3, turn: "t1", .turnCompleted(PWTurnCompleted())), of: live.chatID)
        await bench.host.sendSession(sessionEvent(4, turn: "t1", sessionState(.idle)), of: live.chatID)
        try await a35Until("the row shows in the second pane") {
            bench.layout()
            right.list.applyPending()
            return shownText(right).contains("A row for the second pane.")
        }
        try await a35Until("the turn ended") { bench.chat.slots[live.chatID]?.model?.state.lastSeq == 4 }
        #expect(!shownText(try #require(pane(view, tieRule))).contains("A row for the second pane."))
        // Read: the seen position moved, the dot is not unread and the count leaves it out.
        var record = live
        record.lastSeq = 4
        a35ChangeWork(bench) { work in
            if let index = work.chats.firstIndex(where: { $0.chatID == live.chatID }) { work.chats[index] = record }
        }
        #expect(bench.chat.dot(of: record) == .idle)
        #expect(bench.chat.railDots().first { $0.id == live.chatID }?.dot == .idle)
        #expect(NextUnread.count(rail: bench.chat.railDots().filter { $0.id == live.chatID }) == 0)
        #expect(bench.chat.shown?.chatID == tieRule, "the row did not take the chat in front")

        // Behind another tab: its tab joins the left group, behind "Tie-break rule".
        view.change { layout in
            layout.move(tab(live.chatID), to: chats, at: Int.max)
            layout.activate(tab(tieRule))
        }
        bench.layout()
        #expect(pane(view, live.chatID) == nil && bench.chat.chatsOnScreen == [tieRule])
        try await a35Until("the live chat is let go") { await bench.host.unsubscribed.contains("session:\(live.chatID)") }
        // A row comes: the host's record says so. It is unread now.
        record.lastSeq = 6
        a35ChangeWork(bench) { work in
            if let index = work.chats.firstIndex(where: { $0.chatID == live.chatID }) { work.chats[index] = record }
        }
        #expect(bench.chat.dot(of: record) == .unread)
        #expect(bench.chat.railDots().first { $0.id == live.chatID }?.dot == .unread)
    }
}

// MARK: - Closing a tab

@MainActor @Test func a924_closingTheSecondGroupsChatTabUnwatchesThatChatAndTheFirstPaneStays() async throws {
    try await withA35 { bench in
        let view = bench.window.view
        let chats = try #require(view.model.group(holding: tab(tieRule))).id
        view.change(using: tab(review)) { $0.move(tab(review), to: chats, edge: .right) }
        // "Tie-break rule" is the chat in front again: a click on its tab.
        let window = try #require(view.window)
        let pointer = A905Pointer(window: window)
        let home = try #require(view.model.group(holding: tab(tieRule)))
        let index = try #require(home.tabs.firstIndex(of: tab(tieRule)))
        let tieRect = view.tabRects(of: home.id)[index]
        try pointer.click(at: CGPoint(x: tieRect.midX, y: tieRect.midY), in: view)
        bench.layout()
        #expect(bench.chat.shown?.chatID == tieRule)
        let left = try #require(pane(view, tieRule))
        let right = try #require(pane(view, review))
        try await a35Until("both chats are watched") {
            let subscribed = await bench.host.subscribed
            return subscribed.contains("session:\(tieRule)") && subscribed.contains("session:\(review)")
        }
        #expect(await bench.host.unsubscribed.isEmpty)

        // The "×" of the right group's chat tab.
        let group = try #require(view.model.group(holding: tab(review)))
        let rect = try #require(view.tabRects(of: group.id).first)
        let close = DockTabArt(tokens: view.tokens).closeRect(in: rect)
        try pointer.click(at: CGPoint(x: close.midX, y: close.midY), in: view)
        bench.layout()
        #expect(view.model.group(holding: tab(review)) == nil, "the tab is closed")
        try await a35Until("the host saw the unwatch") { await bench.host.unsubscribed == ["session:\(review)"] }
        #expect(right.window == nil && pane(view, review) == nil)

        // The first pane stays, with its chat, and so does its stream.
        #expect(pane(view, tieRule) === left && left.window === window)
        #expect(bench.chat.shown?.chatID == tieRule && bench.chat.pane === left)
        #expect(isShown(left, ChatBlockID.allow("req-1")))
        #expect(await bench.host.unsubscribed == ["session:\(review)"])
    }
}

// MARK: - Each pane at its own width

@MainActor @Test func a924_aDragIntoANarrowerGroupRemeasuresThatPaneOnly() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let pointer = A905Pointer(window: scene.window)
    // "Review before merge" under the tools: a pane of its own at their width.
    let tools = try scene.groupID(holding: "changes")
    scene.dock.change(using: tab(review)) { $0.move(tab(review), to: tools, edge: .bottom) }
    scene.root.layoutSubtreeIfNeeded()
    let left = try #require(pane(scene.dock, tieRule))
    let right = try #require(pane(scene.dock, review))
    let leftTable = try table(left)
    let rightTable = try table(right)
    leftTable.layoutSubtreeIfNeeded()
    rightTable.layoutSubtreeIfNeeded()
    let leftWidth = leftTable.bounds.width
    let leftCells = visibleCells(leftTable)
    let before = rightTable.bounds.width
    #expect(!leftCells.isEmpty)

    // Its tab dragged onto the left edge of the tools group: half as wide.
    let toolsRect = try scene.group(holding: "changes")
    try pointer.drag(from: scene.tab(tab(review)), to: CGPoint(x: toolsRect.minX + 30, y: toolsRect.midY), in: scene.dock)
    scene.root.layoutSubtreeIfNeeded()
    #expect(try scene.group(holding: tab(review)).maxX <= toolsRect.midX + 1, "beside the tools, at their left")
    #expect(pane(scene.dock, review) === right, "the same pane, moved")
    scene.window.displayIfNeeded()
    rightTable.layoutSubtreeIfNeeded()
    let width = rightTable.bounds.width
    #expect(width < before - 50)

    // The moved pane's rows are measured at its new width.
    let content = max(0, min(Theme.Chat.columnWidth, width) - 2 * Theme.Chat.sidePadding)
    let cells = visibleCells(rightTable)
    #expect(!cells.isEmpty)
    for cell in cells {
        let body = try #require(cell.subviews.first)
        #expect(abs(body.frame.width - content) <= 1, "\(cell.identifier?.rawValue ?? "")")
    }
    // The other pane kept its width and its rows as they were: nothing made again.
    #expect(leftTable.bounds.width == leftWidth)
    let after = visibleCells(leftTable)
    #expect(after.count == leftCells.count && zip(after, leftCells).allSatisfy { $0 === $1 })
    #expect(pane(scene.dock, tieRule) === left)
}

@MainActor @Test func a924_aSmallerWindowMeasuresTheRowsOfEachPaneAtItsOwnWidth() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    scene.controller.splitChats()
    let left = try #require(pane(scene.dock, tieRule))
    let right = try #require(pane(scene.dock, review))
    // The window made smaller, as `--size` makes the picture: both panes narrower.
    let before = (try table(left).bounds.width, try table(right).bounds.width)
    scene.root.frame = NSRect(x: 0, y: 0, width: 1280, height: 800)
    scene.root.layoutSubtreeIfNeeded()
    for (name, pane, old) in [("left", left, before.0), ("right", right, before.1)] {
        let table = try table(pane)
        table.layoutSubtreeIfNeeded()
        let width = table.bounds.width
        #expect(width < old, "\(name): \(old) then \(width)")
        let content = max(0, min(Theme.Chat.columnWidth, width) - 2 * Theme.Chat.sidePadding)
        let cells = visibleCells(table)
        #expect(!cells.isEmpty)
        for cell in cells {
            let body = try #require(cell.subviews.first)
            #expect(abs(body.frame.width - content) <= 1, "\(name) \(cell.identifier?.rawValue ?? ""): \(body.frame.width) for \(content)")
            // Nothing of a row is cut at its bottom.
            #expect(body.frame.maxY <= cell.bounds.height + 1, "\(name) \(cell.identifier?.rawValue ?? ""): \(body.frame.maxY) in \(cell.bounds.height)")
        }
        // Each row sits at its new place and height, as the picture draws it: none cut, none apart.
        let range = table.rows(in: table.visibleRect)
        for index in range.location..<(range.location + range.length) {
            let row = try #require(table.rowView(atRow: index, makeIfNecessary: false))
            let rect = table.rect(ofRow: index)
            #expect(abs(row.frame.minY - rect.minY) <= 0.5 && abs(row.frame.height - rect.height) <= 0.5, "\(name) row \(index): \(row.frame) for \(rect)")
            let cell = try #require(table.view(atColumn: 0, row: index, makeIfNecessary: false))
            #expect(abs(cell.frame.height - row.frame.height) <= 0.5, "\(name) row \(index): its cell \(cell.frame.height) in \(row.frame.height)")
        }
    }
    try scene.png().write(to: shotsDir.appendingPathComponent("a924-smaller-window.png"))
}

@MainActor @Test func a924_aChangeOfThemeRepaintsEveryPaneOnTheScreen() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    scene.controller.splitChats()
    let left = try #require(pane(scene.dock, tieRule))
    let right = try #require(pane(scene.dock, review))
    scene.style.select("clay")
    scene.root.layoutSubtreeIfNeeded()
    let clay = StyleTokens.of("clay")
    let png = try scene.png()
    try png.write(to: shotsDir.appendingPathComponent("a924-two-chats-after-clay.png"))
    // A point of each pane's background, under its list, and of each composer's box.
    for pane in [left, right] {
        let background = pane.convert(CGPoint(x: 12, y: 160), to: scene.root)
        #expect(close(Snapshotter.color(in: png, at: background), clay.work.color()))
        let box = try #require(find(pane, ComposerID.box))
        let inBox = box.convert(CGPoint(x: 10, y: box.bounds.midY), to: scene.root)
        #expect(close(Snapshotter.color(in: png, at: inBox), clay.raised.color()))
    }
}

// MARK: - A press of the mouse in a pane

/// Clicks at `point`, in the coordinates of the window, with mouse events,
/// as card A41's tests do: the view that the frame view finds there gets
/// the mouse-down, then the mouse-up. A view that tracks the mouse after
/// its mouse-down (a button) gets the mouse-up in its own loop, posted the
/// first time that loop runs.
@MainActor
private func clickWithEvents(at point: NSPoint, in window: NSWindow) throws {
    let frameView = try #require(window.contentView?.superview)
    let hit = try #require(frameView.hitTest(point))
    func event(_ type: NSEvent.EventType) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
    }
    let down = try event(.leftMouseDown)
    let up = try event(.leftMouseUp)
    var tracked = false
    let post = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent(), 0, 0, 0) { _ in
        tracked = true
        NSApp.postEvent(up, atStart: false)
    }
    CFRunLoopAddTimer(CFRunLoopGetMain(), post, .commonModes)
    hit.mouseDown(with: down)
    CFRunLoopTimerInvalidate(post)
    if !tracked { hit.mouseUp(with: up) }
}

@MainActor @Test func a924_aClickOnTheRightPanesListMakesItsChatTheChatInFront() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let chat = try #require(scene.controller.chat)
    scene.controller.splitChats()
    let left = try #require(pane(scene.dock, tieRule))
    let right = try #require(pane(scene.dock, review))
    // The keyboard in the left composer: "Tie-break rule" is the chat in front.
    scene.window.makeFirstResponder(try #require(left.composerText))
    #expect(chat.shown?.chatID == tieRule)
    let pointer = A905Pointer(window: scene.window)

    // A click on a row of the right list, beside the owner's message, with
    // mouse events: the table tracks the mouse until the release.
    let rightTable = try table(right)
    let row = rightTable.rect(ofRow: 0)
    try clickWithEvents(at: rightTable.convert(CGPoint(x: row.minX + 6, y: row.midY), to: nil), in: scene.window)
    scene.root.layoutSubtreeIfNeeded()
    #expect(chat.shown?.chatID == review && chat.pane === right)
    #expect(pane(scene.dock, tieRule) === left && pane(scene.dock, review) === right, "each pane stays in its tab")

    // A click under the rows of the left list, as A905Pointer gives it.
    let leftTable = try table(left)
    let under = leftTable.convert(CGPoint(x: leftTable.bounds.midX, y: leftTable.bounds.maxY - 4), to: scene.dock)
    try pointer.click(at: under, in: scene.dock)
    scene.root.layoutSubtreeIfNeeded()
    #expect(chat.shown?.chatID == tieRule && chat.pane === left)

    // A press that the window sees first (its monitor of mouse-downs), in
    // the right pane: the right chat. One on the tab bar: no change.
    chat.mousePressed(at: right.convert(CGPoint(x: right.bounds.midX, y: right.bounds.midY), to: nil))
    #expect(chat.shown?.chatID == review)
    let bar = try scene.tabRect(tab(tieRule))
    chat.mousePressed(at: scene.dock.convert(CGPoint(x: bar.maxX + 40, y: bar.midY), to: nil))
    #expect(chat.shown?.chatID == review, "the tab bar is no pane")
    // A press in the left pane's composer box, away from its text.
    let box = try #require(find(left, ComposerID.box))
    chat.mousePressed(at: box.convert(CGPoint(x: box.bounds.maxX - 6, y: box.bounds.minY + 6), to: nil))
    #expect(chat.shown?.chatID == tieRule)
}

/// A synchronous test, as card A41's clicks are: the button tracks the
/// mouse in a loop of its own, which must not run while other tests wait.
/// With no host, the answer of the right chat says so above its composer.
@MainActor @Test func a924_aClickWithTheMouseOnTheRightPanesAllowAnswersItAndMakesItTheChatInFront() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let chat = try #require(scene.controller.chat)
    // "Review before merge" waits on an approval too.
    let states = Fixture.chatStates()
    var reviewState = try #require(states[review])
    var request = try #require(states[tieRule]?.approvals.first?.request)
    request.requestID = "req-review"
    reviewState.approvals.append(ChatApproval(itemID: "item-review", request: request))
    let samples = chat.sampleState
    chat.sampleState = { $0 == review ? reviewState : samples($0) }
    scene.controller.splitChats()
    let left = try #require(pane(scene.dock, tieRule))
    let right = try #require(pane(scene.dock, review))
    scene.window.makeFirstResponder(try #require(left.composerText))
    #expect(chat.shown?.chatID == tieRule)

    // Allow of the right pane, clicked with the mouse: its press and its release.
    let allow = try #require(find(right, ChatBlockID.allow("req-review")))
    try clickWithEvents(at: allow.convert(CGPoint(x: allow.bounds.midX, y: allow.bounds.midY), to: nil), in: scene.window)
    scene.root.layoutSubtreeIfNeeded()
    // The right chat was answered (no host here: its own line says so) and is the chat in front.
    let result = "The answer was not sent: no connection to this host"
    #expect(text(right, ChatShellID.notice) == result && isShown(right, ChatShellID.notice))
    #expect(!isShown(left, ChatShellID.notice), "nothing was answered at the left")
    #expect(chat.shown?.chatID == review && chat.pane === right && chat.lastError == result)
    #expect(pane(scene.dock, tieRule) === left && isShown(left, ChatBlockID.allow("req-1")), "the left chat's approval still waits")
}

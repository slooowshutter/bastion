import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A41 from the review of part 5: clicks made of mouse
// events, where `performClick` hides what a table or a button that moves
// does with a click.

/// Clicks at `point`, in the coordinates of the window, as the key window
/// of an active app does: the view that its frame view finds there gets
/// the mouse-down, then the same view gets the mouse-up. (In a test the
/// app is not active and the window is not on the screen, and there
/// `window.sendEvent` gave a mouse-down to no view: measured.) A view that
/// tracks the mouse after its mouse-down, as a table or a button does,
/// waits for the mouse-up in a loop of its own: the mouse-up is posted the
/// first time that loop runs, and the view does not get it a second time.
///
/// It is posted only there: `NSApp.postEvent` stops the run loop that
/// runs, and a stop of the loop of the test runner itself ends the process
/// with status 0, before the tests that are left (seen with lldb).
@MainActor
private func click(at point: NSPoint, in window: NSWindow, clickCount: Int = 1) throws {
    let frameView = try #require(window.contentView?.superview)
    let hit = try #require(frameView.hitTest(point))
    func event(_ type: NSEvent.EventType) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: clickCount, pressure: type == .leftMouseDown ? 1 : 0))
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

/// The middle of `view`, in the coordinates of its window.
@MainActor
private func middle(of view: NSView) -> NSPoint {
    view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
}

@MainActor @Test func a41_aRealClickOnAButtonUnderANoticeSendsItsAction() throws {
    let list = ChatListView()
    let seen = Seen<ChatListAction>()
    list.onAction = { seen.actions.append($0) }
    let window = host(list, size: Theme.Metric.referenceSize)
    list.noticeContext = NoticeContext(agentID: "codex", agentName: "Codex", hostName: "Home Mac")
    let notice = AgentSamples.notices[0]
    var row = NoticeRow(id: "notice-1", gapAbove: .block, level: notice.level, text: notice.text)
    row.action = notice.action
    row.subject = notice.subject
    list.setRows([.notice(row)], hasOlder: false)
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    let cell = try #require(list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true))

    let check = try #require(find(cell, ChatListID.noticeButton("notice-1", 2)))
    #expect(window.contentView?.superview?.hitTest(middle(of: check)) === check, "the label of the button does not take the click")
    try click(at: middle(of: check), in: window)
    #expect(seen.actions == [.notice(rowID: "notice-1", .checkAgain)], "the table under the button does not take the click")
    try click(at: middle(of: try #require(find(cell, ChatListID.noticeButton("notice-1", 0)))), in: window)
    #expect(seen.actions.last == .notice(rowID: "notice-1", .copyInstall("npm install -g @openai/codex")))
}

@MainActor @Test func a41_aDoubleClickOnRestoreWithoutTheCheckDoesNotConfirm() throws {
    let asking = CheckpointCheckModel(problem: .checkNeeded(n: 4, estimatedMs: 95_000))
    let sheet = CheckpointCheckSheet(model: asking)
    let seen = Seen<CheckpointCheckAction>()
    // The owner of the sheet: the first press asks to confirm.
    sheet.onAction = { [weak sheet] action in
        seen.actions.append(action)
        guard let sheet, action == .askNoCheck else { return }
        var model = sheet.model
        model.isConfirmingNoCheck = true
        sheet.model = model
    }
    let window = host(sheet, size: CheckpointCheckSheet.size)
    let button = try #require(find(sheet, CheckpointCheckID.noCheck))

    // The button moves to the right when the confirmation shows: a spot
    // that it covers in both places.
    var confirming = asking
    confirming.isConfirmingNoCheck = true
    let after = CheckpointCheckSheet(model: confirming)
    let afterWindow = host(after, size: CheckpointCheckSheet.size)
    _ = afterWindow
    let moved = try #require(find(after, CheckpointCheckID.noCheck))
    let both = button.convert(button.bounds, to: nil).intersection(moved.convert(moved.bounds, to: nil))
    try #require(!both.isEmpty, "the button moves under the pointer")
    let spot = NSPoint(x: both.midX, y: both.midY)

    try click(at: spot, in: window, clickCount: 1)
    #expect(seen.actions == [.askNoCheck])
    sheet.layoutSubtreeIfNeeded()
    #expect(window.contentView?.superview?.hitTest(spot) === button, "the second click lands on the button that moved")
    try click(at: spot, in: window, clickCount: 2)
    #expect(seen.actions == [.askNoCheck], "the second click of a double click does not confirm")

    // A click of its own confirms, and so does a press by a key.
    try click(at: spot, in: window, clickCount: 1)
    #expect(seen.actions == [.askNoCheck, .restoreNoCheck(n: 4)])
    #expect(press(sheet, CheckpointCheckID.noCheck) && seen.actions.last == .restoreNoCheck(n: 4) && seen.actions.count == 3)

    // The rule itself.
    #expect(asking.noCheckAction(clickCount: 1) == .askNoCheck && asking.noCheckAction(clickCount: 2) == .askNoCheck)
    #expect(confirming.noCheckAction(clickCount: 1) == .restoreNoCheck(n: 4))
    #expect(confirming.noCheckAction(clickCount: 2) == nil && confirming.noCheckAction(clickCount: 3) == nil)
}

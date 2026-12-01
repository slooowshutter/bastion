import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Card A945d, item 2: on the screen, a chat's list applies a change only at
// a display frame (`ChatPane.applyOffScreen` does nothing for a visible
// window). A change of the off state, of the host, of what is open, of the
// notices' context or of the kept notices, and a row that keeps its ID and
// changes, each ask for that frame; the same value again asks for none.
//
// A window ordered in, off the visible desktop or transparent below it, got
// no display frame on this Mac (its occlusion state never turns visible), so
// the frame itself cannot be waited for here: the test reads that the frame
// is asked for (`isFrameScheduled`), then does the frame's work
// (`applyPending`, as `frameTick` does) and finds the buttons following.

private let reason = "Moving to Studio"

/// The reference chat, then the Codex chat's notice "retry" (row `notice-1`).
private func a945dRows() -> [ChatRow] {
    var state = ChatState()
    var reset = BNSessionReset()
    reset.chat = AgentSamples.codexChat
    reset.chat.state = .exited
    reset.chat.pendingApprovals = 0
    ChatStore.reset(&state, reset)
    var notice = BNNotice()
    notice.level = .error
    notice.text = "The chat stopped."
    notice.action = "retry"
    var event = BNAgentEvent()
    event.seq = 1
    event.tsMs = 1_794_493_900_000
    event.body = .notice(notice)
    ChatStore.apply(&state, event)
    return chatRows(ChatSamples.reference()) + chatRows(state)
}

@MainActor @Test func a945d_eachChangeAsksForAFrameAndAtItTheButtonsFollow() throws {
    let pane = ChatPaneView()
    let window = host(pane, size: NSSize(width: 900, height: 2400))
    let list = pane.list
    var rows = a945dRows()
    list.setRows(rows, hasOlder: false)
    pane.applyOffScreen()
    #expect(!list.isFrameScheduled, "the rows are in")
    let retry = ChatListID.noticeButton("notice-1", 0)
    let restorable = try #require(rows.compactMap { row -> UserRow? in if case .user(let user) = row { user } else { nil } }.last { $0.restorePoint != nil })
    func control(_ id: String) -> NSControl? { find(pane, id) as? NSControl }
    #expect(control(retry)?.isEnabled == true && control(ChatBlockID.allow("req-1"))?.isEnabled == true)
    let measured = list.measuredRows

    // The workspace moves: a frame is asked for; until it comes nothing moves; at it, the buttons are off.
    list.offReason = reason
    #expect(list.isFrameScheduled)
    #expect(control(retry)?.isEnabled == true, "nothing before the frame")
    list.applyPending()
    #expect(!list.isFrameScheduled)
    #expect(control(retry)?.isEnabled == false && control(retry)?.toolTip == reason)
    #expect(control(ChatBlockID.allow("req-1"))?.isEnabled == false && control(ChatListID.restore(restorable.id))?.isEnabled == false)
    // Drawn again with the heights they had: the off state measures no row again.
    #expect(list.measuredRows == measured, "\(list.measuredRows - measured) rows measured again")
    // The same value again asks for nothing.
    list.offReason = reason
    #expect(!list.isFrameScheduled)
    // The move is cancelled: on again at the next frame.
    list.offReason = nil
    #expect(list.isFrameScheduled)
    list.applyPending()
    #expect(control(retry)?.isEnabled == true && control(retry)?.toolTip == nil && control(ChatBlockID.allow("req-1"))?.isEnabled == true)

    // The host, what is open, the notices' context and the kept notices each ask for a frame when they change.
    func asks(_ what: String, _ change: () -> Void) {
        change()
        #expect(list.isFrameScheduled, "\(what)")
        list.applyPending()
        change()
        #expect(!list.isFrameScheduled, "\(what) again: no frame")
    }
    asks("the host") { list.host = homeMac }
    let tools = try #require(rows.compactMap { row -> ToolsRow? in if case .tools(let value) = row { value } else { nil } }.first)
    asks("what is open") { list.expanded = [tools.id] }
    asks("the notices' context") { list.noticeContext = NoticeContext(agentID: "codex", agentName: "Codex", hostName: "Home Mac", processLives: false) }
    asks("the kept notices") { list.keptNotices = ["notice-1"] }

    // A row that keeps its ID and changes (a streamed answer): a frame, and at it the new text.
    let index = try #require(rows.firstIndex { if case .text = $0 { true } else { false } })
    guard case .text(var text) = rows[index] else { return }
    text.block = .paragraph([InlineRun("A new answer, streamed in.")])
    rows[index] = .text(text)
    list.setRows(rows, hasOlder: false)
    #expect(list.isFrameScheduled)
    list.applyPending()
    #expect(list.lastChange.reloaded == [text.id])
    // The same rows again ask for nothing.
    list.setRows(rows, hasOlder: false)
    #expect(!list.isFrameScheduled)
    withExtendedLifetime(window) {}
}

/// A list taken out of its window while a frame is asked for (a chat that streams, then another chat in its
/// pane) lets the display link go, and is freed: the link holds it, and fires only on the screen.
@MainActor @Test func a945d_aListTakenOutOfItsWindowWithAFrameAskedForIsFreed() throws {
    weak var gone: ChatListView?
    let pane = ChatPaneView()
    let window = host(pane, size: NSSize(width: 900, height: 1200))
    autoreleasepool {
        let list = ChatListView()
        list.frame = NSRect(x: 0, y: 0, width: 900, height: 1200)
        pane.addSubview(list)
        list.setRows(a945dRows(), hasOlder: false)
        list.offReason = reason
        #expect(list.isFrameScheduled, "a frame is asked for")
        gone = list
        list.removeFromSuperview()
        #expect(!list.isFrameScheduled, "out of its window, it lets the link go")
    }
    #expect(gone == nil, "the list is freed")
    withExtendedLifetime(window) {}
}

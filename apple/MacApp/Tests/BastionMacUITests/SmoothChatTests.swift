import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// The chat moves smoothly (Marc, 28 Nov): the history of a chat that opens
// lands in one draw, not event by event; a part that opens or closes stays
// where it was clicked; a row that grows moves the rows under it at once,
// with the scroll, never in a slide of the table of its own.

private let home = Fixture.workHostID

private func smoothRows() -> [ChatRow] { ChatRows.make(ChatSamples.reference(), timeZone: .gmt, locale: Locale(identifier: "en_US")) }

@MainActor
private final class SmoothList {
    let list = ChatListView()
    let window: NSWindow

    init(_ rows: [ChatRow], height: CGFloat = 420) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: height), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = list
        list.frame = NSRect(x: 0, y: 0, width: 900, height: height)
        list.layoutSubtreeIfNeeded()
        list.setRows(rows, hasOlder: false)
        list.applyPending()
        list.layoutSubtreeIfNeeded()
    }

    /// Where a row's top is, from the top of what shows.
    func offset(_ id: String, in rows: [ChatRow]) throws -> CGFloat {
        let index = try #require(rows.firstIndex { $0.id == id })
        let table = list.tableView
        return table.rect(ofRow: index).minY - table.visibleRect.minY
    }
}

@MainActor @Test func smooth_aPartOpenedAtTheEndStaysUnderThePointer() throws {
    let rows = smoothRows()
    let bench = SmoothList(rows)
    #expect(bench.list.isAtBottom, "a chat opens at its end")
    let tool = try #require(rows.last { if case .tools = $0 { true } else { false } })
    let before = try bench.offset(tool.id, in: rows)

    bench.list.expanded = [tool.id]
    bench.list.applyPending()
    bench.list.layoutSubtreeIfNeeded()
    #expect(bench.list.lastChange.reloaded == [tool.id])
    #expect(abs(try bench.offset(tool.id, in: rows) - before) <= 1, "the group does not go up to show the end")

    bench.list.expanded = []
    bench.list.applyPending()
    bench.list.layoutSubtreeIfNeeded()
    #expect(abs(try bench.offset(tool.id, in: rows) - before) <= 1, "nor when it closes again")
}

@MainActor @Test func smooth_aRowThatGrowsMovesTheRowsUnderItAtOnce() throws {
    let rows = smoothRows()
    let bench = SmoothList(rows, height: 2400)
    let first = try #require(rows.firstIndex { if case .tools = $0 { true } else { false } })
    bench.list.expanded = [rows[first].id]
    bench.list.applyPending()
    let table = bench.list.tableView
    // The table's own animation would leave the row views where they were, for 0.2 s.
    for index in (first + 1)..<min(rows.count, first + 4) {
        let view = try #require(table.rowView(atRow: index, makeIfNecessary: false))
        #expect(abs(view.frame.minY - table.rect(ofRow: index).minY) < 0.5)
    }
}

@MainActor @Test func smooth_aListThatCatchesUpSaysNothingOfAnEmptyChat() throws {
    let bench = SmoothList([])
    let empty = try #require(find(bench.list, ChatListID.empty))
    #expect(!empty.isHidden)
    bench.list.isCatchingUp = true
    #expect(empty.isHidden, "a chat whose history comes is not empty")
    bench.list.isCatchingUp = false
    #expect(!empty.isHidden)
}

// MARK: - The chat in front, on a host in memory

private func smoothRecord(lastSeq: UInt64) -> BNChat {
    var chat = BNChat()
    chat.chatID = "c1"
    chat.workspaceID = "w1"
    chat.agent = "claude"
    chat.title = "c1"
    chat.createdMs = 1
    chat.activeMs = 1
    chat.state = .idle
    chat.lastSeq = lastSeq
    return chat
}

private func smoothEvent(_ seq: UInt64) -> BNAgentEvent {
    var request = BNApprovalRequested()
    request.requestID = "r\(seq)"
    request.toolName = "Bash"
    request.title = "Run a command"
    request.inputJson = #"{"command":"npm test"}"#
    request.options = [.allowOnce, .deny]
    var event = BNAgentEvent()
    event.seq = seq
    event.tsMs = 1_794_493_900_000 + seq
    event.itemID = "item-\(seq)"
    event.body = .approvalRequested(request)
    return event
}

@MainActor @Test func smooth_theHistoryOfTheChatInFrontLandsInOneDraw() async throws {
    let model = try Fixture.shellModel()
    let window = FixtureDock(model: model, state: WorkState())
    var work = WorkState()
    var workspace = BNWorkspace()
    workspace.workspaceID = "w1"
    workspace.name = "w1"
    workspace.state = .ready
    work.workspaces = [workspace]
    work.chats = [smoothRecord(lastSeq: 0)]
    let hosts = model.hosts.map { WorkHost(chip: $0, work: $0.id == home ? work : WorkState()) }
    let link = try await A929Host()
    let connection = link.connection
    let chat = window.chat
    let reader = Task { for await event in connection.chatEvents { chat.receive(event, from: home) } }
    window.work.hosts = { hosts }
    chat.hosts = { hosts }
    chat.connection = { $0 == home ? connection : nil }
    do {
        window.work.show(workspaceID: "w1", onHost: home)
        window.refresh()
        window.root.layoutSubtreeIfNeeded()
        try await a35Until("c1 in front, watched") { await link.host.subscribed.contains("session:c1") }
        let list = try #require(chat.frontSlot?.pane.list)

        // The reset says 12 events follow: none draws until the last.
        await link.host.resetSession(smoothRecord(lastSeq: 12))
        for seq in UInt64(1)...11 { await link.host.sendSession(smoothEvent(seq), of: "c1") }
        try await a35Until("11 events in the model") { chat.frontSlot?.model?.state.lastSeq == 11 }
        #expect(list.tableView.numberOfRows == 0, "no row one by one")
        #expect(list.isCatchingUp, "and no words of an empty chat")

        await link.host.sendSession(smoothEvent(12), of: "c1")
        try await a35Until("the whole history") { chat.frontSlot?.model?.state.approvals.count == 12 && list.tableView.numberOfRows > 0 }
        #expect(!list.isCatchingUp)
    } catch {
        reader.cancel()
        await link.stop()
        throw error
    }
    reader.cancel()
    await link.stop()
}

import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Card F2A: the engine question card and the nested chats in the window
// (CONTRACTS-4.md 9, 11.5, 11.6; finding 1 of review/p4-code-check-1.md).

private let width: CGFloat = 648

private func question(_ id: String = "hub-1", server: String = "notion", options: [PWApprovalOption] = [.allowOnce, .allowAlways, .deny]) -> PWApprovalRequested {
    var request = PWApprovalRequested()
    request.requestID = id
    request.toolName = "mcp__pitwall__\(server)__search"
    request.title = "\(server): search"
    request.inputJson = #"{"query":"tie-break rule"}"#
    request.options = options
    request.server = server
    return request
}

private func approvalRow(_ engine: PWApprovalRequested?, cut: Bool = false) -> ChatRow {
    let id = engine?.requestID ?? "q1"
    return .approval(
        ApprovalRow(
            id: "approval-\(id)", gapAbove: .block, requestID: id, itemID: "",
            summary: ApprovalSummary(title: "Use notion: search", box: "{}", boxIsCommand: false, inputCut: cut), isFirst: true, engineQuestion: engine))
}

@MainActor
private func make(_ row: ChatRow, seen: Seen<ChatListAction>) -> NSView {
    let view = ChatBlockViews.makeView(for: row, width: width, expanded: [], host: nil) { seen.actions.append($0) }
    view.layoutSubtreeIfNeeded()
    return view
}

/// Changes the chats that the hosts of a fixture window list, and draws again.
@MainActor
private func changeWork(_ window: FixtureWindow, _ change: (inout WorkState) -> Void) {
    var hosts = window.review.hosts()
    for index in hosts.indices where hosts[index].chip.id == Fixture.workHostID { change(&hosts[index].work) }
    let fixed = hosts
    window.work.hosts = { fixed }
    window.chat.hosts = { fixed }
    window.review.hosts = { fixed }
    window.work.changed()
}

private func liveChat(_ id: String, title: String, created: UInt64, parent: String = "") -> PWChat {
    var chat = PWChat()
    chat.chatID = id
    chat.workspaceID = Fixture.chatWorkspaceID
    chat.agent = "claude"
    chat.account = "a"
    chat.model = "opus"
    chat.title = title
    chat.createdMs = created
    chat.activeMs = created
    chat.parentChatID = parent
    return chat
}

@MainActor @Test func f2a_engineQuestionShowsThreeButtonsAndSendsAlways() throws {
    let seen = Seen<ChatListAction>()
    let row = approvalRow(question())
    let view = make(row, seen: seen)
    #expect(abs(view.frame.height - ChatBlockViews.height(for: row, width: width, expanded: [])) < 0.5)
    #expect(text(view, NestedRunID.server("hub-1")) == "notion")
    for id in [NestedRunID.allowOnce("hub-1"), NestedRunID.always("hub-1"), NestedRunID.deny("hub-1")] {
        #expect(isShown(view, id), "\(id) shows")
    }
    // The two old buttons are gone.
    #expect(find(view, ChatBlockID.allow("hub-1")) == nil && find(view, ChatBlockID.deny("hub-1")) == nil)
    #expect(press(view, NestedRunID.always("hub-1")))
    #expect(press(view, NestedRunID.allowOnce("hub-1")))
    #expect(press(view, NestedRunID.deny("hub-1")))
    #expect(
        seen.actions == [
            .decide(requestID: "hub-1", option: .allowAlways), .decide(requestID: "hub-1", option: .allowOnce), .decide(requestID: "hub-1", option: .deny),
        ])
    // The hint of the keys stays on the first card.
    #expect(find(view, ChatBlockID.hint) != nil)

    // Only the options of the request.
    let two = make(approvalRow(question(options: [.allowOnce, .deny])), seen: seen)
    #expect(!isShown(two, NestedRunID.always("hub-1")))

    // An input that the host cut: only "Deny" works.
    let cut = make(approvalRow(question(), cut: true), seen: seen)
    #expect((find(cut, NestedRunID.always("hub-1")) as? NSControl)?.isEnabled == false)
    #expect((find(cut, NestedRunID.allowOnce("hub-1")) as? NSControl)?.isEnabled == false)
    #expect((find(cut, NestedRunID.deny("hub-1")) as? NSControl)?.isEnabled == true)
}

@MainActor @Test func f2a_alwaysGoesToTheHostAsAllowAlways() async throws {
    try await withA35 { bench in
        let live = liveChat("chat-live", title: "Live chat", created: 1_794_493_390_000)
        a35ChangeWork(bench) { $0.chats.append(live) }
        #expect(press(bench.shell, ChatTabsID.tab(live.chatID)))
        bench.layout()
        try await a35Until("the chat is watched") { await bench.host.subscribed.contains("session:\(live.chatID)") }
        await bench.host.resetSession(live)
        var event = PWAgentEvent()
        event.seq = 1
        event.tsMs = 1_794_493_391_000
        event.body = .approvalRequested(question())
        await bench.host.sendSession(event, of: live.chatID)
        try await a35Until("the card shows") {
            bench.layout()
            return find(bench.shell, NestedRunID.always("hub-1")) != nil
        }
        #expect(press(bench.shell, NestedRunID.always("hub-1")))
        try await a35Until("the host got the answer") {
            await bench.commands { body -> PWAnswerApproval? in if case .answerApproval(let answer) = body { answer } else { nil } }.count == 1
        }
        let answers = await bench.commands { body -> PWAnswerApproval? in if case .answerApproval(let answer) = body { answer } else { nil } }
        #expect(answers.first?.decision == .allowAlways && answers.first?.requestID == "hub-1" && answers.first?.chatID == live.chatID)
        // Return keeps its meaning: "Allow once".
        #expect(bench.chat.handleKey(try bench.key(36, "\r")))
        try await a35Until("the host got the key") {
            await bench.commands { body -> PWAnswerApproval? in if case .answerApproval(let answer) = body { answer } else { nil } }.count == 2
        }
        let after = await bench.commands { body -> PWAnswerApproval? in if case .answerApproval(let answer) = body { answer } else { nil } }
        #expect(after.last?.decision == .allowOnce)
    }
}

@MainActor @Test func f2a_agentApprovalKeepsItsTwoButtons() throws {
    let seen = Seen<ChatListAction>()
    let row = approvalRow(nil)
    let view = make(row, seen: seen)
    #expect(isShown(view, ChatBlockID.allow("q1")) && isShown(view, ChatBlockID.deny("q1")))
    #expect(findAll(view, prefix: "nested.").isEmpty, "no button of an engine question")
    #expect(abs(view.frame.height - ChatBlockViews.height(for: row, width: width, expanded: [])) < 0.5)
    #expect(press(view, ChatBlockID.allow("q1")))
    #expect(seen.actions == [.answer(requestID: "q1", allow: true)])
}

@MainActor @Test func f2a_nestedRunEventGivesARowThatOpensItsChat() async throws {
    try await withA35 { bench in
        let live = liveChat("chat-live", title: "Live chat", created: 1_794_493_390_000)
        a35ChangeWork(bench) { $0.chats.append(live) }
        #expect(press(bench.shell, ChatTabsID.tab(live.chatID)))
        bench.layout()
        try await a35Until("the chat is watched") { await bench.host.subscribed.contains("session:\(live.chatID)") }
        await bench.host.resetSession(live)
        var run = PWNestedRun()
        run.chatID = "chat-child"
        run.agent = "claude"
        run.model = "haiku"
        run.title = "From the event"
        var event = PWAgentEvent()
        event.seq = 1
        event.tsMs = 1_794_493_391_000
        event.body = .nestedRun(run)
        await bench.host.sendSession(event, of: live.chatID)
        try await a35Until("the row shows") {
            bench.layout()
            return find(bench.shell, NestedRunID.row("chat-child")) != nil
        }
        // The text of the event, not of a record: the host does not list the chat yet.
        #expect(text(bench.shell, NestedRunID.row("chat-child")) == "claude · haiku — From the event")

        // The host lists the nested chat; a click on the row opens it.
        let child = liveChat("chat-child", title: "Renamed later", created: 1_794_493_391_000, parent: live.chatID)
        a35ChangeWork(bench) { $0.chats.append(child) }
        bench.layout()
        #expect(text(bench.shell, NestedRunID.row("chat-child")) == "claude · haiku — From the event")
        #expect(press(bench.shell, NestedRunID.row("chat-child")))
        bench.layout()
        #expect(bench.chat.shown?.chatID == "chat-child")
    }
}

@MainActor @Test func f2a_nestedChatsAreOrderedAndIndented() throws {
    let window = try Fixture.chatWindow(nested: true)
    let shell = window.shell
    _ = host(shell, size: Theme.Metric.referenceSize)
    shell.layoutSubtreeIfNeeded()
    let order = [Fixture.chatIDs[0], Fixture.nestedChatID, Fixture.chatIDs[1], Fixture.chatIDs[2]]
    let frames = try order.map { topFrame(try #require(find(shell, ChatTabsID.tab($0))), in: shell) }
    #expect(zip(frames, frames.dropFirst()).allSatisfy { $0.maxX < $1.minX }, "the nested chat sits right after its parent")

    // The nested tab has the mark, and its title starts further in.
    let nestedTab = try #require(find(shell, ChatTabsID.tab(Fixture.nestedChatID)))
    let plainTab = try #require(find(shell, ChatTabsID.tab(Fixture.chatIDs[1])))
    #expect(find(nestedTab, ChatTabsID.nested(Fixture.nestedChatID)) != nil)
    #expect(find(plainTab, ChatTabsID.nested(Fixture.chatIDs[1])) == nil)
    let nestedInset = topFrame(try #require(find(shell, ChatTabsID.title(Fixture.nestedChatID))), in: nestedTab).minX
    let plainInset = topFrame(try #require(find(shell, ChatTabsID.title(Fixture.chatIDs[1]))), in: plainTab).minX
    #expect(nestedInset > plainInset)

    // An orphan: its parent is not in the list.
    changeWork(window) { work in
        for index in work.chats.indices where work.chats[index].chatID == Fixture.nestedChatID { work.chats[index].parentChatID = "chat-gone" }
    }
    shell.layoutSubtreeIfNeeded()
    let orphan = try #require(find(shell, ChatTabsID.tab(Fixture.nestedChatID)))
    #expect(orphan.toolTip == "Started by another chat")
    #expect(find(orphan, ChatTabsID.nested(Fixture.nestedChatID)) == nil)
}

@MainActor @Test func f2a_headOfANestedChatNamesItsParent() throws {
    let window = try Fixture.chatWindow(nested: true)
    let shell = window.shell
    _ = host(shell, size: Theme.Metric.referenceSize)
    shell.layoutSubtreeIfNeeded()
    // The parent has no head.
    #expect(window.chat.shown?.chatID == Fixture.chatIDs[0])
    #expect(find(shell, ChatShellID.parent) == nil)

    #expect(press(shell, ChatTabsID.tab(Fixture.nestedChatID)))
    shell.layoutSubtreeIfNeeded()
    #expect(text(shell, ChatShellID.parent) == "Started by Tie-break rule")
    #expect(isShown(shell, ChatShellID.parent))
    #expect(press(shell, ChatShellID.parent))
    shell.layoutSubtreeIfNeeded()
    #expect(window.chat.shown?.chatID == Fixture.chatIDs[0])

    // An orphan names no chat and has no link.
    changeWork(window) { work in
        for index in work.chats.indices where work.chats[index].chatID == Fixture.nestedChatID { work.chats[index].parentChatID = "chat-gone" }
    }
    #expect(press(shell, ChatTabsID.tab(Fixture.nestedChatID)))
    shell.layoutSubtreeIfNeeded()
    #expect(text(shell, ChatShellID.parent) == "Started by another chat")
    #expect((find(shell, ChatShellID.parent) as? NSControl)?.isEnabled == false)
}

/// The fixture window drawn as `PitwallApp --fixture --screenshot` draws
/// it (main.swift): a window that never shows, then `Snapshotter`, with
/// no layout and no display frame before.
@MainActor
private func screenshot(_ window: FixtureWindow) throws -> Data {
    _ = NSApplication.shared
    let size = Theme.Metric.referenceSize
    let holder = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
    holder.contentView = window.shell
    return try withExtendedLifetime(holder) { try Snapshotter.png(of: window.shell, size: size) }
}

@MainActor @Test func f2a_theNestedFixtureShowsTheQuestionAndTheRow() throws {
    // `PitwallApp --fixture --nested --screenshot`.
    let window = try Fixture.chatWindow(nested: true)
    let shell = window.shell
    let png = try screenshot(window)
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.01)
    // The chat on the screen is the first sample chat, with its messages.
    #expect(window.chat.shown?.chatID == Fixture.chatIDs[0])
    #expect(window.chat.state.entries.count > 10)
    #expect(findAll(shell, prefix: ChatListID.row("")).filter { !$0.visibleRect.isEmpty }.count >= 5, "the rows of the messages are drawn")
    #expect(isShown(shell, NestedRunID.row(Fixture.nestedChatID)))
    #expect(text(shell, NestedRunID.row(Fixture.nestedChatID)) == "claude · sonnet — Check the tie-break tests")
    #expect(text(shell, NestedRunID.server(Fixture.engineRequestID)) == "notion")
    for id in [NestedRunID.allowOnce(Fixture.engineRequestID), NestedRunID.always(Fixture.engineRequestID), NestedRunID.deny(Fixture.engineRequestID)] {
        #expect(isShown(shell, id), "\(id) is on the screen")
    }
    // Both are inside the part of the list that the window shows.
    for id in [NestedRunID.row(Fixture.nestedChatID), NestedRunID.always(Fixture.engineRequestID)] {
        #expect(find(shell, id).map { !$0.visibleRect.isEmpty } == true, "\(id) is not scrolled away")
    }
    // The default fixture is unchanged: no nested chat, no engine question.
    let plain = try Fixture.chatWindow(nested: false)
    _ = try screenshot(plain)
    #expect(find(plain.shell, ChatTabsID.tab(Fixture.nestedChatID)) == nil)
    #expect(find(plain.shell, NestedRunID.server(Fixture.engineRequestID)) == nil)
    #expect(find(plain.shell, NestedRunID.row(Fixture.nestedChatID)) == nil)
}

@MainActor @Test func f2a_aShortChatDrawsItsRowsInAScreenshot() throws {
    // A short chat (three rows, no scroll) on the screen of a screenshot:
    // the views of its rows are laid out before the picture is drawn (the
    // empty picture of the first round). The default fixture has it too.
    let window = try Fixture.chatWindow()
    window.chat.send(ChatTabsAction.select(Fixture.chatIDs[1]))
    _ = try screenshot(window)
    // The cells of the rows, laid out before the picture: their content
    // sits in the middle column, not at the left edge of the cell.
    let cells = findAll(window.shell, prefix: ChatListID.row("")).filter { $0.superview is NSTableRowView }
    #expect(cells.count >= 3, "the rows of the chat are made: \(cells.count)")
    for cell in cells {
        #expect((cell.subviews.first?.frame.minX ?? 0) > 0, "\(cell.identifier?.rawValue ?? "") is laid out")
    }
}


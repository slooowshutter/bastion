import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private let a3893Chat = ShownChat(hostID: "home", workspaceID: "space", chatID: "chat")

private func a3893State(_ outcome: BNApprovalOutcome? = .deny, by: BNApprovalBy = .user,
                        input: String = #"{"command":"swift test"}"#) -> ChatState {
    var state = ChatState()
    state.chat.chatID = a3893Chat.chatID
    state.chat.workspaceID = a3893Chat.workspaceID
    var tool = BNAgentEvent()
    tool.seq = 1
    tool.turnID = "turn"
    tool.itemID = "step"
    tool.itemCompleted.item = .with {
        $0.itemID = "step"
        $0.kind = .toolCall
        $0.toolKind = .execute
        $0.name = "Bash"
        $0.status = .awaitingApproval
        $0.inputJson = input
    }
    ChatStore.apply(&state, tool)
    var request = BNAgentEvent()
    request.seq = 2
    request.turnID = "turn"
    request.itemID = "step"
    request.approvalRequested = .with {
        $0.toolName = "Bash"
        $0.inputJson = input
        $0.requestID = "request"
        $0.options = [.allowOnce, .deny]
    }
    ChatStore.apply(&state, request)
    if let outcome {
        var decision = BNAgentEvent()
        decision.seq = 3
        decision.turnID = "turn"
        decision.itemID = "step"
        decision.approvalResolved = .with {
            $0.requestID = "request"
            $0.outcome = outcome
            $0.by = by
        }
        ChatStore.apply(&state, decision)
    }
    return state
}

@MainActor private func a3893Row(_ list: ChatListView, _ state: ChatState? = nil) throws -> NSView {
    if let state { list.setRows(chatRows(state), hasOlder: false, state: state, chat: a3893Chat) }
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    return try #require(list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true))
}

@MainActor @Test func a3893_pendingCalloutBecomesOneQuietLineCollapsedAndExpanded() throws {
    let list = ChatListView()
    list.chatID = a3893Chat.chatID
    list.host = homeMac
    let window = host(list, size: NSSize(width: 720, height: 360))
    defer { window.orderOut(nil) }
    let id = ChatBlockID.decision("step")
    let pending = try a3893Row(list, a3893State(nil))
    #expect(find(pending, ChatBlockID.approvalBox("request")) != nil && find(pending, id) == nil)
    let collapsed = try a3893Row(list, a3893State())
    let label = try #require(find(collapsed, id) as? NSTextField)
    #expect(label.stringValue.contains("You denied · Home Mac") && label.stringValue.contains("swift test"))
    #expect(!label.isSelectable && label.accessibilityLabel() == label.stringValue)
    #expect(find(collapsed, ChatBlockID.toolLine("step")) == nil)
    list.expanded = ["step"]
    let open = try a3893Row(list)
    #expect(find(open, ChatBlockID.toolLine("step")) != nil)
    let expanded = try #require(find(open, id) as? NSTextField)
    #expect(expanded.stringValue == label.stringValue)
    let replaced = try a3893Row(list, a3893State(nil))
    #expect(find(replaced, ChatBlockID.approvalBox("request")) != nil && find(replaced, id) == nil)
    list.expanded = []
    list.setRows(chatRows(a3893State()), hasOlder: false)
    let plain = try a3893Row(list)
    #expect(find(plain, id) == nil)
    let ordinaryHeight = list.tableView.rect(ofRow: 0).height
    _ = try a3893Row(list, a3893State(nil))
    let restored = try a3893Row(list, a3893State())
    #expect(find(restored, id) != nil)
    #expect(list.tableView.rect(ofRow: 0).height == ordinaryHeight + Theme.Chat.toolLineHeight)
}

@MainActor @Test func a3893_narrowOutcomeReloadsWithoutChangingToolRowsAndClearsOnSwitch() throws {
    let list = ChatListView()
    list.chatID = a3893Chat.chatID
    let window = host(list, size: NSSize(width: 300, height: 260))
    defer { window.orderOut(nil) }
    let state = a3893State(.allowSession)
    let id = ChatBlockID.decision("step")
    let allowed = try #require(find(try a3893Row(list, state), id) as? NSTextField)
    #expect(allowed.stringValue.contains("You allowed for this chat"))
    #expect(allowed.frame.width > 0 && allowed.maximumNumberOfLines == 1)
    #expect(allowed.frame.maxX <= (allowed.superview?.bounds.maxX ?? 0))
    let cancelled = a3893State(.cancelled, by: .agent)
    #expect(chatRows(state) == chatRows(cancelled))
    let changed = try #require(find(try a3893Row(list, cancelled), id) as? NSTextField)
    #expect(changed.stringValue.contains("Agent cancelled the request"))
    #expect(list.lastChange.reloaded == ["step"])
    list.chatID = "other"
    #expect(find(try a3893Row(list), id) == nil)
    #expect(find(try a3893Row(list, state), id) == nil)
    list.chatID = a3893Chat.chatID
    list.host = HostChip(id: "away", name: "Other Mac", shortName: "Away", colorHex: "")
    #expect(find(try a3893Row(list, state), id) == nil)
}

@MainActor @Test func a3893_quietLineNeverUsesHiddenCutAmbiguousOrUnrelatedCommands() throws {
    let list = ChatListView()
    list.chatID = a3893Chat.chatID
    let window = host(list, size: NSSize(width: 540, height: 240))
    defer { window.orderOut(nil) }
    let id = ChatBlockID.decision("step")
    let state = a3893State()
    let original = try #require(state.entries.first)
    #expect(find(try a3893Row(list, state), id) != nil)
    var unrelated = state
    unrelated.chat.workspaceID = "other"
    #expect(find(try a3893Row(list, unrelated), id) == nil)
    var duplicate = state
    duplicate.entries.append(original)
    #expect(find(try a3893Row(list, duplicate), id) == nil)
    for key in [\BNItem.inputCut, \BNItem.redacted, \BNItem.synthetic, \BNItem.textCut] {
        var hidden = state
        if case .item(var item) = original.body {
            item[keyPath: key] = true
            hidden.entries[0].body = .item(item)
        }
        #expect(find(try a3893Row(list, hidden), id) == nil)
    }
    let masked = a3893State(input: #"{"command":"cat .env"}"#)
    #expect(find(try a3893Row(list, masked), id) == nil)
    let redacted = a3893State(input: #"{"command":"echo [redacted]"}"#)
    #expect(find(try a3893Row(list, redacted), id) == nil)
    list.setRows(chatRows(state), hasOlder: false)
    #expect(find(try a3893Row(list), id) == nil)
}

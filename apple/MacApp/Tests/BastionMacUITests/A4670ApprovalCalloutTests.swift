import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class A4670Chat {
    let list = ChatListView()
    let window: NSWindow
    let seen = Seen<ChatListAction>()
    private let chat = ShownChat(hostID: homeMac.id, workspaceID: "workspace", chatID: "chat")
    private var state = ChatState()

    init(_ layout: PageLayout) {
        state.chat.chatID = chat.chatID
        state.chat.workspaceID = chat.workspaceID
        list.chatID = chat.chatID
        list.host = homeMac
        let settings = AppearanceSettings(defaults: MemoryDefaults())
        settings.layout = layout
        list.appearanceSettings = settings
        window = host(list, size: NSSize(width: 720, height: 480))
        list.onAction = { [seen] in seen.actions.append($0) }
    }

    private func record(_ body: BNAgentEvent.OneOf_Body) {
        var event = BNAgentEvent()
        event.seq = state.lastSeq + 1
        event.turnID = "turn"
        event.itemID = "step"
        event.body = body
        ChatStore.apply(&state, event)
    }

    func ask(_ id: String, command: String) throws {
        let json = try JSONEncoder().encode(["command": command])
        let item = BNItem.with {
            $0.itemID = "step"
            $0.name = "Bash"
            $0.kind = .toolCall
            $0.toolKind = .execute
            $0.inputJson = String(decoding: json, as: UTF8.self)
            $0.status = .running
        }
        record(.itemCompleted(.with { $0.item = item }))
        record(.approvalRequested(.with {
            $0.requestID = id
            $0.toolName = item.name
            $0.inputJson = item.inputJson
            $0.options = [.allowOnce, .deny]
        }))
        record(.itemUpdated(.with {
            $0.item = item
            $0.item.status = .awaitingApproval
        }))
    }

    func resolve(_ id: String, allowed: Bool) {
        record(.approvalResolved(.with {
            $0.requestID = id
            $0.outcome = allowed ? .allowOnce : .deny
            $0.by = .user
        }))
    }

    func render() throws -> NSView {
        list.setRows(chatRows(state), hasOlder: false, state: state, chat: chat)
        list.applyPending()
        list.layoutSubtreeIfNeeded()
        try #require(list.tableView.numberOfRows == 1)
        return try #require(list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true))
    }
}

@MainActor @Test(arguments: [PageLayout.classic, .notion], [true, false])
func a4670_onlyTheRecordedAnswerReplacesTheMountedCommand(_ layout: PageLayout, _ allowed: Bool) throws {
    let chat = A4670Chat(layout)
    defer { chat.window.orderOut(nil) }
    let lines = (1...(Theme.Chat.approvalBoxMaxLines + 1)).map { "echo step \($0)" }
    let command = lines.joined(separator: "\n")
    try chat.ask("ask", command: command)
    let pending = try chat.render()
    let boxID = ChatBlockID.approvalBox("ask")
    let decisionID = ChatBlockID.decision("step")
    let box = try #require(find(pending, boxID) as? NSTextView)
    #expect(box.isSelectable && !box.isEditable && box.string == "$ " + command)
    let scroll = try #require(box.enclosingScrollView)
    #expect(scroll.hasVerticalScroller && box.frame.height > scroll.contentView.bounds.height)
    #expect(isShown(pending, ChatBlockID.approvalLinesNote("ask")))
    let allow = ChatBlockID.allow("ask")
    let deny = ChatBlockID.deny("ask")
    let card = try #require(find(pending, allow)?.superview)
    let words = shownText(card)
    #expect(words.contains("Run a command") && words.contains("on Home Mac"))
    let buttons = card.subviews.compactMap { $0 as? NSButton }
    #expect(buttons.map(\.title) == ["Allow", "Deny"])
    for button in buttons {
        // AppKit exposes the cell as the accessible element for this custom NSButton.
        let element = try #require(button.cell as? NSButtonCell)
        #expect(element.isAccessibilityElement())
        #expect(element.accessibilityRole() == .button && element.isAccessibilityEnabled())
        #expect(element.accessibilityTitle() == button.title || element.accessibilityLabel() == button.title)
    }
    let colors = try #require((card.subviews.first?.layer as? CAGradientLayer)?.colors as? [CGColor])
    if layout == .notion {
        let tone = NotionTone.orange
        let fill = Theme.mix(tone.dot.rgb.color(), Theme.Color.bg, tone.wash.alpha).cgColor
        #expect(colors == [fill, fill])
    } else {
        #expect(colors.first != colors.last)
    }

    // Another device may have answered first. The tap alone must not become a receipt.
    #expect(press(pending, allowed ? deny : allow))
    #expect(chat.seen.actions == [.answer(requestID: "ask", allow: !allowed)])
    let waiting = try chat.render()
    #expect(isShown(waiting, boxID) && find(waiting, decisionID) == nil)
    chat.resolve("ask", allowed: allowed)
    let resolved = try chat.render()
    for id in [boxID, allow, deny, ChatBlockID.approvalLinesNote("ask")] {
        #expect(find(resolved, id) == nil)
    }
    #expect(findAll(resolved, prefix: "chat.choice.").isEmpty)
    let label = try #require(find(resolved, decisionID) as? NSTextField)
    let recorded = allowed ? "You allowed once" : "You denied"
    try #require(label.stringValue == "\(recorded) · Home Mac   echo step 1")
    #expect(label.maximumNumberOfLines == 1 && !label.isSelectable && !label.isEditable)
    #expect(label.accessibilityLabel() == label.stringValue)
    let value = label.attributedStringValue
    let tint = value.attribute(.foregroundColor, at: value.length - 1, effectiveRange: nil) as? NSColor
    #expect(tint == Theme.Color.mute)
    #expect(!chat.window.isVisible)
}

@MainActor @Test(arguments: [PageLayout.classic, .notion])
func a4670_aReplacedRequestIgnoresALateAnswerAndDropsSensitiveDecisionText(_ layout: PageLayout) throws {
    let chat = A4670Chat(layout)
    defer { chat.window.orderOut(nil) }
    let id = ChatBlockID.decision("step")
    try chat.ask("first", command: "echo first")
    chat.resolve("first", allowed: true)
    let first = try chat.render()
    #expect(text(first, id)?.contains("echo first") == true)

    try chat.ask("second", command: "echo second")
    chat.resolve("first", allowed: false)
    let next = try chat.render()
    #expect(text(next, ChatBlockID.approvalBox("second")) == "$ echo second")
    #expect(find(next, id) == nil && !shownText(next).contains("echo first"))
    #expect(find(next, ChatBlockID.allow("first")) == nil && isShown(next, ChatBlockID.deny("second")))
    chat.resolve("second", allowed: false)
    let second = try chat.render()
    #expect(text(second, id) == "You denied · Home Mac   echo second")

    try chat.ask("third", command: "echo [redacted]")
    chat.resolve("third", allowed: true)
    let hidden = try chat.render()
    #expect(find(hidden, id) == nil && !shownText(hidden).contains("echo second"))
    #expect(chat.seen.actions.isEmpty && !chat.window.isVisible)
}

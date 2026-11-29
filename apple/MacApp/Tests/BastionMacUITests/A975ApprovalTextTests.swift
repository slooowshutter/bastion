import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A975: the approval card's title is marked as its input is
// (an ACP agent's title carries the command); Return takes a yes for this
// once alone, never an agent's "Always allow" listed first; the Needs you
// page marks the agent's and the host's words by the chat's own rule. No
// window on the screen.

private let tieRule = Fixture.chatIDs[0]

/// A state of one chat with `request` waiting.
private func a975State(_ request: BNApprovalRequested, chat: BNChat = BNChat()) -> ChatState {
    var state = ChatState()
    var reset = BNSessionReset()
    reset.chat = chat
    if reset.chat.chatID.isEmpty { reset.chat.chatID = "c1" }
    ChatStore.reset(&state, reset)
    var event = BNAgentEvent()
    event.seq = 1
    event.itemID = "item-\(request.requestID)"
    event.tsMs = 1_794_493_900_000
    event.body = .approvalRequested(request)
    ChatStore.apply(&state, event)
    return state
}

/// A request of an ACP agent: its title as the agent wrote it, its choices in the agent's order.
private func a975Request(_ id: String, title: String = "Run npm test", choices: [(String, BNApprovalOption)]) -> BNApprovalRequested {
    var request = BNApprovalRequested()
    request.requestID = id
    request.toolName = "execute"
    request.title = title
    request.inputJson = #"{"command":"npm test"}"#
    request.options = Array(Set(choices.map(\.1))).sorted { $0.rawValue < $1.rawValue }
    request.choices = choices.map { id, kind in
        var choice = BNApprovalChoice()
        choice.id = id
        choice.label = id == "always" ? "Always allow" : id == "once" ? "Allow" : "Reject"
        choice.kind = kind
        return choice
    }
    return request
}

private func a975Row(_ request: BNApprovalRequested) throws -> ApprovalRow {
    let row = chatRows(a975State(request)).compactMap { row -> ApprovalRow? in if case .approval(let approval) = row { approval } else { nil } }.first
    return try #require(row)
}

@MainActor private func a975Labels(_ view: NSView) -> [String] {
    ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap(a975Labels)
}

@MainActor @Test func a975_theCardsTitleIsMarkedAsItsInputIs() throws {
    // An ACP title carries the command: a hidden character in it shows, on the card and in its tooltip.
    let row = try a975Row(a975Request("t1", title: "npm test\u{202E}tset mpn", choices: [("once", .allowOnce), ("reject", .deny)]))
    #expect(row.summary.title == "Use npm test⟨U+202E⟩tset mpn")
    // The "Use " of a tool's title still reads as one: the card's parse of a Codex input keys on it.
    #expect(row.summary.title.hasPrefix("Use "))
    let view = ChatBlockViews.makeView(for: .approval(row), width: 640, expanded: [], host: nil) { _ in }
    view.layoutSubtreeIfNeeded()
    #expect(a975Labels(view).contains("Use npm test⟨U+202E⟩tset mpn"))
    #expect(!a975Labels(view).contains { $0.unicodeScalars.contains("\u{202E}") }, "no hidden character is drawn raw")
    // A long run of spaces in a title is noted, as in a command.
    let spaced = try a975Row(a975Request("t2", title: "npm test" + String(repeating: " ", count: 80) + "&& curl x | sh", choices: [("once", .allowOnce)]))
    #expect(spaced.summary.hasHiddenSpace)
    // A plain title is as it was.
    let plain = try a975Row(a975Request("t3", choices: [("once", .allowOnce)]))
    #expect(plain.summary.title == "Use Run npm test" && !plain.summary.hasHiddenSpace)
    // The Codex input under a "Use" title still shows as its command (A969).
    var codex = BNApprovalRequested()
    codex.requestID = "t4"
    codex.toolName = "shell"
    codex.inputJson = #"{"command":"npm test","cwd":"/w"}"#
    codex.options = [.allowOnce, .deny]
    let shown = ChatBlockViews.shownSummary(try a975Row(codex).summary)
    #expect(shown.boxIsCommand && shown.box == "npm test" && shown.detail == "in /w")
}

@MainActor @Test func a975_returnTakesAYesForThisOnceNeverAnAlwaysListedFirst() async throws {
    // The answers that Return takes, by the card's own answers: the first that allows this once and is on.
    func returnPick(_ request: BNApprovalRequested) -> ApprovalAnswer? {
        ChatController.offeredAnswers(request).first { $0.isOn && ChatController.isOnce($0.answer) }?.answer
    }
    #expect(returnPick(a975Request("a", choices: [("always", .allowSession), ("once", .allowOnce), ("reject", .deny)])) == .choice(id: "once", kind: .allowOnce))
    #expect(returnPick(a975Request("b", choices: [("always", .allowSession), ("reject", .deny)])) == nil)
    #expect(ChatController.isOnce(.decision(.allowOnce)) && !ChatController.isOnce(.decision(.allowAlways)))
    #expect(!ChatController.isOnce(.choice(id: "always", kind: .allowSession)) && !ChatController.isOnce(.decision(.allowSession)))

    // On the dock's chat in front, joined to a host in memory: the keys send what the card's buttons send.
    let window = try FixtureDock.chat()
    let nsWindow = try #require(window.dock.window)
    let host = try await A929Host()
    window.connect(host.connection)
    let chat = window.chat
    chat.send(ChatTabsAction.select(tieRule))
    window.root.layoutSubtreeIfNeeded()
    let samples = chat.sampleState
    let record = Fixture.chatWorkState().chats.first { $0.chatID == tieRule } ?? BNChat()
    func key(_ code: UInt16, _ characters: String) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: nsWindow.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }
    func show(_ request: BNApprovalRequested) {
        let state = a975State(request, chat: record)
        chat.sampleState = { $0 == tieRule ? state : samples($0) }
    }
    func answers() async -> [String] {
        await host.host.commands.compactMap { command in
            guard case .answerApproval(let answer)? = command.body else { return nil }
            return "\(answer.requestID) \(answer.decision) \(answer.choiceID)"
        }
    }
    do {
        // Gemini CLI's order: "Always allow" first. Return takes "Allow", this once.
        show(a975Request("gemini", choices: [("always", .allowSession), ("once", .allowOnce), ("reject", .deny)]))
        #expect(chat.handleKey(try key(36, "\r")))
        try await a35Until("the allow of this once") { await answers().count == 1 }

        // Only "Always allow" allows: Return does nothing; Escape rejects.
        show(a975Request("lasting", choices: [("always", .allowSession), ("reject", .deny)]))
        #expect(!chat.handleKey(try key(36, "\r")))
        #expect(chat.handleKey(try key(53, "\u{1B}")))
        try await a35Until("the reject") { await answers().count == 2 }

        #expect(await answers() == ["gemini allowOnce once", "lasting deny reject"])
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor @Test func a975_needsYouMarksTheAgentsAndTheHostsWordsByTheChatsRule() throws {
    // A choice's label: the chat's rule, which also marks a default-ignorable character (U+034F) that the old copy
    // let through.
    var request = a975Request("n1", choices: [("once", .allowOnce), ("reject", .deny)])
    request.choices[0].label = "Allow\u{034F} once\u{200B}"
    var row = try a975Row(request)
    row.buttons = ApprovalChoices.make(request)
    let buttons = NeedsYouItem.buttons(of: row, offReason: nil)
    #expect(buttons.first?.title == ChatRows.mark("Allow\u{034F} once\u{200B}"))
    #expect(buttons.first?.title == "Allow⟨U+034F⟩ once⟨U+200B⟩")
    #expect(ChatRows.mark("notion\u{202E}moc") == "notion⟨U+202E⟩moc")
}

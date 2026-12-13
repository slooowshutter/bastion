import BastionKit
import SwiftUI
import Testing

@testable import BastionPhoneUI

private func replyState() -> ChatState {
    var state = ChatState()
    state.chat.chatID = "live"
    func line(_ id: String, _ turn: String, _ kind: BNItemKind, _ text: String) -> ChatEntry {
        var item = BNItem()
        item.itemID = id
        item.kind = kind
        item.text = text
        item.synthetic = id == "hidden"
        var entry = ChatEntry(id: id, turnID: turn, tsMs: 1, body: .item(item))
        entry.isStreaming = id == "live"
        return entry
    }
    func end(_ turn: String, _ status: BNTurnStatus) -> ChatEntry {
        var result = ChatTurn()
        result.completed = .with { $0.status = status }
        return ChatEntry(id: "turn-" + turn, turnID: turn, tsMs: 2, body: .turn(result))
    }
    state.entries = [
        line("question", "one", .userMessage, "Owner"),
        line("answer", "one", .assistantText, "**First**"),
        line("live", "one", .assistantText, "Streaming"),
        line("details", "one", .reasoning, "Thoughts"),
        line("hidden", "one", .assistantText, "Hidden"),
        line("command", "one", .toolCall, "Command"),
        line("next", "one", .assistantText, "- ✓\n- marker"),
        end("one", .completed),
        line("part", "two", .assistantText, "Partial"),
        end("two", .failed),
        line("unfinished", "three", .assistantText, "In progress"),
        line("done", "four", .assistantText, "Final"),
        end("four", .completed),
    ]
    return state
}

@MainActor @Test func a3230_eachCompletedTurnOffersOnlyItsOwnAssistantText() {
    let input = PhoneRoot.ChatBlocksInput(chatID: "live", state: replyState(), machine: .home, answers: [:], failed: [],
                                         timeZone: .current, locale: .current)
    let blocks = PhoneRoot.chatBlocks(of: input)
    #expect(blocks.compactMap(\.reply) == ["**First**\n\n- ✓\n- marker", "Final"])
    #expect(blocks.filter { $0.reply != nil }.map(\.id) == ["turn-one", "turn-four"])
    var thread = input
    thread.thread = true
    thread.state.entries.removeAll { $0.id == "answer" || $0.turnID == "four" }
    #expect(PhoneRoot.chatBlocks(of: thread).compactMap(\.reply) == ["- ✓\n- marker"])
    thread.chatID = "other"
    #expect(PhoneRoot.chatBlocks(of: thread).compactMap(\.reply).isEmpty)
}

@MainActor @Test func a3230_copyHonorsTheVisibleTextAndFooterRows() {
    let state = replyState()
    let rows = ChatRows.make(state, nestedRuns: [], timeZone: .current, locale: .current, agents: [])
    let visible = rows.filter { $0.id == "answer#0" || $0.id == "turn-one" || $0.id == "done#0" }
    let result = PhoneReplyText.byFooter(visible, state: state, chatID: "live")
    #expect(result == ["turn-one": "**First**"])
    #expect(PhoneReplyText.byFooter([], state: state, chatID: "live").isEmpty)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3230_copyWritesOnlyAfterAPressAndUsesTheCurrentReply() throws {
    var writes: [String] = []
    let control = PhoneReplyCopy(reply: "Final") { writes.append($0) }.accessibilityIdentifier("sample.copy")
    let (window, page) = PhoneSnapshot.laidOutView(of: control, dynamicTypeSize: .accessibility3)
    defer { withExtendedLifetime(window) {} }
    let copy = try #require(a3012Nodes(page).first { $0.id == "sample.copy" })
    #expect(writes.isEmpty)
    #expect(copy.press())
    #expect(writes == ["Final"])
}
#endif

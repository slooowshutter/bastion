import Foundation
import Testing
@testable import BastionKit

@Test(arguments: [false, true])
func a4661_nonemptyReasoningCannotKeepAPreviewWhenTheHostHidesIt(_ startsHidden: Bool) throws {
    var state = ChatState()
    state.chat.chatID = "chat"
    state.chat.state = .running
    func current() throws -> ReasoningRow {
        let rows = ChatRows.make(state, timeZone: .gmt, locale: .current)
        let thoughts = rows.compactMap { row -> ReasoningRow? in
            guard case .reasoning(let thought) = row else { return nil }
            return thought
        }
        try #require(thoughts.count == 1)
        return try #require(thoughts.first)
    }
    let item = BNItem.with {
        $0.itemID = "thought"
        $0.kind = .reasoning
        $0.redacted = startsHidden
        $0.text = "\n \t\n  First line 👋  \nSecond line"
    }
    var event = BNAgentEvent()
    event.itemID = item.itemID
    event.turnID = "turn"
    event.itemStarted.item = item
    ChatStore.apply(&state, event)
    let live = try current()
    #expect(live.isStreaming && live.redacted == startsHidden)
    #expect(live.title == (startsHidden ? "Thought, hidden" : "Thinking"))
    #expect(live.preview == (startsHidden ? "" : "First line 👋"))
    #expect(live.text == (startsHidden ? "" : item.text))

    event.seq = 1
    event.itemCompleted.item = item
    event.itemCompleted.item.redacted = true
    event.itemCompleted.item.text = "A different final line\nAlso hidden"
    ChatStore.apply(&state, event)
    let final = try current()
    #expect(final.id == live.id && final.redacted && !final.isStreaming)
    #expect(final.title == "Thought, hidden" && final.text.isEmpty && final.preview.isEmpty)
}

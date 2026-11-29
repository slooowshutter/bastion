import Foundation
import Testing

@testable import BastionKit

// Acceptance tests of card A407 in BastionKit: the row of a `nested_run`
// and the order of the chat list with nested chats (CONTRACTS-4.md 11.6,
// 13.2 rule 6). The rules are in the doc comments of `Chat/NestedRuns.swift`.

private func nested(_ chatID: String, agent: String = "claude", model: String = "", title: String = "") -> BNNestedRun {
    var run = BNNestedRun()
    run.chatID = chatID
    run.agent = agent
    run.model = model
    run.title = title
    return run
}

private func chat(_ id: String, parent: String = "") -> BNChat {
    var chat = BNChat()
    chat.chatID = id
    chat.workspaceID = "w1"
    chat.agent = "claude"
    chat.title = "Chat \(id)"
    chat.parentChatID = parent
    return chat
}

private func shape(_ rows: [(chat: BNChat, depth: Int, orphan: Bool)]) -> [String] {
    rows.map { "\($0.chat.chatID)/\($0.depth)\($0.orphan ? "/orphan" : "")" }
}

@Test func a407_nestedRunRowFromEvent() {
    #expect(NestedRuns.row(nested("c9", agent: "claude", model: "sonnet", title: "Review the diff")) == NestedRunRow(chatID: "c9", text: "claude · sonnet — Review the diff"))
    #expect(NestedRuns.row(nested("c9", agent: "codex", title: "Write tests")).text == "codex — Write tests")
    #expect(NestedRuns.row(nested("c9", agent: "claude", model: "opus")).text == "claude · opus — New chat")
    #expect(NestedRuns.row(nested("c9", agent: "opencode")).text == "opencode — New chat")
    // A title is host data: it is kept as it came, never read as markdown.
    #expect(NestedRuns.row(nested("c9", title: "[x](https://a.b) *b*")).text == "claude — [x](https://a.b) *b*")
}

@Test func a407_chatListOrdersNestedUnderParent() {
    let chats = [
        chat("a"), chat("b"), chat("a1", parent: "a"), chat("c"), chat("a2", parent: "a"), chat("a1x", parent: "a1"), chat("b1", parent: "b"),
    ]
    let rows = NestedRuns.ordered(chats)
    #expect(shape(rows) == ["a/0", "a1/1", "a1x/2", "a2/1", "b/0", "b1/1", "c/0"])
    #expect(rows.count == chats.count)
    // A list with no nested chat keeps its order.
    #expect(shape(NestedRuns.ordered([chat("x"), chat("y"), chat("z")])) == ["x/0", "y/0", "z/0"])
    #expect(NestedRuns.ordered([]).isEmpty)
}

@Test func a407_orphanNestedChatAtTop() {
    let rows = NestedRuns.ordered([chat("a"), chat("n1", parent: "elsewhere"), chat("b"), chat("n2", parent: "n1")])
    #expect(shape(rows) == ["a/0", "n1/0/orphan", "n2/1", "b/0"])
    // A chat whose parent was removed is an orphan too, and never lost.
    let alone = NestedRuns.ordered([chat("m", parent: "gone")])
    #expect(shape(alone) == ["m/0/orphan"])
}

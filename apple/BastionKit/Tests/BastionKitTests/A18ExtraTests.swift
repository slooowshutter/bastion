import Foundation
import Testing

@testable import BastionKit

// Unit tests of card A18 for the cases that the acceptance tests do not
// reach. The rules are in the doc comments of `Chat/ChatRows.swift`.

private let utc = TimeZone(identifier: "UTC") ?? .gmt
private let posix = Locale(identifier: "en_US_POSIX")

private func rows(_ state: ChatState) -> [ChatRow] {
    ChatRows.make(state, timeZone: utc, locale: posix)
}

/// Makes a chat from events, as the app does. Each stored event gets the next number.
private struct Chat {
    var state = ChatState()
    var tsMs: UInt64 = 1_794_492_900_000
    var turn = "t1"

    init(_ sessionState: BNSessionState = .idle) {
        state.chat.chatID = "c1"
        state.chat.state = sessionState
    }

    mutating func stored(_ body: BNAgentEvent.OneOf_Body, item: String = "") {
        var event = BNAgentEvent()
        event.seq = state.lastSeq + 1
        event.tsMs = tsMs
        event.turnID = turn
        event.itemID = item
        event.rawRef.segment = 1
        event.body = body
        ChatStore.apply(&state, event)
    }

    mutating func item(_ item: BNItem) {
        var body = BNItemCompleted()
        body.item = item
        stored(.itemCompleted(body), item: item.itemID)
    }

    mutating func user(_ promptID: String, _ text: String) {
        var block = BNPromptBlock()
        block.text = text
        var item = BNItem()
        item.itemID = "prompt-\(promptID)"
        item.kind = .userMessage
        item.blocks = [block]
        self.item(item)
    }

    mutating func checkpoint(_ n: UInt32, _ kind: BNCheckpointKind, restored: Bool = false, savedAs: UInt32 = 0) {
        var body = BNCheckpointEvent()
        body.n = n
        body.kind = kind
        body.restored = restored
        body.savedAs = savedAs
        stored(.checkpoint(body))
    }
}

private func userRows(_ rows: [ChatRow]) -> [UserRow] {
    rows.compactMap { if case .user(let user) = $0 { user } else { nil } }
}

private func toolLines(_ rows: [ChatRow]) -> [ToolLine] {
    rows.compactMap { if case .tools(let tools) = $0 { tools } else { nil } }.flatMap(\.lines)
}

@Test func a18_aFencedCodeBlockThatStreamsIsOneCodeRow() {
    // The fence is not closed yet: the parse must not throw and must keep the text.
    #expect(
        ChatMarkdown.blocks("Run:\n\n```ts\nconst a = 1;\nconst b")
            == [.paragraph([InlineRun("Run:")]), .code(language: "ts", code: "const a = 1;\nconst b")])
}

@Test func a18_aNumberedListKeepsItsNumbers() {
    #expect(
        ChatMarkdown.blocks("3. three\n4. four\n5. five")
            == [
                .listItem(ordinal: 3, depth: 0, [InlineRun("three")]),
                .listItem(ordinal: 4, depth: 0, [InlineRun("four")]),
                .listItem(ordinal: 5, depth: 0, [InlineRun("five")]),
            ])
}

@Test func a18_aToolCallWithoutInputJSONKeepsItsTitle() throws {
    var chat = Chat()
    var running = BNItem()
    running.itemID = "x"
    running.kind = .toolCall
    running.name = "Read"
    running.toolKind = .read
    running.title = "score-fight.ts"
    running.inputJson = #"{"file_path":"web/score-fight.ts"}"#
    running.status = .running
    chat.item(running)

    // The last event of the call has no input: the title stays, and the input
    // that the call had stays too (CONTRACTS-3.md 5.10 rule 1).
    var done = BNItem()
    done.itemID = "x"
    done.kind = .toolCall
    done.name = "Read"
    done.toolKind = .read
    done.title = "score-fight.ts"
    done.status = .completed
    chat.item(done)

    let line = try #require(toolLines(rows(chat.state)).first)
    #expect(line.name == "score-fight.ts")
    #expect(line.inputJSON == #"{"file_path":"web/score-fight.ts"}"#)
}

@Test func a18_onlyTheMessageAfterTheCheckpointHasARestorePoint() {
    var chat = Chat()
    chat.checkpoint(1, .beforePrompt)
    chat.user("p1", "the one right after the checkpoint")
    chat.user("p2", "no checkpoint between the two messages")

    let points = userRows(rows(chat.state)).map(\.restorePoint)
    #expect(points == [1, nil])
}

@Test func a18_anEmptyChatGivesNoRow() {
    #expect(rows(ChatState()).isEmpty)
}

@Test func a18_aMarkdownTableIsOneTableRowWithItsCells() throws {
    var chat = Chat()
    var item = BNItem()
    item.itemID = "text-1"
    item.kind = .assistantText
    item.text = "| Total | Rank |\n|---|---|\n| 9,400 | **1** |\n| 9,000 | |"
    chat.item(item)

    let textRows = rows(chat.state).compactMap { if case .text(let text) = $0 { text } else { nil } }
    #expect(textRows.count == 1, "the whole table is one row")
    let block = try #require(textRows.first?.block)
    #expect(
        block
            == .table(
                header: [[InlineRun("Total")], [InlineRun("Rank")]],
                rows: [[[InlineRun("9,400")], [InlineRun("1", style: .bold)]], [[InlineRun("9,000")], []]]))
}

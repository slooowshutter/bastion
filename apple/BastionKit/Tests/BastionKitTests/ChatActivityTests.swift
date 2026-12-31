import BastionKit
import Foundation
import Testing

@Test func chatActivity_emptyTransientThoughtDoesNotSplitToolsAndLateTextReturns() throws {
    var state = ChatState()
    func rows() -> [ChatRow] { ChatRows.make(state, timeZone: .gmt, locale: Locale(identifier: "en_US")) }
    func tool(_ id: String, _ seq: UInt64) {
        ChatStore.apply(&state, .with {
            $0.seq = seq
            $0.itemID = id
            $0.itemCompleted.item = .with {
                $0.kind = .toolCall
                $0.status = .completed
                $0.toolKind = .read
                $0.name = "Read"
                $0.itemID = id
            }
        })
    }
    tool("first", 1)
    ChatStore.apply(&state, .with {
        $0.itemID = "summary"
        $0.itemStarted.item = .with { $0.kind = .reasoning; $0.itemID = "summary" }
    })
    #expect(rows().map(\.id) == ["first", "summary"])
    tool("second", 2)
    #expect(rows().map(\.id) == ["first"])
    guard case .tools(let tools) = rows().first else { Issue.record("Expected a group of tools"); return }
    #expect(tools.lines.map(\.id) == ["first", "second"])
    let delta = BNAgentEvent.with {
        $0.itemID = "summary"
        $0.itemDelta.channel = .reasoning
        $0.itemDelta.text = "Checking the score."
    }
    ChatStore.apply(&state, delta)
    ChatStore.apply(&state, delta)
    #expect(rows().map(\.id) == ["first", "summary", "second"])
    guard case .reasoning(let thought) = rows().dropFirst().first else { Issue.record("Missing summary"); return }
    #expect(thought.text == delta.itemDelta.text)
}

@Test func chatActivity_displayMaskKeepsTheRecordedToolEvidence() throws {
    for hidden in [false, true] {
        let item = BNItem.with {
            $0.itemID = "call"
            $0.kind = .toolCall
            $0.toolKind = .execute
            $0.status = .completed
            $0.inputJson = #"{"command":"echo sample"}"#
            $0.output = "sample"
            $0.inputCut = !hidden
            $0.redacted = hidden
        }
        var state = ChatState()
        state.entries = [ChatEntry(id: item.itemID, turnID: "turn", tsMs: 1, body: .item(item))]
        let rows = ChatRows.make(state, timeZone: .gmt, locale: .current)
        guard case .tools(let tools) = rows.first else { Issue.record("Missing tool"); return }
        let line = try #require(tools.lines.first)
        let display = line.forDisplay
        #expect(line.inputJSON == item.inputJson && line.output == item.output)
        #expect(!tools.title.contains("sample") && !display.name.contains("sample"))
        #expect(display.command.isEmpty && !display.inputJSON.contains("sample"))
        #expect(display.output == (hidden ? "Sensitive content hidden." : item.output))
    }
}

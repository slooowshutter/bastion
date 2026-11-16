import Foundation
import Testing

@testable import PitwallKit

// Tests of card A38 from the review of part 5: the output that streams
// into a running tool call keeps its start at the limit of an event,
// `TOOL_OUTPUT_EVENT_MAX_BYTES` (CONTRACTS-3.md section 12). The rule is
// in the doc comment of `ChatStore.output(_:_:to:)`.

/// A transient delta of the channel `OUTPUT` for `exec-1`.
private func output(_ text: String, at offset: Int, cut: Bool = false) -> PWAgentEvent {
    var event = PWAgentEvent()
    event.turnID = "t1"
    event.itemID = "exec-1"
    event.itemDelta.channel = .output
    event.itemDelta.text = text
    event.itemDelta.offset = UInt64(offset)
    event.itemDelta.cut = cut
    return event
}

private func row(_ state: ChatState) -> ChatEntry? {
    state.entries.first { $0.id == "exec-1" }
}

private func toolCall(_ state: ChatState) -> PWItem? {
    guard case .item(let item)? = row(state)?.body else { return nil }
    return item
}

@Test func a38_theStreamedOutputKeepsItsStartAtTheLimitOfAnEvent() {
    let limit = Limits.toolOutputEventMaxBytes
    #expect(limit == 262_144, "TOOL_OUTPUT_EVENT_MAX_BYTES of CONTRACTS-3.md section 12")
    var state = AgentSamples.codexState()

    // Up to the limit nothing is cut.
    let start = String(repeating: "a", count: limit - 2)
    ChatStore.apply(&state, output(start, at: 0))
    #expect(toolCall(state)?.output == start && toolCall(state)?.outputCut == false)

    // Two bytes are left: "b" fits, the euro sign (three bytes) does not,
    // and the cut is before it, not inside it.
    var offset = start.utf8.count
    let over = "b\u{20AC}c"
    ChatStore.apply(&state, output(over, at: offset))
    offset += over.utf8.count
    #expect(toolCall(state)?.output == start + "b" && toolCall(state)?.outputCut == true)
    #expect(row(state)?.held[.output] == UInt64(offset), "every byte that came is counted")

    // The next delta at its real offset is taken, not dropped as a gap.
    // No text comes after the cut, not even one byte that would fit.
    ChatStore.apply(&state, output("d", at: offset))
    offset += 1
    #expect(row(state)?.held[.output] == UInt64(offset))
    #expect(toolCall(state)?.output == start + "b")
    // A gap is still dropped.
    ChatStore.apply(&state, output("e", at: offset + 10))
    #expect(row(state)?.held[.output] == UInt64(offset))

    // `item_completed` replaces the output, whatever was held.
    var item = AgentSamples.runningTest
    item.output = "15 passed"
    item.status = .completed
    var completed = PWAgentEvent()
    completed.seq = state.lastSeq + 1
    completed.turnID = "t1"
    completed.itemID = item.itemID
    completed.itemCompleted.item = item
    ChatStore.apply(&state, completed)
    #expect(toolCall(state)?.output == "15 passed" && toolCall(state)?.outputCut == false)
}

@Test func a38_aLateDeltaAboveTheLimitKeepsItsStart() {
    let limit = Limits.toolOutputEventMaxBytes
    var state = AgentSamples.codexState()
    // A late subscriber gets the text so far in one delta (CONTRACTS-3.md
    // 11.2 rule 5), here 20 bytes above the limit: each letter is two bytes.
    let letter = "\u{E9}"
    let text = String(repeating: letter, count: limit / 2 + 10)
    ChatStore.apply(&state, output(text, at: 4_000, cut: true))
    #expect(toolCall(state)?.output == String(repeating: letter, count: limit / 2) && toolCall(state)?.outputCut == true)
    let next = 4_000 + text.utf8.count
    #expect(row(state)?.held[.output] == UInt64(next))
    ChatStore.apply(&state, output("more", at: next))
    #expect(row(state)?.held[.output] == UInt64(next + 4) && toolCall(state)?.output.utf8.count == limit)
}

import Foundation
import Testing

@testable import BastionKit

private func a3900Event(_ seq: UInt64, _ time: UInt64, _ status: BNToolStatus) -> BNAgentEvent {
    var event = BNAgentEvent()
    event.seq = seq
    event.tsMs = time
    event.turnID = "turn"
    event.itemID = "lookup"
    event.itemCompleted.item = .with {
        $0.itemID = "lookup"
        $0.kind = .toolCall
        $0.name = "mcp__bastion__work__query"
        $0.toolKind = .mcp
        $0.status = status
    }
    return event
}

private func a3900Lines(_ state: ChatState) -> [ToolLine] {
    ChatRows.make(state, timeZone: .gmt, locale: .current).flatMap { row -> [ToolLine] in
        guard case .tools(let tools) = row else { return [] }
        return tools.lines
    }
}

@Test func a3900_eachToolUsesOnlyItsRecordedStartAndEnd() throws {
    var state = ChatState()
    ChatStore.apply(&state, a3900Event(1, 200, .running))
    let active = try #require(a3900Lines(state).first)
    #expect(active.recordedDuration == nil && active.status == .running)
    ChatStore.apply(&state, a3900Event(2, 400, .running))
    ChatStore.apply(&state, a3900Event(3, 425, .failed))
    let failed = try #require(a3900Lines(state).first)
    #expect(failed.recordedDuration == "25 ms" && failed.status == .failed)
    #expect(failed.hubCall?.server == "work" && failed.hubCall?.tool == "query")
    let original = try #require(state.entries.first)
    state.entries.append(original)
    let duplicate = a3900Lines(state)
    #expect(duplicate.count == 2 && duplicate.allSatisfy { $0.recordedDuration == nil })
}

@Test func a3900_missingHiddenAndMismatchedEndpointsDoNotShowTimes() throws {
    let start = a3900Event(1, 100, .running)
    let end = a3900Event(2, 900, .completed)
    var hidden = end
    hidden.itemCompleted.item.redacted = true
    var mismatch = end
    mismatch.turnID = "different"
    for events in [[end], [start, hidden], [start, mismatch], [start, a3900Event(2, 90, .completed)]] {
        var state = ChatState()
        for event in events { ChatStore.apply(&state, event) }
        let line = try #require(a3900Lines(state).first)
        #expect(line.recordedDuration == nil)
    }
}

import Foundation
import Testing
@testable import BastionKit

private func a4348State() -> ChatState {
    var state = ChatState()
    let helper = BNItem.with {
        $0.itemID = "root"
        $0.kind = .toolCall
        $0.toolKind = .agent
        $0.status = .completed
        $0.name = "Task"
    }
    let step = BNItem.with {
        $0.itemID = "first"
        $0.kind = .toolCall
        $0.toolKind = .read
        $0.name = "Read"
        $0.title = "Report.swift"
        $0.status = .failed
        $0.parentItemID = helper.itemID
    }
    state.entries = [helper, step].enumerated().map { index, item in
        ChatEntry(id: item.itemID, turnID: "turn", tsMs: UInt64(index + 1), body: .item(item))
    }
    return state
}

@Test func a4348_onlyDirectStepsContributeToTheHelperSummary() throws {
    var state = a4348State()
    let last = BNItem.with {
        $0.itemID = "second"
        $0.kind = .toolCall
        $0.toolKind = .execute
        $0.name = "Bash"
        $0.title = "Local task"
        $0.status = .completed
        $0.parentItemID = "root"
    }
    for (index, status) in [BNToolStatus.running, .completed].enumerated() {
        var event = BNAgentEvent()
        event.seq = UInt64(index + 1)
        event.tsMs = 3
        event.itemID = last.itemID
        event.turnID = "turn"
        event.itemCompleted.item = last
        event.itemCompleted.item.status = status
        ChatStore.apply(&state, event)
    }
    let calls = LoadedToolCall.history(in: state, rows: ChatRows.make(state, timeZone: .gmt, locale: .current))
    try #require(calls.map(\.id) == ["root", "first", "second"])
    let summary = try #require(calls[0].helperSummary)
    #expect(summary.title == "Helper steps · 2 loaded")
    #expect(summary.text == "1. Read · Failed\n2. Ran · Done · 0 ms")
    #expect(calls.dropFirst().allSatisfy { $0.helperSummary == nil })
    #expect(calls[0].recorded(at: 5, hideInput: true).helperSummary == nil)
}

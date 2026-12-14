import Testing
@testable import BastionKit

private func steps63(_ samples: [(String, UInt64, BNToolStatus)], hidden: Bool = false) -> [LoadedToolCall] {
    var state = ChatState()
    for (index, sample) in samples.enumerated() {
        var item = BNItem()
        item.itemID = sample.0
        item.kind = .toolCall
        item.toolKind = .read
        item.name = "Read"
        item.title = "README"
        item.redacted = hidden
        item.status = sample.2
        var event = BNAgentEvent()
        event.seq = UInt64(index + 1)
        event.tsMs = sample.1
        event.itemID = item.itemID
        event.turnID = "turn"
        event.itemCompleted.item = item
        ChatStore.apply(&state, event)
    }
    let rows = ChatRows.make(state, timeZone: .gmt, locale: .current)
    return Array(LoadedToolCall.history(in: state, rows: rows).reversed())
}

@Test func a3763_measuresFromTheConfirmedStartAndCountsParallelTimeOnlyOncePerCall() throws {
    let calls = steps63([("a", 100, .running), ("b", 200, .running), ("a", 300, .running),
                        ("a", 310, .completed), ("b", 230, .failed), ("c", 314, .completed),
                        ("d", 319, .running), ("e", 320, .running), ("e", 320, .cancelled)])
    let series = AgentStepTimes(calls)
    let steps = series.steps
    try #require(steps.map(\.id) == ["b", "a"])
    #expect(steps[0].failed && !steps[1].failed)
    #expect(steps.map(\.offset) == [0, 100])
    #expect(steps.map(\.duration) == [30, 10])
    #expect(steps[0].upper == 0.75 && steps[1].lower == 0.75 && steps[1].upper == 1)
    #expect(series.index(at: 0) == 0 && series.index(at: 0.74) == 0)
    #expect(series.index(at: 0.75) == 1 && series.index(at: 1) == 1)
    #expect(series.index(at: -1) == nil && series.index(at: .nan) == nil)
    #expect(series.index(at: 2) == nil)
    let detail = steps[1].detail(index: 1, of: steps.count)
    #expect(detail.contains("2/2") && detail.contains("+100 ms") && detail.contains("10 ms"))
    #expect(AgentStepTimes(calls + calls).steps.isEmpty)
}

@Test func a3763_rejectsOverflowAndNeverChartsHiddenIncompleteOrBackwardsSteps() throws {
    let events: [(String, UInt64, BNToolStatus)] = [
        ("ok", 4, .running), ("ok", 8, .completed), ("huge", 1, .running), ("huge", .max, .completed)]
    let calls = steps63(events)
    try #require(calls.count == 2)
    #expect(AgentStepTimes(calls).steps.isEmpty)
    #expect(AgentStepTimes(steps63(events, hidden: true)).steps.isEmpty)
    let none = AgentStepTimes(steps63([("a", 200, .running), ("a", 199, .completed), ("b", 201, .running),
                                      ("c", 202, .completed), ("d", 204, .running), ("d", 204, .failed)]))
    #expect(none.steps.isEmpty && none.index(at: 1) == nil)
}

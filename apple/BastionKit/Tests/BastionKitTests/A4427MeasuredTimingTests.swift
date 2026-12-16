import Foundation
import Testing
@testable import BastionKit

private func a4427History(_ events: [(String, UInt64, BNToolStatus)]) -> [LoadedToolCall] {
    var state = ChatState()
    for (id, time, status) in events {
        var event = BNAgentEvent()
        event.seq = state.lastSeq + 1
        event.turnID = "turn"
        event.tsMs = time
        event.itemID = id
        event.itemCompleted.item = .with {
            $0.itemID = id
            $0.kind = .toolCall
            $0.name = "Read"
            $0.toolKind = .read
            $0.status = status
        }
        ChatStore.apply(&state, event)
    }
    let rows = ChatRows.make(state, timeZone: .gmt, locale: .current)
    return Array(LoadedToolCall.history(in: state, rows: rows).reversed())
}

@Test func a4427_overlappingCallsUseTheFilteredStartOrderAndSumOfMeasuredDurations() throws {
    let calls = a4427History([
        ("first", 100, .running), ("second", 200, .running), ("untimed", 250, .completed),
        ("first", 300, .completed), ("second", 800, .failed)
    ])
    let detail = try #require(LoadedToolCall.measuredTiming(of: "second", in: calls))
    #expect(detail.position == 2 && detail.count == 2)
    #expect(detail.offset == "100 ms" && detail.duration == "600 ms")
    #expect(detail.share == 0.75.formatted(.percent.precision(.fractionLength(0))))
    let filtered = calls.filter { $0.id != "first" }
    let only = try #require(LoadedToolCall.measuredTiming(of: "second", in: filtered))
    #expect(only.position == 1 && only.count == 1)
    #expect(only.offset == "0 ms" && only.duration == detail.duration)
    #expect(only.share == 1.0.formatted(.percent.precision(.fractionLength(0))))
    #expect(LoadedToolCall.measuredTiming(of: "first", in: filtered) == nil)
}

@Test func a4427_noTimingForIncompleteZeroOrAmbiguousMeasurements() throws {
    let calls = a4427History([
        ("missing", 50, .completed), ("zero", 60, .running), ("zero", 60, .completed),
        ("timed", 70, .running), ("timed", 80, .failed), ("running", 90, .running)
    ])
    try #require(calls.count == 4)
    for id in ["running", "zero", "missing"] {
        #expect(LoadedToolCall.measuredTiming(of: id, in: calls) == nil)
    }
    let one = try #require(LoadedToolCall.measuredTiming(of: "timed", in: calls))
    #expect(one.count == 1 && one.duration == "10 ms")
    #expect(LoadedToolCall.measuredTiming(of: "timed", in: calls + calls) == nil)
}

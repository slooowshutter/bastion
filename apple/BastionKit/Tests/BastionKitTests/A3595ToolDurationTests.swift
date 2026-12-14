import Foundation
import Testing
@testable import BastionKit

private func event95(_ seq: UInt64, _ time: UInt64, _ status: BNToolStatus) -> BNAgentEvent {
    var item = BNItem()
    item.itemID = "read-doc"
    item.kind = .toolCall
    item.toolKind = .read
    item.title = "README"
    item.name = "Read"
    item.status = status
    if status == .running { item.inputJson = #"{"file":"README"}"# }
    else { item.output = "Doc" }
    var event = BNAgentEvent()
    event.seq = seq
    event.tsMs = time
    event.itemID = item.itemID
    event.turnID = "turn"
    event.itemCompleted.item = item
    return event
}

private func history95(_ entries: [BNAgentEvent]) -> ChatState {
    var state = ChatState()
    for event in entries { ChatStore.apply(&state, event) }
    return state
}

private func call95(_ state: ChatState) -> LoadedToolCall? {
    LoadedToolCall.history(in: state, rows: ChatRows.make(state, timeZone: .gmt, locale: .current)).first
}

@Test(arguments: [BNToolStatus.completed, .failed, .declined, .cancelled])
func a3595_toolDurationSurvivesEveryPageBoundaryAndKeepsTheOriginalTime(_ status: BNToolStatus) throws {
    let events = [event95(1, 200, .running), event95(2, 400, .running), event95(3, 425, status)]
    let live = history95(events)
    let call = try #require(call95(live))
    #expect(call.duration == "25 ms" && call.when == 200)
    #expect(call.input.contains("README") && call.output == "Doc")
    #expect(call.statusWithDuration.contains("25 ms"))
    #expect(call.resultTitle == (call.failed ? "Error · 25 ms" : "Output · 25 ms"))
    var pages = ChatState()
    var reset = BNSessionReset()
    reset.seq = 3
    ChatStore.reset(&pages, reset)
    for event in events.reversed() {
        #expect(ChatStore.prepend(&pages, [event]))
        if event.seq == 3 { #expect(call95(pages)?.durationMs == nil) }
    }
    #expect(pages.entries == live.entries)
    #expect(call95(pages)?.durationMs == 25)
}

@Test func a3595_neverTimeAcrossTurnsOrFromAnUncommittedOrMissingEndpoint() {
    let start = event95(1, 900, .running)
    let result = event95(2, 4_900, .completed)
    var transient = start
    transient.seq = 0
    transient.body = .itemStarted(.with { $0.item = start.itemCompleted.item })
    var update = start
    update.body = .itemUpdated(.with { $0.item = start.itemCompleted.item })
    var stale = result
    stale.turnID = "new"
    var mismatch = result
    mismatch.itemID = "different"
    var hidden = result
    hidden.itemCompleted.item.redacted = true
    for events in [[start], [result], [transient, result], [update, result], [start, stale],
                   [start, mismatch], [start, event95(2, 899, .completed)], [start, result, event95(3, 5900, .failed)]] {
        #expect(call95(history95(events))?.durationMs == nil)
    }
    #expect(call95(history95([start, hidden])) == nil)
    #expect(call95(history95([transient, start, result]))?.duration == "4s")
    #expect(call95(history95([start, event95(2, 900, .completed)]))?.duration == "0 ms")
}

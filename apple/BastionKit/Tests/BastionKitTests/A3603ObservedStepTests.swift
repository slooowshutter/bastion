import Foundation
import Testing

@testable import BastionKit

@Test func a3603_onlyTheMatchingTerminalLineGetsTheObservedDuration() throws {
    var state = ChatState()
    var event = BNAgentEvent()
    event.turnID = "turn"
    event.itemID = "résumé"
    event.itemCompleted.item.itemID = event.itemID
    event.itemCompleted.item.kind = .toolCall
    event.itemCompleted.item.toolKind = .read
    event.itemCompleted.item.status = .running
    event.seq = 1
    event.tsMs = 100
    ChatStore.apply(&state, event)
    let active = ChatRows.make(state, timeZone: .gmt, locale: .current)
    let running = try #require(LoadedToolCall.history(in: state, rows: active).first?.line)
    #expect(LoadedToolCall.Observations(in: state)[running]?.duration == nil)
    event.seq += 1
    event.tsMs += 250
    event.itemCompleted.item.status = .failed
    ChatStore.apply(&state, event)
    let rows = ChatRows.make(state, timeZone: .gmt, locale: .current)
    let call = try #require(LoadedToolCall.history(in: state, rows: rows).first)
    let observed = LoadedToolCall.Observations(in: state)
    #expect(call.duration == "250 ms" && observed[call.line]?.duration == call.duration)
    #expect(observed[running] == nil)
    var stale = call.line
    stale.status = .done
    #expect(observed[stale] == nil)
    stale = call.line
    stale.id = "re\u{301}sume\u{301}"
    #expect(observed[stale] == nil)

    let original = try #require(state.entries.first)
    var alias = event.itemCompleted.item
    alias.status = .awaitingApproval
    let pending = ChatEntry(id: "different", turnID: "turn", tsMs: 99, body: .item(alias))
    for entries in [[original, pending], [pending, original], [original, original]] {
        state.entries = entries
        #expect(LoadedToolCall.Observations(in: state)[call.line] == nil)
        #expect(LoadedToolCall.history(in: state, rows: rows).isEmpty)
    }
}

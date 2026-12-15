import Testing
@testable import BastionKit

private func toolEvent90(_ n: UInt64, _ time: UInt64, _ body: BNAgentEvent.OneOf_Body, turn: String = "current") -> BNAgentEvent {
    var event = BNAgentEvent()
    event.seq = n
    event.tsMs = time
    event.turnID = turn
    event.body = body
    if case .itemCompleted(let value) = body { event.itemID = value.item.itemID }
    return event
}

private func tool90(_ status: BNToolStatus) -> BNAgentEvent.OneOf_Body {
    .itemCompleted(.with {
        $0.item.itemID = "file"
        $0.item.kind = .toolCall
        $0.item.toolKind = .read
        $0.item.name = "Read"
        $0.item.status = status
    })
}

private func current90(_ state: ChatState) -> LoadedToolCall? {
    LoadedToolCall.history(in: state, rows: ChatRows.make(state, timeZone: .gmt, locale: .current)).first
}

private var events90: [BNAgentEvent] {
    [toolEvent90(1, 100, .turnStarted(.init())), toolEvent90(2, 200, .sessionState(.with { $0.state = .running })),
     toolEvent90(3, 300, tool90(.pending)), toolEvent90(4, 500, tool90(.running))]
}

@Test func a3790_elapsedBeginsWithTheConfirmedRunAndStopsAtTheTerminalEvent() throws {
    var state = ChatState()
    for event in events90.dropLast() { ChatStore.apply(&state, event) }
    #expect(current90(state)?.liveDuration(atHostMs: 1_500) == nil)
    ChatStore.apply(&state, events90[3])
    let call = try #require(current90(state))
    #expect(call.when == 300 && call.duration == nil)
    #expect(call.liveDuration(atHostMs: 2_500) == ChatRows.duration(2_000))
    #expect(call.liveDuration(atHostMs: nil) == nil)
    #expect(call.liveDuration(atHostMs: 499) == nil)
    #expect(call.liveDuration(atHostMs: .max) == nil)
    ChatStore.apply(&state, toolEvent90(5, 1_500, tool90(.running)))
    #expect(current90(state)?.liveDuration(atHostMs: 2_500) == ChatRows.duration(1_000))
    ChatStore.apply(&state, toolEvent90(6, 2_500, tool90(.completed)))
    let final = try #require(current90(state))
    #expect(final.liveDuration(atHostMs: 3_000) == nil && final.durationMs == 1_000)
}

@Test func a3790_pagingCannotReviveACompletedOrEarlierTool() {
    var state = ChatState()
    let events = events90
    var reset = BNSessionReset()
    reset.seq = 4
    reset.chat.state = .running
    ChatStore.reset(&state, reset)
    for event in events.reversed() {
        #expect(ChatStore.prepend(&state, [event]))
        #expect((current90(state)?.liveDuration(atHostMs: 2_500) != nil) == (event.seq == 1))
    }
    for body: BNAgentEvent.OneOf_Body in [.sessionExited(.init()), .turnCompleted(.init()), .turnStarted(.init()),
                                         .sessionState(.with { $0.state = .idle }), .sessionState(.with { $0.state = .requiresAction })] {
        var next = state
        ChatStore.apply(&next, toolEvent90(5, 800, body, turn: "new"))
        #expect(current90(next)?.liveDuration(atHostMs: 2_500) == nil)
    }
    var finished = ChatState()
    reset.seq = 5
    ChatStore.reset(&finished, reset)
    #expect(ChatStore.prepend(&finished, [toolEvent90(5, 600, .turnCompleted(.init()))]))
    #expect(ChatStore.prepend(&finished, events))
    #expect(current90(finished)?.liveDuration(atHostMs: 2_500) == nil)
}

@Test func a3790_mismatchedOrUnconfirmedStartsHaveNoLiveTime() {
    for mutate: (inout BNAgentEvent) -> Void in [
        { $0.turnID = "elsewhere" }, { $0.seq = 0 }, { $0.itemID = "other" },
        { $0.tsMs = 0 }, { $0.tsMs = 99 }, { $0.itemCompleted.item.redacted = true }
    ] {
        var state = ChatState()
        var list = events90
        mutate(&list[3])
        for event in list { ChatStore.apply(&state, event) }
        #expect(current90(state)?.liveDuration(atHostMs: 2_500) == nil)
    }
}

@Test func a3790_runBeforeTheFirstStoredEventHasNoLiveClock() {
    var state = ChatState()
    for event in events90.dropLast() { ChatStore.apply(&state, event) }
    ChatStore.apply(&state, toolEvent90(4, 250, tool90(.running)))
    #expect(current90(state)?.liveDuration(atHostMs: 2_500) == nil)
}

import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private func toolEvent93(_ sequence: UInt64, at ms: UInt64, _ body: BNAgentEvent.OneOf_Body) -> BNAgentEvent {
    var event = BNAgentEvent()
    event.seq = sequence
    event.tsMs = ms
    event.turnID = "live"
    event.body = body
    if case .itemCompleted(let item) = body { event.itemID = item.item.itemID }
    return event
}

private func read93(_ status: BNToolStatus) -> BNAgentEvent.OneOf_Body {
    .itemCompleted(.with {
        $0.item.itemID = "report"
        $0.item.kind = .toolCall
        $0.item.toolKind = .read
        $0.item.name = "Read"
        $0.item.status = status
    })
}

@MainActor @Test(arguments: ["watch", "generation", "complete", "next", "paused"])
func a3793_onlyTheCurrentRunningCallUsesTheClockOfItsOwnMac(_ change: String) async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let model = setup.model
    let record = setup.record.id
    let id = "chat-1"
    model.watchChat(id, on: record)
    await phoneEventually("watched session") { model.chat?.state.chat.chatID == id && !model.chatCatchingUp }
    let start = RetryTicks.ms(Date().addingTimeInterval(-15))
    let open = toolEvent93(1, at: start, .turnStarted(.init()))
    let running = toolEvent93(2, at: start, .sessionState(.with { $0.state = .running }))
    let pending = toolEvent93(3, at: start, read93(.pending))
    let launched = toolEvent93(4, at: start + 1_000, read93(.running))
    for event in [open, running, pending, launched] { try await setup.host.pushSessionEvent(event, chat: id) }
    try await setup.upsert(.running, lastSeq: 4)
    await phoneEventually("active tool reached both streams") {
        model.chat?.state.lastSeq == 4 && model.hosts.first?.work.chats.first?.lastSeq == 4
    }
    let watches = await setup.host.subscribes
    let values = try #require(PhoneRoot.chatValues(of: model, recordID: record, workspaceID: "ws-1"))
    let current = try #require(PhoneAgentCalls(model, values: values))
    let call = try #require(current.calls.first)
    let clock = try #require(current.clock)
    let reading = PhoneToolClock.Reading()
    #expect(reading.status(call, on: clock) == "running")
    await reading.sample(clock)
    let label = reading.status(call, on: clock)
    #expect(label.hasPrefix("running · ") && label.hasSuffix("s elapsed"))
    #expect(reading.status(call, on: nil) == "running")
    #expect(call.duration == nil)
    var state = ChatState()
    for event in [open, running, pending] { ChatStore.apply(&state, event) }
    let waiting = try #require(PhoneAgentCalls.loaded(in: state).first)
    #expect(reading.status(waiting, on: clock) == "Pending")
    let wrong = PhoneToolClock(model, owner: current.id, sequence: 3, generation: clock.id.generation)
    let replaced = PhoneToolClock(model, owner: current.id, sequence: 4, generation: clock.id.generation + 1)
    #expect(wrong == nil && replaced == nil)
    #if os(macOS)
    if change == "complete" {
        let sheet = PhoneAgentCallsSheet(calls: current.calls, clock: clock).frame(width: 290)
        let image = try PhoneSnapshot.png(drawing: sheet, dynamicTypeSize: PhoneTheme.largestTextSize)
        Attachment.record(image, named: "a3793-running-narrow.png")
    }
    #endif
    #expect(await setup.host.subscribes == watches)
    let commands = await setup.host.commands.filter { if case .setPresence = $0 { false } else { true } }
    #expect(commands.isEmpty)

    switch change {
    case "watch": model.unwatchChat()
    case "generation": model.modelListsConnection[record, default: 0] += 1
    default:
        var event = toolEvent93(5, at: start + 4_000, read93(.completed))
        if change == "next" {
            event = toolEvent93(5, at: start + 4_000, .turnStarted(.init()))
            event.turnID = "later"
        } else if change == "paused" {
            event = toolEvent93(5, at: start + 4_000, .sessionState(.with { $0.state = .requiresAction }))
        }
        try await setup.host.pushSessionEvent(event, chat: id)
        try await setup.upsert(change == "paused" ? .requiresAction : .running, lastSeq: 5)
        await phoneEventually("new sequence") {
            model.chat?.state.lastSeq == 5 && model.hosts.first?.work.chats.first?.lastSeq == 5
        }
        let next = try #require(PhoneAgentCalls(model, values: values))
        let step = try #require(next.calls.first)
        if let source = next.clock { await reading.sample(source) }
        #expect(reading.status(step, on: next.clock) == step.statusWithDuration)
        if change == "complete" { #expect(step.duration == "3s") }
        if change == "paused" { #expect(next.clock == nil) }
    }
    #expect(reading.status(call, on: clock) == "running")
    let stale = await clock.read()
    #expect(stale == nil)
}

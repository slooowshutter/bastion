import Foundation
import Testing

@testable import PitwallKit

// Acceptance tests of card A38: the buttons of an approval card of part 5,
// and the channel `OUTPUT` of a tool call in the reducer. The rules are in
// the doc comments of `Chat/ApprovalChoices.swift` and of
// `ChatStore.output(_:_:to:)`. CONTRACTS-5.md 9 and 18.3.

private let utc = TimeZone(identifier: "UTC") ?? .gmt
private let posix = Locale(identifier: "en_US_POSIX")

/// A transient delta of the channel `OUTPUT` for `exec-1`.
private func output(_ text: String, at offset: UInt64, cut: Bool = false, seq: UInt64 = 0) -> PWAgentEvent {
    var event = PWAgentEvent()
    event.seq = seq
    event.turnID = "t1"
    event.itemID = "exec-1"
    event.itemDelta.channel = .output
    event.itemDelta.text = text
    event.itemDelta.offset = offset
    event.itemDelta.cut = cut
    return event
}

private func outputOf(_ state: ChatState, _ itemID: String = "exec-1") -> String? {
    for entry in state.entries where entry.id == itemID {
        if case .item(let item) = entry.body { return item.output }
    }
    return nil
}

/// A stored event that replaces `exec-1`.
private func replaced(_ state: ChatState, completed: Bool, output: String = "", status: PWToolStatus) -> PWAgentEvent {
    var item = AgentSamples.runningTest
    item.output = output
    item.status = status
    var event = PWAgentEvent()
    event.seq = state.lastSeq + 1
    event.turnID = "t1"
    event.itemID = item.itemID
    if completed {
        event.itemCompleted.item = item
    } else {
        event.itemUpdated.item = item
    }
    return event
}

@Test func a38_theOutputOfARunningToolCallGrowsAsItComes() {
    var state = AgentSamples.codexState()
    for event in AgentSamples.outputDeltas { ChatStore.apply(&state, event) }
    #expect(outputOf(state) == "PASS score-fight.test.ts\nTests: 15 passed\n")

    // A repeat and a gap are dropped; an empty text changes nothing.
    ChatStore.apply(&state, AgentSamples.outputDeltas[1])
    ChatStore.apply(&state, output("lost", at: 999))
    ChatStore.apply(&state, output("", at: 42))
    #expect(outputOf(state) == "PASS score-fight.test.ts\nTests: 15 passed\n")
    ChatStore.apply(&state, output("Done in 2.1s\n", at: 42))
    #expect(outputOf(state) == "PASS score-fight.test.ts\nTests: 15 passed\nDone in 2.1s\n")

    // An update with no output keeps what streamed; the row stays where it is.
    let place = state.entries.firstIndex { $0.id == "exec-1" }
    ChatStore.apply(&state, replaced(state, completed: false, status: .running))
    #expect(outputOf(state) == "PASS score-fight.test.ts\nTests: 15 passed\nDone in 2.1s\n")
    #expect(state.entries.firstIndex { $0.id == "exec-1" } == place)
    ChatStore.apply(&state, output("more\n", at: 55))
    #expect(outputOf(state)?.hasSuffix("Done in 2.1s\nmore\n") == true)

    // `item_completed` replaces it, and a late delta changes nothing.
    ChatStore.apply(&state, replaced(state, completed: true, output: "15 passed", status: .completed))
    #expect(outputOf(state) == "15 passed")
    ChatStore.apply(&state, output("late\n", at: 60))
    #expect(outputOf(state) == "15 passed")
}

@Test func a38_aLateSubscriberAndADeltaForAnotherRow() {
    var state = AgentSamples.codexState()
    // The host cut what came before: the delta starts the output.
    ChatStore.apply(&state, output("…15 passed\n", at: 4_000, cut: true))
    #expect(outputOf(state) == "…15 passed\n")
    ChatStore.apply(&state, output("next\n", at: 4_000 + UInt64("…15 passed\n".utf8.count)))
    #expect(outputOf(state) == "…15 passed\nnext\n")

    // A cut delta when something is held is a gap.
    ChatStore.apply(&state, output("again", at: 1, cut: true))
    #expect(outputOf(state) == "…15 passed\nnext\n")

    // Not a tool call, or a tool call that ended: nothing.
    let before = state
    var other = output("x", at: 0)
    other.itemID = "prompt-p1"
    ChatStore.apply(&state, other)
    other.itemID = "no-such-item"
    ChatStore.apply(&state, other)
    #expect(state == before)

    // The rows show it: the line of the tool call has the output that streamed.
    let rows = ChatRows.make(state, timeZone: utc, locale: posix)
    let lines = rows.compactMap { row -> [ToolLine]? in
        if case .tools(let tools) = row { return tools.lines }
        return nil
    }.flatMap { $0 }
    #expect(lines.first { $0.id == "exec-1" }?.output == "…15 passed\nnext\n")
}

@Test func a38_afterPrependTheNextOutputDeltaAtItsOffsetIsKept() {
    // The client joined at seq 2: the stored update of `exec-1` and the
    // streamed output are newer than the page that `read_events` gives later.
    var state = ChatState()
    var reset = PWSessionReset()
    reset.chat = AgentSamples.codexChat
    reset.seq = 2
    ChatStore.reset(&state, reset)
    ChatStore.apply(&state, replaced(state, completed: false, status: .running))
    for event in AgentSamples.outputDeltas { ChatStore.apply(&state, event) }
    #expect(outputOf(state) == "PASS score-fight.test.ts\nTests: 15 passed\n")

    // The older page: the turn runs, then the stored start of `exec-1`.
    var running = PWAgentEvent()
    running.seq = 1
    running.turnID = "t1"
    running.sessionState.state = .running
    var started = PWAgentEvent()
    started.seq = 2
    started.turnID = "t1"
    started.itemID = "exec-1"
    started.itemStarted.item = AgentSamples.runningTest
    #expect(ChatStore.prepend(&state, [running, started]))
    #expect(outputOf(state) == "PASS score-fight.test.ts\nTests: 15 passed\n")
    #expect(state.entries.filter { $0.id == "exec-1" }.count == 1)

    // The next delta at the real offset is kept.
    ChatStore.apply(&state, output("Done in 2.1s\n", at: 42))
    #expect(outputOf(state) == "PASS score-fight.test.ts\nTests: 15 passed\nDone in 2.1s\n")
}

@Test func a38_theButtonsOfEachShapeOfRequest() {
    // Choices of an ACP agent, in their order, with their styles.
    #expect(ApprovalChoices.make(AgentSamples.choicesApproval) == [
        ApprovalButton(id: "once", title: "Allow once", style: .allow, answer: .choice(id: "once", kind: .allowOnce)),
        ApprovalButton(id: "always", title: "Always allow", style: .allow, answer: .choice(id: "always", kind: .allowSession)),
        ApprovalButton(id: "reject", title: "Reject", style: .deny, answer: .choice(id: "reject", kind: .deny)),
    ])
    #expect(ApprovalChoices.denyNote(AgentSamples.choicesApproval) == "This agent ends its turn after a deny.")

    // Codex: the options of part 3, and "Deny and stop" third.
    #expect(ApprovalChoices.make(AgentSamples.denyAndStopApproval) == [
        ApprovalButton(id: "allowOnce", title: "Allow", style: .allow, answer: .decision(.allowOnce)),
        ApprovalButton(id: "deny", title: "Deny", style: .deny, answer: .decision(.deny)),
        ApprovalButton(id: "denyAndStop", title: "Deny and stop", style: .deny, answer: .decision(.denyAndStop)),
    ])
    #expect(ApprovalChoices.denyNote(AgentSamples.denyAndStopApproval) == nil)

    // No usable choice: one "Deny".
    #expect(ApprovalChoices.make(AgentSamples.noChoiceApproval) == [ApprovalButton(id: "deny", title: "Deny", style: .deny, answer: .decision(.deny))])
    #expect(ApprovalChoices.denyNote(AgentSamples.noChoiceApproval) == "This agent ends its turn after a deny.")

    // A choice with an empty label reads as its ID; a kind that is not allow has the look of deny.
    var odd = AgentSamples.choicesApproval
    odd.choices[0].label = ""
    odd.choices[1].kind = .denyAndStop
    let buttons = ApprovalChoices.make(odd)
    #expect(buttons[0].title == "once" && buttons[1].style == .deny)

    // Never a card with no button.
    var empty = PWApprovalRequested()
    empty.requestID = "0:9"
    empty.options = [.allowSession, .denyAndStop]
    #expect(ApprovalChoices.make(empty).map(\.id) == ["denyAndStop"])
    #expect(ApprovalChoices.make(PWApprovalRequested()).map(\.id) == ["deny"])

    // A request of part 3 is shown as before.
    #expect(ApprovalChoices.isPartThree(ChatSamples.reference().approvals[0].request))
    #expect(!ApprovalChoices.isPartThree(AgentSamples.choicesApproval) && !ApprovalChoices.isPartThree(AgentSamples.denyAndStopApproval) && !ApprovalChoices.isPartThree(AgentSamples.noChoiceApproval))
}

@Test func a38_theRowsOfACardOfPartFive() {
    let rows = ChatRows.make(AgentSamples.openCodeState(), timeZone: utc, locale: posix)
    let approvals = rows.compactMap { row -> ApprovalRow? in
        if case .approval(let approval) = row { return approval }
        return nil
    }
    #expect(approvals.count == 1)
    #expect(approvals.first?.buttons.map(\.id) == ["once", "always", "reject"])
    #expect(approvals.first?.denyNote == "This agent ends its turn after a deny.")

    // The reason of Codex is the detail line of its card.
    let codex = ChatRows.make(AgentSamples.codexState(), timeZone: utc, locale: posix).compactMap { row -> ApprovalRow? in
        if case .approval(let approval) = row { return approval }
        return nil
    }
    #expect(codex.first?.summary.detail == "May I access the linked Git worktree metadata to stage and commit note.txt?")
    #expect(codex.first?.buttons.map(\.title) == ["Allow", "Deny", "Deny and stop"] && codex.first?.denyNote == nil)

    // Part 3 is unchanged.
    let reference = ChatRows.make(ChatSamples.reference(), timeZone: utc, locale: posix).compactMap { row -> ApprovalRow? in
        if case .approval(let approval) = row { return approval }
        return nil
    }
    #expect(reference.first?.buttons == [] && reference.first?.denyNote == nil)
}

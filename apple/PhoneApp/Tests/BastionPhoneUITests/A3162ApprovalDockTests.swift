import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func a3162Command(_ id: String, seq: UInt64) -> BNAgentEvent {
    var event = phoneApproval(id, tool: "Bash", seq: seq)
    event.approvalRequested.inputJson = #"{"command":"swift test","description":"Run the tests"}"#
    return event
}

@MainActor private func a3162Live(
    _ state: ChatState, answers: [PhoneApprovalKey: PhoneApprovalAnswer] = [:], failed: Set<PhoneApprovalKey> = []
) -> ChatLive {
    var values = ChatValues.sample
    values.blocks = PhoneRoot.chatBlocks(of: .init(
        chatID: values.chatID, state: state, machine: .home, answers: answers, failed: failed,
        timeZone: .gmt, locale: .current))
    return ChatLive(values: values, actions: .none)
}

@MainActor @Test func a3162_hostResolutionAdvancesTheDockAndLeavesTheTranscriptAlone() throws {
    var state = ChatState()
    ChatStore.apply(&state, a3162Command("first", seq: 1))
    ChatStore.apply(&state, a3162Command("second", seq: 2))
    let live = a3162Live(state)
    let dock = try #require(PhoneApprovalDock(live))
    #expect(dock.entryID == "approval-first")
    #expect(dock.approval.machine == .home)
    #expect(dock.approval.command == "swift test")
    #expect(dock.approval.detail == "Run the tests")
    #expect(live.values.blocks.map(\.id) == ["approval-first", "approval-second"])
    var resolved = BNAgentEvent()
    resolved.seq = 3
    resolved.approvalResolved.requestID = "first"
    resolved.approvalResolved.outcome = .deny
    ChatStore.apply(&state, resolved)
    #expect(PhoneApprovalDock(a3162Live(state))?.entryID == "approval-second")
    resolved.seq = 4
    resolved.approvalResolved.requestID = "second"
    resolved.approvalResolved.outcome = .allowOnce
    ChatStore.apply(&state, resolved)
    #expect(PhoneApprovalDock(a3162Live(state)) == nil)
    #expect(a3162Live(state).values.blocks.isEmpty)
}

@MainActor @Test func a3162_readOnlyAndStructuredCardsStayInPlace() throws {
    #expect(PhoneApprovalDock(ChatLive(values: .sample, actions: .none)) == nil)
    var state = ChatState()
    state.approvals = [ChatApproval(itemID: "edit", request: AgentSamples.choicesApproval)]
    #expect(PhoneApprovalDock(a3162Live(state)) == nil)
    state.approvals.append(ChatApproval(itemID: "run", request: AgentSamples.denyAndStopApproval))
    let live = a3162Live(state)
    let dock = try #require(PhoneApprovalDock(live))
    #expect(dock.key.requestID == AgentSamples.denyAndStopApproval.requestID)
    #expect(dock.approval.request?.options == [.allowOnce, .deny, .denyAndStop])
    #expect(live.values.blocks.count == 2)
}

@MainActor @Test func a3162_wrongChatAndDisconnectedOrStaleValuesCannotAnswer() throws {
    var state = ChatState()
    ChatStore.apply(&state, a3162Command("run", seq: 1))
    var live = a3162Live(state)
    let calls = A716Answers()
    live.actions.answer = { calls.add($0, $1, $2, $3) }
    let request = try #require(state.approvals.first?.request)
    let button = try #require(ApprovalButtons.buttons(for: request)?.first)
    let first = try #require(PhoneApprovalDock(live))
    live.values.connected = false
    try #require(PhoneApprovalDock(live)).buttons.tap(button)
    live.values.connected = true
    live.values.catchingUp = true
    try #require(PhoneApprovalDock(live)).buttons.tap(button)
    live.values.catchingUp = false
    live.values.hostRow = PairedHostRow(recordID: "r", name: "Home Mac", row: .unreachable)
    try #require(PhoneApprovalDock(live)).buttons.tap(button)
    live.values.hostRow = nil
    live.values.chatID = live.values.tabs[1].id
    #expect(PhoneApprovalDock(live) == nil)
    #expect(PhoneApprovalDock.locked(live.values))
    #expect(calls.all.isEmpty)
    live.values.tabs[0].selected = false
    live.values.tabs[1].selected = true
    let other = try #require(PhoneApprovalDock(live))
    #expect(other.key != first.key)
    other.buttons.tap(button)
    #expect(calls.all.map(\.chatID) == [live.values.chatID])
    #expect(calls.all.map(\.requestID) == [request.requestID])
}

@MainActor @Test func a3162_answeringAndRetryUseTheHostChoice() throws {
    var event = a3162Command("run", seq: 1)
    event.approvalRequested.choices = AgentSamples.choicesApproval.choices
    var state = ChatState()
    ChatStore.apply(&state, event)
    let calls = A716Answers()
    let choice = try #require(ApprovalButtons.buttons(for: event.approvalRequested)?.last)
    let key = PhoneApprovalKey(chatID: ChatValues.sample.chatID, requestID: "run")
    let pending = PhoneApprovalAnswer(decision: choice.decision, choiceID: choice.choiceID)
    var live = a3162Live(state, answers: [key: pending], failed: [key])
    live.actions.answer = { calls.add($0, $1, $2, $3) }
    let sending = try #require(PhoneApprovalDock(live))
    #expect(sending.approval.answering == pending)
    #expect(!sending.buttons.showsFailure)
    sending.buttons.tap(choice)
    #expect(calls.all.isEmpty)
    live.values = a3162Live(state, failed: [key]).values
    let retry = try #require(PhoneApprovalDock(live))
    #expect(retry.buttons.showsFailure)
    retry.buttons.tap(choice)
    #expect(calls.all.map(\.choiceID) == [choice.choiceID])
    #expect(calls.all.map(\.decision) == [choice.decision])
}

#if os(macOS)
@MainActor @Test func a3162_chatWithALongPendingCommandDraws() throws {
    var state = ChatState()
    var event = a3162Command("run", seq: 1)
    event.approvalRequested.inputJson = #"{"command":"swift test\#(String(repeating: " --verbose", count: 40))"}"#
    ChatStore.apply(&state, event)
    let live = a3162Live(state)
    let screen = ChatScreen(values: live.values, actions: live.actions)
    expectThemePicture(try phonePicture(screen), "the chat with a long command in its dock")
}
#endif

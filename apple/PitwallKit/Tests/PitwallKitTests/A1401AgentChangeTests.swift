import Foundation
import Testing

@testable import PitwallKit

// Tests of card A1401: the agent of a chat changes in the middle
// (CONTRACTS-14.md 8.1). The button of the line of a change, the agents of
// the limit card, item IDs that repeat in one chat, and the rows that they
// give.

// MARK: - Events by hand

private func event(_ seq: UInt64, turn: String, item: String = "", _ body: PWAgentEvent.OneOf_Body) -> PWAgentEvent {
    var event = PWAgentEvent()
    event.seq = seq
    event.tsMs = 1_000 + seq
    event.turnID = turn
    event.itemID = item
    event.body = body
    if seq > 0 { event.rawRef.segment = 1 }
    return event
}

private func text(_ id: String, _ text: String) -> PWItem {
    var item = PWItem()
    item.itemID = id
    item.kind = .assistantText
    item.text = text
    return item
}

private func tool(_ id: String, _ status: PWToolStatus, output: String = "") -> PWItem {
    var item = PWItem()
    item.itemID = id
    item.kind = .toolCall
    item.name = "Bash"
    item.toolKind = .execute
    item.title = "npm test"
    item.status = status
    item.output = output
    return item
}

private func started(_ item: PWItem, turn: String) -> PWAgentEvent {
    var body = PWItemStarted()
    body.item = item
    return event(0, turn: turn, item: item.itemID, .itemStarted(body))
}

private func storedStart(_ seq: UInt64, _ item: PWItem, turn: String) -> PWAgentEvent {
    var body = PWItemStarted()
    body.item = item
    return event(seq, turn: turn, item: item.itemID, .itemStarted(body))
}

private func delta(_ item: String, turn: String, _ text: String, offset: UInt64, channel: PWDeltaChannel = .text) -> PWAgentEvent {
    var body = PWItemDelta()
    body.channel = channel
    body.text = text
    body.offset = offset
    return event(0, turn: turn, item: item, .itemDelta(body))
}

private func completed(_ seq: UInt64, _ item: PWItem, turn: String) -> PWAgentEvent {
    var body = PWItemCompleted()
    body.item = item
    return event(seq, turn: turn, item: item.itemID, .itemCompleted(body))
}

private func turnEnd(_ seq: UInt64, turn: String) -> PWAgentEvent {
    var body = PWTurnCompleted()
    body.status = .completed
    return event(seq, turn: turn, .turnCompleted(body))
}

private func notice(_ seq: UInt64, _ text: String, subject: String) -> PWAgentEvent {
    var body = PWNotice()
    body.level = .info
    body.text = text
    body.action = "agent_changed"
    body.subject = subject
    return event(seq, turn: "", .notice(body))
}

private func approval(_ seq: UInt64, request: String, item: String, turn: String) -> PWAgentEvent {
    var body = PWApprovalRequested()
    body.requestID = request
    body.toolName = "Bash"
    body.title = "npm test"
    body.inputJson = #"{"command":"npm test"}"#
    return event(seq, turn: turn, item: item, .approvalRequested(body))
}

private func apply(_ events: [PWAgentEvent]) -> ChatState {
    var state = ChatState()
    for event in events { ChatStore.apply(&state, event) }
    return state
}

private func items(_ state: ChatState) -> [(id: String, turn: String, text: String)] {
    state.entries.compactMap { entry in
        guard case .item(let item) = entry.body else { return nil }
        return (entry.id, entry.turnID, item.kind == .toolCall ? item.output : item.text)
    }
}

private let utc = TimeZone(identifier: "UTC") ?? .gmt
private let posix = Locale(identifier: "en_US_POSIX")

/// Claude in turn t1, then Codex in turn t2 with the same item IDs: the
/// text `msg-0` and the call `call-1`.
private let twoAgents: [PWAgentEvent] = [
    completed(1, text("msg-0", "Claude says hi."), turn: "t1"),
    completed(2, tool("call-1", .completed, output: "ok"), turn: "t1"),
    turnEnd(3, turn: "t1"),
    notice(4, "Codex · gpt-5.5 from here. It has this chat as text (1 turn).", subject: ".context/handoff/c1-1.md"),
    completed(5, text("msg-0", "Codex says hi."), turn: "t2"),
    completed(6, tool("call-1", .completed, output: "fine"), turn: "t2"),
    turnEnd(7, turn: "t2"),
]

// MARK: - 8.1 point 3: the button of the line

@Test func a1401_agentChangedWithASubjectHasOneButtonThatOpensTheFile() {
    let context = NoticeContext(agentID: "codex", agentName: "Codex", hostName: "Home Mac", processLives: false)
    let buttons = NoticeActions.buttons(
        action: "agent_changed", subject: ".context/handoff/c1-1.md", text: "Codex from here. It has this chat as text (3 turns).", context: context)
    #expect(buttons == [NoticeButton(title: "Show what it got", action: .openFile(".context/handoff/c1-1.md"))])
}

@Test func a1401_agentChangedWithNoSubjectHasNoButton() {
    // No handoff (0 turns), or a file that could not be written: nothing to show,
    // and the line is no dead end: the change is done.
    let buttons = NoticeActions.buttons(action: "agent_changed", subject: "", text: "Codex from here.", context: NoticeContext())
    #expect(buttons.isEmpty)
}

// MARK: - 8.1 point 2: the agents of the limit card

@Test func a1401_limitAgentsAreTheOthersThatCanRun() {
    let agents = AgentSamples.agents
    // The sample statuses: Codex is logged out, Gemini is not found.
    let offered = AgentChoices.limitAgents(agents: agents, statuses: AgentSamples.statuses, current: "claude").map(\.agentID)
    #expect(!offered.contains("claude"), "never the agent of the chat")
    #expect(!offered.contains("codex"), "a logged out agent cannot go on")
    #expect(!offered.contains("gemini"), "an agent that is not found cannot go on")
    #expect(offered.contains("opencode") && offered.contains("codex-local"))
    // In the order of the menus.
    let order = AgentChoices.ordered(agents).map(\.agentID)
    #expect(offered == order.filter { offered.contains($0) })
    // Not asked yet: offered, the click finds out.
    #expect(AgentChoices.limitAgents(agents: agents, statuses: [:], current: "claude").map(\.agentID) == order.filter { $0 != "claude" })
}

// MARK: - 8.1 point 4: item IDs that repeat

@Test func a1401_anItemOfAnotherTurnWithTheSameIDIsARowOfItsOwn() {
    let state = apply(twoAgents)
    let rows = items(state)
    #expect(rows.map(\.id) == ["msg-0", "call-1", "t2/msg-0", "t2/call-1"])
    #expect(rows.map(\.text) == ["Claude says hi.", "ok", "Codex says hi.", "fine"], "the first turn keeps its own text")
    #expect(Set(state.entries.map(\.id)).count == state.entries.count, "no two entries with one ID")
}

@Test func a1401_anItemEventMatchesOnlyAnEntryOfItsOwnTurn() {
    var state = apply(Array(twoAgents.prefix(4)))
    // Codex streams `msg-0` in t2: it is a new row; the text of t1 stays.
    ChatStore.apply(&state, started(text("msg-0", ""), turn: "t2"))
    ChatStore.apply(&state, delta("msg-0", turn: "t2", "Codex", offset: 0))
    ChatStore.apply(&state, delta("msg-0", turn: "t2", " says", offset: 5))
    #expect(items(state).map(\.text) == ["Claude says hi.", "ok", "Codex says"])
    #expect(state.entries.last?.id == "t2/msg-0" && state.entries.last?.isStreaming == true)
    // Its stored end replaces the streaming row, not the row of t1.
    ChatStore.apply(&state, completed(5, text("msg-0", "Codex says hi."), turn: "t2"))
    #expect(items(state).map(\.text) == ["Claude says hi.", "ok", "Codex says hi."])
    #expect(items(state).map(\.id) == ["msg-0", "call-1", "t2/msg-0"])
}

@Test func a1401_theOutputOfARepeatedCallGoesToItsOwnTurn() {
    var state = apply(Array(twoAgents.prefix(4)))
    ChatStore.apply(&state, storedStart(5, tool("call-1", .running), turn: "t2"))
    ChatStore.apply(&state, delta("call-1", turn: "t2", "PASS", offset: 0, channel: .output))
    #expect(items(state).map(\.text) == ["Claude says hi.", "ok", "PASS"], "the finished call of t1 keeps its output")
    // A delta of t1 (none should come; it changes nothing) is not taken by t2.
    ChatStore.apply(&state, delta("call-1", turn: "t1", "late", offset: 2, channel: .output))
    #expect(items(state).map(\.text) == ["Claude says hi.", "ok", "PASS"])
}

@Test func a1401_everyOtherEntryKeepsItsID() {
    // One agent, no repeat: the IDs of before part 14.
    let state = apply([
        completed(1, text("msg-a", "One."), turn: "t1"),
        turnEnd(2, turn: "t1"),
        completed(3, text("msg-b", "Two."), turn: "t2"),
        turnEnd(4, turn: "t2"),
    ])
    #expect(state.entries.map(\.id) == ["msg-a", "turn-t1", "msg-b", "turn-t2"])
}

@Test func a1401_olderEventsReadLaterGiveTheSameEntries() {
    let whole = apply(twoAgents)
    // The newest part first, then the older part before it.
    var state = ChatState()
    var reset = PWSessionReset()
    reset.seq = 4
    ChatStore.reset(&state, reset)
    for event in twoAgents.dropFirst(4) { ChatStore.apply(&state, event) }
    #expect(items(state).map(\.id) == ["msg-0", "call-1"], "alone, t2 has no repeat yet")
    #expect(ChatStore.prepend(&state, Array(twoAgents.prefix(4))))
    #expect(state.entries.map(\.id) == whole.entries.map(\.id))
    #expect(items(state).map(\.text) == items(whole).map(\.text))
}

@Test func a1401_rowsOfRepeatedIDsAreDistinct() {
    let rows = ChatRows.make(apply(twoAgents), timeZone: utc, locale: posix)
    let ids = rows.map(\.id)
    #expect(Set(ids).count == ids.count, "no two rows with one ID: \(ids)")
    let texts = rows.compactMap { row -> String? in
        if case .text(let text) = row { return text.id }
        return nil
    }
    #expect(texts == ["msg-0#0", "t2/msg-0#0"])
    let tools = rows.compactMap { row -> [String]? in
        if case .tools(let tools) = row { return [tools.id] + tools.lines.map(\.id) }
        return nil
    }
    #expect(tools == [["call-1", "call-1"], ["t2/call-1", "t2/call-1"]])
    // The line of the change is a notice with its action and subject.
    let line = rows.compactMap { row -> NoticeRow? in
        if case .notice(let notice) = row { return notice }
        return nil
    }.first
    #expect(line?.action == "agent_changed" && line?.subject == ".context/handoff/c1-1.md")
}

@Test func a1401_aWaitingApprovalGoesToTheNewestCallOfItsID() {
    var events = Array(twoAgents.prefix(4))
    events.append(storedStart(5, tool("call-1", .awaitingApproval), turn: "t2"))
    events.append(approval(6, request: "1:call-1", item: "call-1", turn: "t2"))
    let rows = ChatRows.make(apply(events), timeZone: utc, locale: posix)
    let approvals = rows.filter { if case .approval = $0 { true } else { false } }
    #expect(approvals.count == 1)
    // The call of t1 stays a line of its group, above the change.
    let tools = rows.compactMap { row -> String? in
        if case .tools(let tools) = row { return tools.id }
        return nil
    }
    #expect(tools == ["call-1"])
    #expect(rows.last?.id == approvals.first?.id)
}

// MARK: - "Starting <agent>"

@Test func a1401_theWorkingRowNamesTheAgentOfTheChat() {
    var state = ChatState()
    state.chat.state = .starting
    #expect(ChatRows.make(state, nestedRuns: [], timeZone: utc, locale: posix, agentName: "Codex").last
        == .working(WorkingRow(id: "working", gapAbove: .none, text: "Starting Codex")))
    #expect(ChatRows.make(state, timeZone: utc, locale: posix).last == .working(WorkingRow(id: "working", gapAbove: .none, text: "Starting Claude")))
}

// MARK: - The review: an approval keeps its turn

@Test func a1401_anApprovalKeepsItsTurnAndFindsTheCallOfThatTurn() {
    var events = Array(twoAgents.prefix(4))
    events.append(storedStart(5, tool("call-1", .awaitingApproval), turn: "t2"))
    events.append(approval(6, request: "1:call-1", item: "call-1", turn: "t2"))
    let state = apply(events)
    let waiting = try? #require(state.approvals.first)
    #expect(waiting?.turnID == "t2" && waiting?.itemID == "call-1")
    #expect(waiting.flatMap { state.entry(of: $0) }?.id == "t2/call-1", "the call of its own turn, not the one of t1")
    // An approval with no turn (an older host) takes the newest call of its item ID.
    let noTurn = ChatApproval(itemID: "call-1", request: PWApprovalRequested())
    #expect(state.entry(of: noTurn)?.id == "t2/call-1")
}

@Test func a1401_anApprovalWhoseCallIsNotHeldNeverLandsOnAnOlderTurn() {
    // The newest page holds the approval of t2, and its call is not read yet;
    // t1 has a call with the same item ID.
    var events = Array(twoAgents.prefix(4))
    events.append(approval(5, request: "1:call-1", item: "call-1", turn: "t2"))
    let state = apply(events)
    #expect(state.approvals.first.flatMap { state.entry(of: $0) } == nil)
    let rows = ChatRows.make(state, timeZone: utc, locale: posix)
    // The call of t1 stays a line; the approval is its own row, after the entries.
    #expect(rows.compactMap { row -> String? in if case .tools(let tools) = row { tools.id } else { nil } } == ["call-1"])
    #expect(rows.last?.id == "approval-1:call-1")
    #expect(rows.filter { if case .approval = $0 { true } else { false } }.count == 1)
}

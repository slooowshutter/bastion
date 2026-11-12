import Foundation
import Testing

@testable import PitwallKit

// Tests of card A17: the reducer of one chat, on event lists made by hand.
// CONTRACTS-3.md sections 5.5, 5.10 rule 1, 7.1, 8 and 11.2.

// MARK: - Events by hand

private func event(_ seq: UInt64, turn: String = "t1", item: String = "", _ body: PWAgentEvent.OneOf_Body) -> PWAgentEvent {
    var event = PWAgentEvent()
    event.seq = seq
    event.tsMs = 1_000 + seq
    event.turnID = turn
    event.itemID = item
    event.body = body
    if seq > 0 { event.rawRef.segment = 1 }
    return event
}

private func textItem(_ id: String, _ text: String, kind: PWItemKind = .assistantText) -> PWItem {
    var item = PWItem()
    item.itemID = id
    item.kind = kind
    item.text = text
    return item
}

private func toolItem(_ id: String, _ status: PWToolStatus, input: String = "", output: String = "") -> PWItem {
    var item = PWItem()
    item.itemID = id
    item.kind = .toolCall
    item.name = "Write"
    item.toolKind = .edit
    item.title = "notes.txt"
    item.status = status
    item.inputJson = input
    item.output = output
    return item
}

private func block(_ text: String) -> PWPromptBlock {
    var block = PWPromptBlock()
    block.text = text
    return block
}

private func userItem(_ promptID: String, _ text: String) -> PWItem {
    var item = PWItem()
    item.itemID = "prompt-\(promptID)"
    item.kind = .userMessage
    item.blocks = [block(text)]
    return item
}

private func started(_ item: PWItem, turn: String = "t1") -> PWAgentEvent {
    var body = PWItemStarted()
    body.item = item
    return event(0, turn: turn, item: item.itemID, .itemStarted(body))
}

private func delta(_ item: String, _ text: String, offset: UInt64, channel: PWDeltaChannel = .text, cut: Bool = false) -> PWAgentEvent {
    var body = PWItemDelta()
    body.channel = channel
    body.text = text
    body.offset = offset
    body.cut = cut
    return event(0, item: item, .itemDelta(body))
}

private func completed(_ seq: UInt64, _ item: PWItem, turn: String = "t1") -> PWAgentEvent {
    var body = PWItemCompleted()
    body.item = item
    return event(seq, turn: turn, item: item.itemID, .itemCompleted(body))
}

private func updated(_ seq: UInt64, _ item: PWItem, turn: String = "t1") -> PWAgentEvent {
    var body = PWItemUpdated()
    body.item = item
    return event(seq, turn: turn, item: item.itemID, .itemUpdated(body))
}

private func prompt(_ seq: UInt64, _ id: String, _ state: PWPromptState, _ text: String = "", turn: String = "t1") -> PWAgentEvent {
    var body = PWPromptEvent()
    body.promptID = id
    body.state = state
    if !text.isEmpty { body.blocks = [block(text)] }
    return event(seq, turn: turn, .prompt(body))
}

private func sessionState(_ seq: UInt64, _ state: PWSessionState, turn: String = "t1") -> PWAgentEvent {
    var body = PWSessionStateChanged()
    body.state = state
    return event(seq, turn: turn, .sessionState(body))
}

private func turnStarted(_ seq: UInt64, _ promptID: String, turn: String = "t1") -> PWAgentEvent {
    var body = PWTurnStarted()
    body.promptID = promptID
    return event(seq, turn: turn, .turnStarted(body))
}

private func turnCompleted(_ seq: UInt64, _ status: PWTurnStatus = .completed, turn: String = "t1") -> PWAgentEvent {
    var body = PWTurnCompleted()
    body.status = status
    body.durationMs = 1_200
    return event(seq, turn: turn, .turnCompleted(body))
}

private func approvalRequested(_ seq: UInt64, _ requestID: String, item: String, turn: String = "t1") -> PWAgentEvent {
    var body = PWApprovalRequested()
    body.requestID = requestID
    body.toolName = "Write"
    body.title = "Write"
    body.description_p = "Write to notes.txt"
    body.inputJson = #"{"file_path":"notes.txt"}"#
    body.options = [.allowOnce, .deny]
    return event(seq, turn: turn, item: item, .approvalRequested(body))
}

private func approvalResolved(_ seq: UInt64, _ requestID: String, _ outcome: PWApprovalOutcome, by: PWApprovalBy = .user, turn: String = "t1") -> PWAgentEvent {
    var body = PWApprovalResolved()
    body.requestID = requestID
    body.outcome = outcome
    body.by = by
    return event(seq, turn: turn, .approvalResolved(body))
}

private func contextUsage(_ seq: UInt64, _ used: UInt64, turn: String = "t1") -> PWAgentEvent {
    var body = PWUsageUpdated()
    body.contextUsed = used
    body.model = "model-a"
    return event(seq, turn: turn, .usageUpdated(body))
}

private func turnUsage(_ seq: UInt64, output: UInt64, turn: String = "t1") -> PWAgentEvent {
    var model = PWModelUsage()
    model.model = "model-a"
    model.output = output
    model.contextWindow = 200_000
    var body = PWUsageUpdated()
    body.turn = [model]
    return event(seq, turn: turn, .usageUpdated(body))
}

private func limits(_ seq: UInt64, _ id: String, _ percent: Double) -> PWAgentEvent {
    var window = PWLimitWindow()
    window.id = id
    window.usedPercent = percent
    var body = PWRateLimitUpdated()
    body.windows = [window]
    body.source = "event"
    return event(seq, turn: "", .ratelimitUpdated(body))
}

private func notice(_ seq: UInt64, _ text: String, turn: String = "t1") -> PWAgentEvent {
    var body = PWNotice()
    body.level = .warning
    body.text = text
    return event(seq, turn: turn, .notice(body))
}

private func checkpoint(_ seq: UInt64, _ n: UInt32, _ kind: PWCheckpointKind, turn: String = "t1") -> PWAgentEvent {
    var body = PWCheckpointEvent()
    body.n = n
    body.kind = kind
    return event(seq, turn: turn, .checkpoint(body))
}

private func raw(_ seq: UInt64) -> PWAgentEvent {
    var body = PWRawEvent()
    body.nativeType = "system/hook_started"
    return event(seq, .raw(body))
}

private func chat(_ id: String = "c1", state: PWSessionState = .exited) -> PWChat {
    var chat = PWChat()
    chat.chatID = id
    chat.workspaceID = "w1"
    chat.agent = "claude"
    chat.state = state
    return chat
}

private func reset(seq: UInt64 = 0, chat: PWChat = chat()) -> PWSessionReset {
    var reset = PWSessionReset()
    reset.seq = seq
    reset.chat = chat
    return reset
}

/// A state after a first reset and these events.
private func reduced(_ events: [PWAgentEvent], from reset: PWSessionReset = reset()) -> ChatState {
    var state = ChatState()
    ChatStore.reset(&state, reset)
    for event in events { ChatStore.apply(&state, event) }
    return state
}

private func item(_ state: ChatState, _ id: String) -> PWItem? {
    guard case .item(let item)? = state.entries.first(where: { $0.id == id })?.body else { return nil }
    return item
}

private func turn(_ state: ChatState, _ id: String) -> ChatTurn? {
    guard case .turn(let turn)? = state.entries.first(where: { $0.id == "turn-\(id)" })?.body else { return nil }
    return turn
}

/// The stored events of `turns` turns as the engine makes them: a prompt, a
/// tool call with an approval, a text, the usage and the end. Numbered from 1.
private func turns(_ count: Int) -> [PWAgentEvent] {
    var events: [PWAgentEvent] = [limits(0, "five_hour", 12)]
    for n in 1...count {
        let (turnID, promptID, tool, message) = ("t\(n)", "p\(n)", "toolu_\(n)", "msg_\(n)")
        events += [
            prompt(0, promptID, .accepted, "prompt \(n)", turn: n == 1 ? "" : "t\(n - 1)"),
            checkpoint(0, UInt32(2 * n - 1), .beforePrompt, turn: turnID),
            turnStarted(0, promptID, turn: turnID),
            prompt(0, promptID, .delivered, turn: turnID),
            completed(0, userItem(promptID, "prompt \(n)"), turn: turnID),
            sessionState(0, .running, turn: turnID),
            completed(0, textItem("\(message)/0", "thinking \(n)", kind: .reasoning), turn: turnID),
            completed(0, toolItem(tool, .running, input: #"{"file_path":"notes.txt","n":\#(n)}"#), turn: turnID),
            contextUsage(0, UInt64(1_000 * n), turn: turnID),
            approvalRequested(0, "r\(n)", item: tool, turn: turnID),
            updated(0, toolItem(tool, .awaitingApproval), turn: turnID),
            sessionState(0, .requiresAction, turn: turnID),
            approvalResolved(0, "r\(n)", .allowOnce, turn: turnID),
            updated(0, toolItem(tool, .running), turn: turnID),
            sessionState(0, .running, turn: turnID),
            completed(0, toolItem(tool, .completed, output: "wrote \(n)"), turn: turnID),
            raw(0),
            completed(0, textItem("\(message)/1", "answer \(n)"), turn: turnID),
            notice(0, "a notice of turn \(n)", turn: turnID),
            turnUsage(0, output: UInt64(10 * n), turn: turnID),
            turnCompleted(0, n % 3 == 0 ? .interrupted : .completed, turn: turnID),
            sessionState(0, .idle, turn: turnID),
            checkpoint(0, UInt32(2 * n), .turnEnd, turn: turnID),
        ]
    }
    events.append(limits(0, "seven_day", 40))
    return events.enumerated().map { index, event in
        var numbered = event
        numbered.seq = UInt64(index + 1)
        numbered.tsMs = 1_000 + numbered.seq
        numbered.rawRef.segment = 1
        return numbered
    }
}

/// The reset that the engine sends to a client that holds nothing after
/// these events: the record, the queue and the approvals that wait then.
private func reset(after events: [PWAgentEvent]) -> PWSessionReset {
    let before = reduced(events)
    var reset = PWSessionReset()
    reset.seq = UInt64(events.count)
    reset.chat = before.chat
    reset.queue = before.queue.map { queued in
        var prompt = PWQueuedPrompt()
        prompt.promptID = queued.id
        prompt.blocks = queued.blocks
        prompt.cut = queued.cut
        return prompt
    }
    reset.pendingApprovals = events.filter { event in
        guard case .approvalRequested(let request)? = event.body else { return false }
        return before.approvals.contains { $0.id == request.requestID }
    }
    return reset
}

// MARK: - Items (5.5)

@Test func a17_anItemStreamsAndItsCompletedItemReplacesIt() {
    var state = reduced([
        started(textItem("msg_1/0", "")),
        delta("msg_1/0", "Hel", offset: 0),
        delta("msg_1/0", "lo", offset: 3),
    ])
    #expect(item(state, "msg_1/0")?.text == "Hello")
    #expect(state.entries.map(\.isStreaming) == [true])
    #expect(state.lastSeq == 0, "a transient event has no number")

    ChatStore.apply(&state, completed(1, textItem("msg_1/0", "Hello, world.")))
    #expect(item(state, "msg_1/0")?.text == "Hello, world.")
    #expect(state.entries.map(\.isStreaming) == [false])
    #expect(state.entries.map(\.id) == ["msg_1/0"], "one row for the item, with the same ID")
    #expect(state.lastSeq == 1)
    // A client with the stored event only holds the same.
    #expect(state == reduced([completed(1, textItem("msg_1/0", "Hello, world."))]))
}

@Test func a17_aDeltaWithAnotherOffsetIsDroppedAndTheItemWaits() {
    var state = reduced([
        started(textItem("msg_1/0", "")),
        delta("msg_1/0", "one ", offset: 0),
        // Four bytes are held. This one starts at 9: a piece is missing.
        delta("msg_1/0", "three ", offset: 9),
        // And this one would follow the missing piece: the item still waits.
        delta("msg_1/0", "four", offset: 15),
        // A piece that came before is not added a second time.
        delta("msg_1/0", "one ", offset: 0),
    ])
    #expect(item(state, "msg_1/0")?.text == "one ")
    // The offset counts bytes, not characters.
    ChatStore.apply(&state, started(textItem("msg_1/1", "")))
    ChatStore.apply(&state, delta("msg_1/1", "né", offset: 0))
    ChatStore.apply(&state, delta("msg_1/1", "e", offset: 3))
    #expect(item(state, "msg_1/1")?.text == "née")
    ChatStore.apply(&state, completed(1, textItem("msg_1/0", "one two three four")))
    #expect(item(state, "msg_1/0")?.text == "one two three four")
    // A delta for an item that nobody started, and one after the stored item.
    ChatStore.apply(&state, delta("msg_9/0", "lost", offset: 0))
    ChatStore.apply(&state, delta("msg_1/0", " more", offset: 18))
    #expect(item(state, "msg_9/0") == nil)
    #expect(item(state, "msg_1/0")?.text == "one two three four")
}

@Test func a17_eachChannelOfAnItemHasItsOwnLength() {
    var reasoning = PWItemDelta()
    reasoning.channel = .reasoning
    reasoning.estimatedTokens = 42
    reasoning.offset = 5
    let state = reduced([
        started(textItem("msg_1/0", "", kind: .reasoning)),
        delta("msg_1/0", "think", offset: 0, channel: .reasoning),
        // `thinking_tokens`: no text, only the count.
        event(0, item: "msg_1/0", .itemDelta(reasoning)),
        delta("msg_1/0", "ing", offset: 5, channel: .reasoning),
        started(toolItem("toolu_1", .pending)),
        delta("toolu_1", #"{"file_"#, offset: 0, channel: .args),
        delta("toolu_1", #"path":"a"}"#, offset: 7, channel: .args),
    ])
    #expect(item(state, "msg_1/0")?.text == "thinking")
    #expect(item(state, "msg_1/0")?.estimatedTokens == 42)
    #expect(item(state, "toolu_1")?.inputJson == #"{"file_path":"a"}"#)
    #expect(item(state, "toolu_1")?.status == .pending)
}

@Test func a17_aLateSubscriberGetsTheTextSoFarInOneDelta() {
    // This client held a part, lost its connection, and gets the item again
    // (11.2 rule 5): the start, then all the text with the offset 0.
    var state = reduced([
        started(textItem("msg_1/0", "")),
        delta("msg_1/0", "1\n2\n", offset: 0),
        started(textItem("msg_1/0", "")),
        delta("msg_1/0", "1\n2\n3\n4\n", offset: 0),
        delta("msg_1/0", "5\n", offset: 8),
    ])
    #expect(item(state, "msg_1/0")?.text == "1\n2\n3\n4\n5\n")
    #expect(state.entries.count == 1)
    // A text that the host cut: the delta holds its end, and `offset` the
    // bytes that were left out. The next delta follows it.
    ChatStore.apply(&state, started(textItem("msg_1/1", "")))
    ChatStore.apply(&state, delta("msg_1/1", "the end", offset: 1_000, cut: true))
    ChatStore.apply(&state, delta("msg_1/1", ", and more", offset: 1_007))
    #expect(item(state, "msg_1/1")?.text == "the end, and more")
    // A start of an item that is stored already changes nothing.
    ChatStore.apply(&state, completed(1, textItem("msg_1/0", "1\n2\n3\n4\n5\n6\n")))
    ChatStore.apply(&state, started(textItem("msg_1/0", "")))
    #expect(item(state, "msg_1/0")?.text == "1\n2\n3\n4\n5\n6\n")
}

@Test func a17_anItemThatTheAgentLeftIsDroppedAtTheEndOfTheTurn() {
    let stored = [
        turnStarted(1, "p1"),
        completed(2, userItem("p1", "Count to 400")),
        completed(3, textItem("msg_1/0", "1\n2\n3\n")),
        turnUsage(4, output: 19),
        turnCompleted(5, .interrupted),
        sessionState(6, .idle),
    ]
    var live = Array(stored.prefix(2))
    live += [
        started(textItem("msg_1/0", "")),
        delta("msg_1/0", "1\n2\n", offset: 0),
        stored[2],
        // The agent started a second block and never finished it.
        started(textItem("msg_1/1", "")),
        delta("msg_1/1", "4\n5", offset: 0),
        // A tool call that only streamed is left too.
        started(toolItem("toolu_1", .pending)),
    ]
    var state = reduced(live)
    #expect(state.entries.map(\.id) == ["prompt-p1", "msg_1/0", "msg_1/1", "toolu_1"])
    #expect(state.entries.map(\.isStreaming) == [false, false, true, true])
    for event in stored.suffix(3) { ChatStore.apply(&state, event) }
    #expect(state.entries.map(\.id) == ["prompt-p1", "msg_1/0", "turn-t1"])
    #expect(turn(state, "t1")?.status == .interrupted)
    #expect(turn(state, "t1")?.usage.first?.output == 19)
    // The same chat as for a client that saw no transient event.
    #expect(state == reduced(stored))
}

@Test func a17_aStreamingItemTakesThePlaceOfItsFirstStoredEvent() {
    // A notice comes between the start of an item and its stored form. A
    // client with the stored events only has the notice first.
    let stored = [notice(1, "the checkpoint failed"), completed(2, textItem("msg_1/0", "done"))]
    let state = reduced([started(textItem("msg_1/0", "")), stored[0], delta("msg_1/0", "do", offset: 0), stored[1]])
    #expect(state.entries.map(\.id) == ["notice-1", "msg_1/0"])
    #expect(state == reduced(stored))
}

// MARK: - The input of a tool call (5.10 rule 1)

@Test func a17_theInputOfAToolCallStaysWhenTheNewItemHasNone() {
    let input = #"{"file_path":"notes.txt","content":"hello"}"#
    var cut = toolItem("toolu_2", .running, input: #"{"cut":true}"#)
    cut.inputCut = true
    var state = reduced([
        started(toolItem("toolu_1", .pending)),
        delta("toolu_1", #"{"file_pa"#, offset: 0, channel: .args),
        completed(1, toolItem("toolu_1", .running, input: input)),
        updated(2, toolItem("toolu_1", .awaitingApproval)),
    ])
    #expect(item(state, "toolu_1")?.status == .awaitingApproval)
    #expect(item(state, "toolu_1")?.inputJson == input)
    ChatStore.apply(&state, updated(3, toolItem("toolu_1", .running)))
    ChatStore.apply(&state, completed(4, toolItem("toolu_1", .completed, output: "File created")))
    #expect(item(state, "toolu_1")?.status == .completed)
    #expect(item(state, "toolu_1")?.output == "File created")
    #expect(item(state, "toolu_1")?.inputJson == input)
    #expect(item(state, "toolu_1")?.title == "notes.txt")
    // The mark of a cut input stays with it.
    ChatStore.apply(&state, completed(5, cut))
    ChatStore.apply(&state, completed(6, toolItem("toolu_2", .failed, output: "no")))
    #expect(item(state, "toolu_2")?.inputCut == true)
    #expect(item(state, "toolu_2")?.inputJson == #"{"cut":true}"#)
    // A new input replaces the held one.
    ChatStore.apply(&state, updated(7, toolItem("toolu_1", .completed, input: "{}")))
    #expect(item(state, "toolu_1")?.inputJson == "{}")
    // A part of an input that only streamed is not kept under a stored item.
    ChatStore.apply(&state, started(toolItem("toolu_3", .pending)))
    ChatStore.apply(&state, delta("toolu_3", #"{"half"#, offset: 0, channel: .args))
    ChatStore.apply(&state, completed(8, toolItem("toolu_3", .cancelled)))
    #expect(item(state, "toolu_3")?.inputJson == "")
}

// MARK: - The queue (7.1)

@Test func a17_aPromptIsSendingThenAcceptedThenInTheChat() {
    var state = reduced([])
    ChatStore.sending(&state, promptID: "p1", blocks: [block("Say ready")])
    #expect(state.queue == [ChatQueuedPrompt(id: "p1", blocks: [block("Say ready")], cut: false, state: .sending)])
    #expect(state.entries.isEmpty, "a prompt that waits is not in the chat")

    ChatStore.apply(&state, prompt(1, "p1", .accepted, "Say ready", turn: ""))
    #expect(state.queue.map(\.state) == [.accepted])
    // The answer of the command comes after the event: nothing changes.
    var status = PWPromptStatus()
    status.promptID = "p1"
    status.state = .accepted
    ChatStore.sent(&state, status)
    #expect(state.queue.map(\.id) == ["p1"])

    ChatStore.apply(&state, turnStarted(2, "p1"))
    ChatStore.apply(&state, prompt(3, "p1", .delivered))
    #expect(state.queue.isEmpty, "a delivered prompt left the queue")
    ChatStore.apply(&state, completed(4, userItem("p1", "Say ready")))
    #expect(item(state, "prompt-p1")?.blocks == [block("Say ready")])
    #expect(item(state, "prompt-p1")?.kind == .userMessage)
    // The answer of a repeated send says `DELIVERED`: still nothing to change.
    status.state = .delivered
    ChatStore.sent(&state, status)
    #expect(state.queue.isEmpty)
}

@Test func a17_theQueueKeepsItsOrderAndACancelRemoves() {
    var state = reduced([prompt(1, "p1", .accepted, "one", turn: "")])
    ChatStore.sending(&state, promptID: "p2", blocks: [block("two")])
    ChatStore.sending(&state, promptID: "p3", blocks: [block("three")])
    // A prompt of another device.
    ChatStore.apply(&state, prompt(2, "p9", .accepted, "from the phone", turn: ""))
    #expect(state.queue.map(\.id) == ["p1", "p2", "p3", "p9"])
    #expect(state.queue.map(\.state) == [.accepted, .sending, .sending, .accepted])

    // The answer of the command comes before the event of the stream.
    var status = PWPromptStatus()
    status.promptID = "p2"
    status.state = .accepted
    ChatStore.sent(&state, status)
    #expect(state.queue.map(\.state) == [.accepted, .accepted, .sending, .accepted])
    // The event then gives the preview of the host, at the same place.
    var preview = PWPromptEvent()
    preview.promptID = "p2"
    preview.state = .accepted
    preview.blocks = [block("tw")]
    preview.cut = true
    ChatStore.apply(&state, event(3, turn: "", .prompt(preview)))
    #expect(state.queue[1] == ChatQueuedPrompt(id: "p2", blocks: [block("tw")], cut: true, state: .accepted))

    // The host refused the third one.
    ChatStore.sendFailed(&state, promptID: "p3")
    // A failure never removes a prompt that the host has.
    ChatStore.sendFailed(&state, promptID: "p1")
    #expect(state.queue.map(\.id) == ["p1", "p2", "p9"])

    ChatStore.apply(&state, prompt(4, "p2", .cancelled, turn: ""))
    #expect(state.queue.map(\.id) == ["p1", "p9"])
    // A cancel of a prompt that is not in the queue is no error.
    ChatStore.apply(&state, prompt(5, "p2", .cancelled, turn: ""))
    #expect(state.queue.map(\.id) == ["p1", "p9"])
    #expect(state.entries.isEmpty)
    // The same ID sent two times is one row.
    ChatStore.sending(&state, promptID: "p1", blocks: [block("one")])
    #expect(state.queue.count == 2)
}

// MARK: - Approvals (section 8)

@Test func a17_twoApprovalsAndOneIsAnsweredOnAnotherDevice() {
    var state = reduced([
        completed(1, toolItem("toolu_1", .running, input: "{}")),
        approvalRequested(2, "r1", item: "toolu_1"),
        updated(3, toolItem("toolu_1", .awaitingApproval)),
        sessionState(4, .requiresAction),
        completed(5, toolItem("toolu_2", .running, input: "{}")),
        approvalRequested(6, "r2", item: "toolu_2"),
        updated(7, toolItem("toolu_2", .awaitingApproval)),
        sessionState(8, .requiresAction),
    ])
    #expect(state.approvals.map(\.id) == ["r1", "r2"])
    #expect(state.approvals.map(\.itemID) == ["toolu_1", "toolu_2"])
    let first = state.approvals[0].request
    #expect(first.toolName == "Write")
    #expect(first.title == "Write")
    #expect(first.description_p == "Write to notes.txt")
    #expect(first.inputJson == #"{"file_path":"notes.txt"}"#)
    #expect(first.options == [.allowOnce, .deny])
    #expect(state.sessionState == .requiresAction)

    // The phone denied the second one: only an event says so here.
    ChatStore.apply(&state, approvalResolved(9, "r2", .deny))
    #expect(state.approvals.map(\.id) == ["r1"])
    #expect(state.sessionState == .requiresAction, "one approval still waits")
    // An answer for a request that does not wait changes nothing.
    ChatStore.apply(&state, approvalResolved(10, "r2", .deny))
    #expect(state.approvals.map(\.id) == ["r1"])
    ChatStore.apply(&state, approvalResolved(11, "r1", .allowOnce))
    ChatStore.apply(&state, sessionState(12, .running))
    #expect(state.approvals.isEmpty)
    #expect(state.sessionState == .running)
}

@Test(arguments: [PWApprovalOutcome.allowOnce, .allowSession, .deny, .expired, .cancelled, .unspecified])
func a17_everyOutcomeRemovesTheCard(outcome: PWApprovalOutcome) {
    let state = reduced([approvalRequested(1, "r1", item: "toolu_1"), approvalResolved(2, "r1", outcome, by: .agent)])
    #expect(state.approvals.isEmpty)
}

@Test func a17_theEndOfTheProcessClearsTheApprovals() {
    var exited = PWSessionExited()
    exited.reason = "crashed"
    let state = reduced([
        approvalRequested(1, "r1", item: "toolu_1"),
        approvalRequested(2, "r2", item: "toolu_2"),
        event(3, .sessionExited(exited)),
        sessionState(4, .exited),
    ])
    #expect(state.approvals.isEmpty)
    #expect(state.sessionState == .exited)
}

// MARK: - A reset (11.2 rule 2)

@Test func a17_aResetInTheMiddleReplacesEverythingByWhatFollowsIt() {
    var state = reduced(turns(2))
    ChatStore.apply(&state, started(textItem("msg_9/0", "half")))
    ChatStore.apply(&state, approvalRequested(state.lastSeq + 1, "r9", item: "toolu_9", turn: "t3"))
    ChatStore.sending(&state, promptID: "mine", blocks: [block("still on its way")])
    ChatStore.sending(&state, promptID: "p7", blocks: [block("waits")])
    #expect(!state.entries.isEmpty && !state.limitWindows.isEmpty && state.usage.contextUsed != nil)

    var queued = PWQueuedPrompt()
    queued.promptID = "p7"
    queued.blocks = [block("wai")]
    queued.cut = true
    var again = reset(seq: 40, chat: chat(state: .requiresAction))
    again.chat.title = "The title"
    again.queue = [queued]
    again.pendingApprovals = [approvalRequested(38, "r5", item: "toolu_5", turn: "t2")]
    ChatStore.reset(&state, again)

    #expect(state.entries.isEmpty)
    #expect(state.usage == ChatUsage())
    #expect(state.limitWindows.isEmpty)
    #expect(state.chat.title == "The title")
    #expect(state.sessionState == .requiresAction)
    #expect(state.approvals.map(\.id) == ["r5"])
    #expect(state.approvals.map(\.itemID) == ["toolu_5"])
    // The queue of the host, then what this client still sends.
    #expect(state.queue.map(\.id) == ["p7", "mine"])
    #expect(state.queue.map(\.state) == [.accepted, .sending])
    #expect(state.queue[0].blocks == [block("wai")] && state.queue[0].cut)
    #expect((state.lastSeq, state.oldestSeq, state.hasOlder) == (40, 41, true))

    // What follows the reset is applied. What it already covers is not.
    ChatStore.apply(&state, completed(40, textItem("old", "covered by the reset")))
    ChatStore.apply(&state, completed(41, textItem("msg_5/0", "after the reset"), turn: "t2"))
    #expect(state.entries.map(\.id) == ["msg_5/0"])
    #expect(state.lastSeq == 41)
}

// MARK: - Duplicates

@Test func a17_anEventAtOrBelowTheLastOneIsIgnored() {
    let events = turns(2)
    var state = reduced(events)
    let once = state
    // The whole list again, and each event again.
    for event in events { ChatStore.apply(&state, event) }
    #expect(state == once)
    // An old number with another content: an accepted prompt, a new item.
    ChatStore.apply(&state, prompt(3, "p-old", .accepted, "old", turn: ""))
    ChatStore.apply(&state, completed(state.lastSeq, textItem("msg_x/0", "twice")))
    #expect(state == once)
}

// MARK: - Pages (11.1 `read_events`)

@Test func a17_threePagesEqualOneRead() {
    let events = turns(6)
    let whole = reduced(events)
    #expect(whole.entries.count == 6 * 8, "eight rows for a turn")
    #expect((whole.oldestSeq, whole.hasOlder) == (1, false))

    // The client came late: the reset covers all, then three pages, newest first.
    var state = ChatState()
    ChatStore.reset(&state, reset(after: events))
    #expect(state.entries.isEmpty && state.hasOlder)
    let cuts = [events.count / 3, 2 * events.count / 3]
    #expect(ChatStore.prepend(&state, Array(events[cuts[1]...])))
    #expect(state.oldestSeq == UInt64(cuts[1] + 1))
    #expect(ChatStore.prepend(&state, Array(events[cuts[0]..<cuts[1]])))
    #expect(state.hasOlder)
    #expect(ChatStore.prepend(&state, Array(events[..<cuts[0]])))
    #expect(!state.hasOlder)
    #expect(state == whole)
    #expect(state.entries.map(\.id) == whole.entries.map(\.id))
}

@Test func a17_anySplitIntoPagesAndLiveEventsGivesTheSameState() {
    let events = turns(4)
    let whole = reduced(events)
    // The reset falls after `held` events. The rest comes live. The older
    // events come in pages of `size` events, between the live events.
    for held in 0...events.count {
        for size in [1, 5, 13, events.count] {
            var state = ChatState()
            ChatStore.reset(&state, reset(after: Array(events[..<held])))
            var live = events[held...]
            var older = events[..<held]
            while !live.isEmpty || !older.isEmpty {
                for event in live.prefix(3) { ChatStore.apply(&state, event) }
                live = live.dropFirst(3)
                if !older.isEmpty {
                    #expect(ChatStore.prepend(&state, Array(older.suffix(size))))
                    older = older.dropLast(size)
                }
            }
            #expect(state == whole, "the reset after \(held) events, pages of \(size)")
        }
    }
}

@Test func a17_aPageBetweenTheUsageAndTheEndOfATurnGivesOneRow() {
    // The two events of one `result`: the page ends between them.
    let events = [turnStarted(1, "p1"), completed(2, toolItem("toolu_1", .running, input: #"{"a":1}"#)), turnUsage(3, output: 7), turnCompleted(4)]
    var state = ChatState()
    ChatStore.reset(&state, reset(seq: 3))
    ChatStore.apply(&state, events[3])
    ChatStore.apply(&state, completed(5, toolItem("toolu_1", .cancelled)))
    #expect(turn(state, "t1")?.usage.isEmpty == true)
    #expect(item(state, "toolu_1")?.inputJson == "")
    #expect(ChatStore.prepend(&state, Array(events.prefix(3))))
    #expect(state.entries.map(\.id) == ["toolu_1", "turn-t1"])
    #expect(turn(state, "t1")?.status == .completed)
    #expect(turn(state, "t1")?.usage.first?.output == 7)
    // The input of the older part, under the status of the newer one.
    #expect(item(state, "toolu_1")?.status == .cancelled)
    #expect(item(state, "toolu_1")?.inputJson == #"{"a":1}"#)
    #expect(state == reduced(events + [completed(5, toolItem("toolu_1", .cancelled))]))
}

@Test func a17_aPageThatDoesNotFitChangesNothing() {
    let events = turns(2)
    var state = ChatState()
    ChatStore.reset(&state, reset(after: Array(events.prefix(30))))
    for event in events.dropFirst(30) { ChatStore.apply(&state, event) }
    let before = state
    #expect(!ChatStore.prepend(&state, []))
    // It ends too early, it ends too late, and it has a hole.
    #expect(!ChatStore.prepend(&state, Array(events[10..<29])))
    #expect(!ChatStore.prepend(&state, Array(events[10..<31])))
    #expect(!ChatStore.prepend(&state, Array(events[10..<20] + events[21..<30])))
    // A transient event is never in a page.
    #expect(!ChatStore.prepend(&state, [started(textItem("msg_1/0", ""))]))
    #expect(state == before)
    // The queue and the approvals of the reset stay as they are.
    ChatStore.sending(&state, promptID: "mine", blocks: [block("next")])
    #expect(ChatStore.prepend(&state, Array(events[..<30])))
    #expect(state.queue.map(\.id) == ["mine"])
    #expect(state.approvals.isEmpty)
    // Nothing is older: every page is refused now.
    #expect(!ChatStore.prepend(&state, Array(events[..<5])))
}

// MARK: - Usage, limits, and what adds nothing

@Test func a17_theLastUsageTheLimitsAndTheRowOfATurn() {
    var failed = PWTurnCompleted()
    failed.status = .failed
    failed.errorCategory = "process_exit"
    var state = reduced([
        limits(1, "seven_day", 40),
        limits(2, "five_hour", 12),
        turnStarted(3, "p1"),
        contextUsage(4, 21_393),
    ])
    #expect(state.usage.contextUsed == 21_393)
    #expect(state.usage.model == "model-a")
    #expect(state.usage.contextWindow == nil, "the size comes with the end of the first turn")
    for event in [contextUsage(5, 22_000), turnUsage(6, output: 18), turnCompleted(7), limits(8, "five_hour", 13)] {
        ChatStore.apply(&state, event)
    }
    #expect(state.usage.contextUsed == 22_000)
    #expect(state.usage.contextWindow == 200_000)
    #expect(state.limitWindows.map(\.id) == ["five_hour", "seven_day"])
    #expect(state.limitWindows.map(\.usedPercent) == [13, 40])
    #expect(turn(state, "t1")?.completed?.durationMs == 1_200)
    #expect(turn(state, "t1")?.usage.map(\.model) == ["model-a"])
    // A turn that ended with its process has no usage.
    ChatStore.apply(&state, event(9, turn: "t2", .turnCompleted(failed)))
    #expect(turn(state, "t2")?.status == .failed)
    #expect(turn(state, "t2")?.completed?.errorCategory == "process_exit")
    #expect(turn(state, "t2")?.usage.isEmpty == true)
    #expect(state.entries.map(\.id) == ["turn-t1", "turn-t2"])
}

@Test func a17_noticesAndCheckpointsAreRowsAndRawEventsAddNothing() {
    var started = PWSessionStarted()
    started.model = "model-a"
    var restored = PWCheckpointEvent()
    restored.n = 1
    restored.restored = true
    restored.savedAs = 3
    let state = reduced([
        raw(1),
        event(2, .sessionStarted(started)),
        checkpoint(3, 1, .beforePrompt),
        turnStarted(4, "p1"),
        notice(5, "the checkpoint failed"),
        raw(6),
        event(7, .checkpoint(restored)),
    ])
    #expect(state.entries.map(\.id) == ["checkpoint-3", "notice-5", "checkpoint-7"])
    #expect(state.entries[0].body == .checkpoint(checkpoint(3, 1, .beforePrompt).checkpoint))
    #expect(state.entries[1].body == .notice(notice(5, "the checkpoint failed").notice))
    #expect(state.entries[2].body == .checkpoint(restored))
    #expect(state.entries.map(\.tsMs) == [1_003, 1_005, 1_007])
    #expect(state.lastSeq == 7, "a raw event still moves the position")
    // A transient event of another kind than an item changes nothing.
    var after = state
    ChatStore.apply(&after, notice(0, "not stored"))
    ChatStore.apply(&after, turnCompleted(0))
    ChatStore.apply(&after, completed(0, textItem("msg_1/0", "not stored")))
    #expect(after == state)
}

@Test func a17_theRecordOfTheChatFollowsTheHostStreamAndKeepsItsState() {
    var state = reduced([sessionState(1, .running)], from: reset(chat: chat(state: .starting)))
    #expect(state.sessionState == .running)
    var newer = chat(state: .idle)
    newer.title = "Say ready"
    newer.model = "model-b"
    ChatStore.upsert(&state, newer)
    #expect(state.chat.title == "Say ready")
    #expect(state.chat.model == "model-b")
    #expect(state.sessionState == .running, "the state is the one of the events of the chat")
    // The record of another chat is not taken.
    ChatStore.upsert(&state, chat("c2"))
    #expect(state.chat.chatID == "c1")
}

// MARK: - The chats of a workspace

@Test func a17_theChatsOfAWorkspaceAreListedNewestFirst() {
    func listed(_ id: String, workspace: String, active: UInt64, title: String = "") -> PWChat {
        var chat = chat(id)
        chat.workspaceID = workspace
        chat.activeMs = active
        chat.title = title
        return chat
    }
    func hostEvent(_ change: (inout PWHostEvent) -> Void) -> PWHostMessage {
        var message = PWHostMessage()
        change(&message.hostEvent)
        return message
    }
    var snapshot = PWHostMessage()
    snapshot.resumeReset.host.snapshot.chats = [
        listed("c1", workspace: "w1", active: 100),
        listed("c2", workspace: "w2", active: 300),
        listed("c3", workspace: "w1", active: 200),
        listed("c0", workspace: "w1", active: 100),
    ]
    var state = WorkState()
    #expect(WorkStore.reduce(&state, snapshot))
    #expect(state.chats.map(\.chatID) == ["c2", "c3", "c0", "c1"])
    #expect(state.chats(ofWorkspace: "w1").map(\.chatID) == ["c3", "c0", "c1"])
    #expect(state.chats(ofWorkspace: "none").isEmpty)

    // A chat that works moves up, with its title and what waits.
    var busy = listed("c1", workspace: "w1", active: 400, title: "Fix the build")
    busy.state = .requiresAction
    busy.queued = 2
    busy.pendingApprovals = 1
    #expect(WorkStore.reduce(&state, hostEvent { $0.chatUpserted = busy }))
    let first = state.chats(ofWorkspace: "w1")[0]
    #expect(first.chatID == "c1")
    #expect((first.title, first.state, first.queued, first.pendingApprovals) == ("Fix the build", .requiresAction, 2, 1))
    #expect(!WorkStore.reduce(&state, hostEvent { $0.chatUpserted = busy }), "the same record changes nothing")
    // A new chat, and one that goes.
    #expect(WorkStore.reduce(&state, hostEvent { $0.chatUpserted = listed("c5", workspace: "w1", active: 50) }))
    #expect(WorkStore.reduce(&state, hostEvent { $0.chatRemoved.id = "c3" }))
    #expect(!WorkStore.reduce(&state, hostEvent { $0.chatRemoved.id = "c3" }))
    #expect(state.chats(ofWorkspace: "w1").map(\.chatID) == ["c1", "c0", "c5"])
    // A new snapshot replaces the list.
    snapshot.resumeReset.host.snapshot.chats = [listed("c9", workspace: "w1", active: 1)]
    #expect(WorkStore.reduce(&state, snapshot))
    #expect(state.chats.map(\.chatID) == ["c9"])
}

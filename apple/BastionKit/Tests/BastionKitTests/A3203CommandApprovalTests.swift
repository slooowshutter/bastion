import Testing
@testable import BastionKit

private let a3203Input = #"{"command":"swift test"}"#

private func a3203Events(_ itemID: String, requestID: String, after: UInt64 = 0, tool: String = "Bash") -> [BNAgentEvent] {
    var toolEvent = BNAgentEvent()
    toolEvent.seq = after + 1
    toolEvent.turnID = "first"
    toolEvent.itemID = itemID
    toolEvent.itemCompleted.item = .with {
        $0.itemID = itemID
        $0.kind = .toolCall
        $0.name = tool
        $0.toolKind = .execute
        $0.inputJson = a3203Input
    }
    var requested = BNAgentEvent()
    requested.seq = after + 2
    requested.itemID = itemID
    requested.turnID = "first"
    requested.approvalRequested = .with {
        $0.toolName = tool
        $0.requestID = requestID
        $0.inputJson = a3203Input
        $0.options = [.allowOnce, .deny]
    }
    var resolved = BNAgentEvent()
    resolved.seq = after + 3
    resolved.turnID = "first"
    resolved.approvalResolved = .with {
        $0.requestID = requestID
        $0.outcome = .deny
        $0.by = .user
    }
    return [toolEvent, requested, resolved]
}

private func a3203State(_ events: [BNAgentEvent]) -> ChatState {
    var state = ChatState()
    for event in events { ChatStore.apply(&state, event) }
    return state
}

@Test func a3203_storedDecisionSurvivesResultsNewTurnsAndReplay() {
    var events = a3203Events("first-tool", requestID: "req")
    let waiting = a3203State(Array(events.prefix(2)))
    #expect(waiting.approvals.count == 1 && waiting.entries.first?.commandApproval == nil)
    var finished = events[0]
    finished.seq = 4
    finished.itemCompleted.item.inputJson = ""
    finished.itemCompleted.item.status = .declined
    events.append(finished)
    events.append(.with { $0.seq = 5; $0.turnID = "first"; $0.turnCompleted.status = .completed })
    var second = a3203Events("second-tool", requestID: "req", after: 5, tool: "shell")
    for index in second.indices { second[index].turnID = "next" }
    second[2].approvalResolved.outcome = .allowOnce
    let all = a3203State(events + second)
    #expect(all.entries.compactMap { $0.commandApproval?.outcome } == [.deny, .allowOnce])
    var late = ChatState()
    ChatStore.reset(&late, .with { $0.seq = 5 })
    for event in second { ChatStore.apply(&late, event) }
    #expect(ChatStore.prepend(&late, events))
    #expect(late == all)
    ChatStore.reset(&late, .with { $0.seq = 8 })
    #expect(late.entries.isEmpty)
}

@Test func a3203_neverInferACommandFromTransientSupersededOrMismatchedInput() {
    let events = a3203Events("tool", requestID: "req")
    let invalid: [(inout [BNAgentEvent]) -> Void] = [
        { $0[0].seq = 0 }, { $0[1].seq = 0 }, { $0[2].seq = 0 },
        { $0[1].approvalRequested.server = "remote" }, { $0[1].approvalRequested.inputCut = true },
        { $0[0].itemCompleted.item.inputCut = true }, { $0[0].itemCompleted.item.name = "Write" },
        { $0[1].approvalRequested.inputJson = #"{"command":"different"}"# },
        { $0[1].itemID = "elsewhere" }, { $0[1].turnID = "other" }, { $0[2].turnID = "other" },
        { $0[2].itemID = "other" }, { $0[2].approvalResolved.requestID = "other" },
        { $0[2].body = .sessionExited(.init()) }, { $0[2].body = .turnCompleted(.init()) },
    ]
    for change in invalid {
        var changed = events
        change(&changed)
        #expect(a3203State(changed).entries.allSatisfy { $0.commandApproval == nil })
    }
    var replacement = a3203Events("other", requestID: "req", after: 2)
    let duplicate = a3203State(Array(events.prefix(2)) + replacement)
    #expect(duplicate.entries.allSatisfy { $0.commandApproval == nil })
    replacement[1].approvalRequested.requestID = "other-req"
    replacement[2].approvalResolved.requestID = "other-req"
    replacement[2].approvalResolved.by = .agent
    replacement[2].approvalResolved.outcome = .cancelled
    var first = events[2]
    first.seq = 6
    let both = a3203State(Array(events.prefix(2)) + replacement + [first])
    #expect(both.entries.compactMap { $0.commandApproval?.outcome } == [.deny, .cancelled])
    #expect(both.entries.compactMap { $0.commandApproval?.by } == [.user, .agent])
    var changed = events[0]
    changed.seq = 4
    changed.itemCompleted.item.inputJson = #"{"command":"new"}"#
    #expect(a3203State(events + [changed]).entries.first?.commandApproval == nil)
}

@Test func a3203_resetMayAnnounceTheExactRequestThatWillReplay() {
    let events = a3203Events("first", requestID: "req")
    func replay(_ announcement: BNAgentEvent) -> ChatState {
        var state = ChatState()
        ChatStore.reset(&state, .with { $0.pendingApprovals = [announcement] })
        for event in events { ChatStore.apply(&state, event) }
        return state
    }
    #expect(replay(events[1]) == a3203State(events))
    var changed = events[1]
    changed.seq += 1
    #expect(replay(changed).entries.first?.commandApproval == nil)
    changed = events[1]
    changed.approvalRequested.inputJson = #"{"command":"different"}"#
    #expect(replay(changed).entries.first?.commandApproval == nil)
}

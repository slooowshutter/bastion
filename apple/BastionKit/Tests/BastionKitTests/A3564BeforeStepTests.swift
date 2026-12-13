import BastionKit
import Foundation
import Testing

private func a3564Tool(_ id: String, _ status: BNToolStatus = .completed, turn: String = "current",
                       kind: BNToolKind = .execute, output: String = "", cut: Bool = false) -> ChatEntry {
    let item = BNItem.with {
        $0.itemID = id
        $0.kind = .toolCall
        $0.name = kind == .execute ? "Bash" : "private-name"
        $0.toolKind = kind
        $0.status = status
        $0.title = "private-title"
        $0.inputJson = #"{"command":"private-command"}"#
        $0.output = output
        $0.outputCut = cut
    }
    return ChatEntry(id: id, turnID: turn, tsMs: 1, body: .item(item))
}

private func a3564Rows(_ state: ChatState) -> [ChatRow] {
    ChatRows.make(state, timeZone: .gmt, locale: .current)
}

private func a3564Turn(_ id: String, _ status: BNTurnStatus) -> ChatEntry {
    var turn = ChatTurn()
    turn.completed = .with { $0.status = status }
    return ChatEntry(id: "turn-" + id, turnID: id, tsMs: 1, body: .turn(turn))
}

private func a3564Ask() -> ChatState {
    var state = ChatState()
    state.chat.state = .requiresAction
    state.approvals = [ChatApproval(itemID: "ask", request: .with { $0.requestID = "request"; $0.toolName = "Read" })]
    state.entries = [a3564Tool("earlier", turn: "earlier"), a3564Tool("here"), a3564Tool("ask", .awaitingApproval)]
    return state
}

private func a3564Approval(in rows: [ChatRow]) throws -> ApprovalRow {
    try #require(rows.compactMap { row -> ApprovalRow? in
        if case .approval(let ask) = row { return ask }
        return nil
    }.first)
}

@Test func a3564_onlyThreeCompletedOrFailedCallsInOrderWithoutUntrustedNamesCommandsOrOutput() throws {
    var state = a3564Ask()
    state.entries.insert(contentsOf: [
        a3564Tool("edit", kind: .edit, output: "private-output\n"),
        a3564Tool("running", .running), a3564Tool("denied", .declined),
        a3564Tool("command", .failed, output: "private-first\r\nprivate-second"),
        a3564Tool("cancelled", .cancelled), a3564Tool("outside", kind: .mcp, output: "private-cut", cut: true),
    ], at: 2)
    state.entries.append(a3564Tool("late"))
    let rows = a3564Rows(state)
    let steps = ChatBeforeStep.beforeApproval(try a3564Approval(in: rows), in: state, rows: rows)
    #expect(steps.map(\.name) == ["Edit", "Bash", "MCP tool"])
    #expect(steps.map(\.status) == [.done, .failed, .done])
    #expect(steps.map(\.preview) == ["1 line of output", "2 lines of output", "Output cut"])
    #expect(!String(reflecting: steps).contains("private"))
}

@Test func a3564_resolvedMissingDuplicateStreamingOrOlderTurnRequestsCannotSupplyEvidence() throws {
    let original = a3564Ask()
    let rows = a3564Rows(original)
    let ask = try a3564Approval(in: rows)
    #expect(ChatBeforeStep.beforeApproval(ask, in: original, rows: rows).count == 1)
    var state = original
    state.approvals = []
    #expect(ChatBeforeStep.beforeApproval(ask, in: state, rows: rows).isEmpty)
    state = original
    state.entries.removeLast()
    #expect(ChatBeforeStep.beforeApproval(ask, in: state, rows: a3564Rows(state)).isEmpty)
    state = original
    state.entries.append(original.entries[2])
    #expect(ChatBeforeStep.beforeApproval(ask, in: state, rows: rows).isEmpty)
    state = original
    state.entries[1].isStreaming = true
    #expect(ChatBeforeStep.beforeApproval(ask, in: state, rows: rows).isEmpty)
    state = original
    state.entries[2].turnID = ""
    #expect(ChatBeforeStep.beforeApproval(ask, in: state, rows: rows).isEmpty)
    state = original
    state.entries.append(a3564Tool("after", turn: "next"))
    #expect(ChatBeforeStep.beforeApproval(ask, in: state, rows: rows).isEmpty)
    state = original
    state.entries.append(a3564Turn("current", .failed))
    #expect(ChatBeforeStep.beforeApproval(ask, in: state, rows: rows).isEmpty)
}

@Test func a3564_failureNeedsTheLatestRecordedTurnAndMatchingChatRows() {
    var state = ChatState()
    state.chat.state = .exited
    state.entries = [
        a3564Tool("before", turn: "previous"), a3564Turn("previous", .failed),
        a3564Tool("failed", .failed, kind: .read), a3564Turn("current", .failed),
        ChatEntry(id: "notice", turnID: "current", tsMs: 2, body: .notice(BNNotice())),
    ]
    let rows = a3564Rows(state)
    let steps = ChatBeforeStep.beforeFailure(in: state, rows: rows)
    #expect(steps.map(\.name) == ["Read"] && steps.map(\.preview) == [""])
    #expect(ChatBeforeStep.beforeFailure(in: state, rows: []).isEmpty)
    state.chat.state = .running
    #expect(ChatBeforeStep.beforeFailure(in: state, rows: rows).isEmpty)
    state.chat.state = .idle
    state.entries.append(a3564Tool("new", turn: "new"))
    #expect(ChatBeforeStep.beforeFailure(in: state, rows: a3564Rows(state)).isEmpty)
    state.entries.append(a3564Turn("new", .interrupted))
    #expect(ChatBeforeStep.beforeFailure(in: state, rows: a3564Rows(state)).isEmpty)
}

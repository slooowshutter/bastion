import Foundation
import Testing

@testable import PitwallKit

// Card F2A: the rows of an engine question and of a nested run
// (CONTRACTS-4.md 9, 11.5, 11.6).

private func stored(_ state: inout ChatState, seq: UInt64, ms: UInt64, item: String = "", _ body: PWAgentEvent.OneOf_Body) {
    var event = PWAgentEvent()
    event.seq = seq
    event.tsMs = ms
    event.turnID = "t1"
    event.itemID = item
    event.body = body
    ChatStore.apply(&state, event)
}

private func text(_ id: String, _ words: String) -> PWAgentEvent.OneOf_Body {
    var item = PWItem()
    item.itemID = id
    item.kind = .assistantText
    item.text = words
    var completed = PWItemCompleted()
    completed.item = item
    return .itemCompleted(completed)
}

private func nested(_ chatID: String, title: String, ms: UInt64) -> PWAgentEvent {
    var run = PWNestedRun()
    run.chatID = chatID
    run.agent = "claude"
    run.model = "haiku"
    run.title = title
    var event = PWAgentEvent()
    event.seq = 9
    event.tsMs = ms
    event.body = .nestedRun(run)
    return event
}

private func request(_ id: String, server: String) -> PWApprovalRequested {
    var request = PWApprovalRequested()
    request.requestID = id
    request.toolName = server.isEmpty ? "Bash" : "mcp__pitwall__\(server)__search"
    request.title = server.isEmpty ? "" : "\(server): search"
    request.inputJson = server.isEmpty ? #"{"command":"ls"}"# : #"{"query":"x"}"#
    request.options = server.isEmpty ? [.allowOnce, .deny] : [.allowOnce, .allowAlways, .deny]
    request.server = server
    return request
}

private let utc = TimeZone(identifier: "UTC") ?? .gmt
private let posix = Locale(identifier: "en_US_POSIX")

@Test func f2a_engineQuestionRowCarriesTheRequest() {
    var state = ChatState()
    stored(&state, seq: 1, ms: 10, .approvalRequested(request("hub-1", server: "notion")))
    stored(&state, seq: 2, ms: 11, .approvalRequested(request("q1", server: "")))
    let approvals = ChatRows.make(state, timeZone: utc, locale: posix).compactMap { row -> ApprovalRow? in
        if case .approval(let approval) = row { return approval }
        return nil
    }
    #expect(approvals.count == 2)
    #expect(approvals.first?.engineQuestion?.server == "notion")
    #expect(approvals.first?.engineQuestion?.options == [.allowOnce, .allowAlways, .deny])
    // A question of the agent stays as it was.
    #expect(approvals.last?.engineQuestion == nil)
}

@Test func f2a_nestedRunEventGivesARowInItsPlace() {
    var state = ChatState()
    stored(&state, seq: 1, ms: 100, item: "a", text("a", "Before."))
    stored(&state, seq: 2, ms: 300, item: "b", text("b", "After."))
    let runs = [nested("n1", title: "Check the tests", ms: 200), nested("n1", title: "Twice", ms: 250), nested("n2", title: "", ms: 400)]
    let rows = ChatRows.make(state, nestedRuns: runs, timeZone: utc, locale: posix)
    #expect(rows.map(\.id) == ["a#0", "nested-n1", "b#0", "nested-n2"])
    guard case .notice(let notice) = rows[1] else {
        Issue.record("the row of a nested run is a notice")
        return
    }
    #expect(notice.nestedRun == NestedRunRow(chatID: "n1", text: "claude · haiku — Check the tests"))
    #expect(notice.text == "claude · haiku — Check the tests")
    if case .notice(let last) = rows[3] { #expect(last.nestedRun?.text == "claude · haiku — New chat") }
    // With no run the rows are those of `make`.
    #expect(ChatRows.make(state, nestedRuns: [], timeZone: utc, locale: posix) == ChatRows.make(state, timeZone: utc, locale: posix))
}

@Test func f2a_theStoreKeepsNestedRunEvents() {
    var state = ChatState()
    stored(&state, seq: 5, ms: 100, item: "a", text("a", "Before."))
    var first = nested("n1", title: "Check the tests", ms: 200)
    first.seq = 6
    ChatStore.apply(&state, first)
    // A second event of the same nested chat, and a transient one, add nothing.
    var again = nested("n1", title: "Twice", ms: 250)
    again.seq = 7
    ChatStore.apply(&state, again)
    var transient = nested("n3", title: "Transient", ms: 260)
    transient.seq = 0
    ChatStore.apply(&state, transient)
    #expect(state.nestedRuns == [first])
    // `make` gives its row with no run passed.
    #expect(ChatRows.make(state, timeZone: utc, locale: posix).map(\.id) == ["a#0", "nested-n1"])

    // An older page puts its runs first.
    var older = nested("n0", title: "Older", ms: 50)
    older.seq = 4
    var page: [PWAgentEvent] = []
    for seq in 1...3 {
        var event = PWAgentEvent()
        event.seq = UInt64(seq)
        event.tsMs = UInt64(seq)
        page.append(event)
    }
    state.oldestSeq = 5
    #expect(ChatStore.prepend(&state, page + [older]))
    #expect(state.nestedRuns == [older, first])

    // A reset drops them, as the rest of the rows.
    ChatStore.reset(&state, PWSessionReset())
    #expect(state.nestedRuns.isEmpty)
}

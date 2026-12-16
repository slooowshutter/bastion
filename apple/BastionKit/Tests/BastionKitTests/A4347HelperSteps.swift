import Foundation
import Testing
@testable import BastionKit

private func tool4347(_ id: String, _ kind: BNToolKind, parent: String = "", turn: String = "turn",
                      edit: (inout BNItem) -> Void = { _ in }) -> ChatEntry {
    var item = BNItem()
    item.itemID = id
    item.kind = .toolCall
    item.toolKind = kind
    item.parentItemID = parent
    item.status = .completed
    edit(&item)
    return ChatEntry(id: id, turnID: turn, tsMs: 1, body: .item(item))
}

private func history4347(_ entries: [ChatEntry]) -> [LoadedToolCall] {
    var state = ChatState()
    state.entries = entries
    return LoadedToolCall.history(in: state, rows: ChatRows.make(state, timeZone: .gmt, locale: .current))
}

@Test func a4347_onlyDirectStepsUnderTheirRootWithOriginalCallsIntact() throws {
    let calls = history4347([
        tool4347("lead", .agent) { $0.inputJson = #"{"prompt":"review"}"# },
        tool4347("other", .agent),
        tool4347("file", .read, parent: "lead") { $0.status = .pending },
        tool4347("find", .search, parent: "other") { $0.status = .running },
        tool4347("sub", .agent, parent: "lead"),
        tool4347("deeper", .edit, parent: "sub"),
        tool4347("check", .execute, parent: "lead") { $0.status = .failed },
    ])
    #expect(calls.map(\.id) == ["lead", "other", "file", "find", "sub", "deeper", "check"])
    let lead = try #require(calls.first)
    #expect(lead.line.inputJSON == #"{"prompt":"review"}"#)
    #expect(lead.helperSteps == [
        .init(verb: "Read", status: "Pending", duration: nil),
        .init(verb: "Asked an agent", status: "Done", duration: nil),
        .init(verb: "Ran", status: "Failed", duration: nil),
    ])
    #expect(calls.dropFirst().first?.helperSteps == [.init(verb: "Searched", status: "Running", duration: nil)])
    #expect(calls.dropFirst(2).allSatisfy { $0.helperSteps.isEmpty })
    #expect(lead.recorded(at: 8, hideInput: false).helperSteps.isEmpty)
}

@Test func a4347_useMeasuredDurationEvenWhenZero() throws {
    var state = ChatState()
    state.entries = [tool4347("root", .agent)]
    let events: [(String, UInt64, BNToolStatus)] = [
        ("first", 20, .running), ("first", 20, .completed),
        ("second", 30, .running), ("second", 55, .declined), ("third", 60, .cancelled),
    ]
    for (index, sample) in events.enumerated() {
        let (id, time, status) = sample
        var event = BNAgentEvent()
        event.seq = UInt64(index + 1)
        event.tsMs = time
        event.itemID = id
        event.turnID = "turn"
        event.itemCompleted.item = .with {
            $0.itemID = id
            $0.kind = .toolCall
            $0.toolKind = .read
            $0.status = status
            $0.parentItemID = "root"
        }
        ChatStore.apply(&state, event)
    }
    let calls = LoadedToolCall.history(in: state, rows: ChatRows.make(state, timeZone: .gmt, locale: .current))
    let lead = try #require(calls.first)
    #expect(lead.helperSteps.map(\.duration) == ["0 ms", "25 ms", nil])
    #expect(lead.helperSteps.map(\.status) == ["Done", "Denied", "Stopped"])
}

@Test func a4347_missingInvalidOrConflictingIdentityHasNoSteps() {
    let root = tool4347("café", .agent)
    let child = tool4347("read", .read, parent: "café")
    let oversized = String(repeating: "a", count: Limits.eventNameMaxBytes + 1)
    let invalid: [[ChatEntry]] = [
        [child], [child, root], [root, root, child], [root, child, child],
        [root, child, tool4347("cafe\u{301}", .agent) { $0.redacted = true }],
        [root, child, tool4347("wrong", .read) { $0.itemID = "read" }],
        [root, tool4347("read", .read, parent: "cafe\u{301}")],
        [root, tool4347("read", .read, parent: "café", turn: "elsewhere")],
        [tool4347("café", .agent, turn: "é"), tool4347("read", .read, parent: "café", turn: "e\u{301}")],
        [tool4347("café", .other), child], [tool4347("café", .agent, parent: "absent"), child],
        [root, tool4347("read", .read, parent: "read")],
        [root, tool4347(oversized, .read, parent: "café")],
    ]
    for entries in invalid { #expect(history4347(entries).allSatisfy { $0.helperSteps.isEmpty }) }
    for turn in ["", "two words", "t\u{202E}", oversized] {
        let entries = [tool4347("café", .agent, turn: turn), tool4347("read", .read, parent: "café", turn: turn)]
        #expect(history4347(entries).allSatisfy { $0.helperSteps.isEmpty })
    }
    let bad: [(inout BNItem) -> Void] = [
        { $0.synthetic = true }, { $0.redacted = true }, { $0.status = .awaitingApproval },
        { $0.status = .unspecified }, { $0.status = .UNRECOGNIZED(99) },
        { $0.toolKind = .unspecified }, { $0.toolKind = .UNRECOGNIZED(99) },
    ]
    for change in bad {
        #expect(history4347([tool4347("café", .agent, edit: change), child]).allSatisfy { $0.helperSteps.isEmpty })
        #expect(history4347([root, tool4347("read", .read, parent: "café", edit: change)]).allSatisfy { $0.helperSteps.isEmpty })
    }
}

@Test func a4347_maskedInputAndCallerSuppliedRowsNeverSupplyStepText() throws {
    var state = ChatState()
    state.entries = [tool4347("root", .agent), tool4347("é", .execute, parent: "root") {
        $0.name = "custom"
        $0.title = "fabricated"
        $0.inputJson = #"{"command":"cat .env"}"#
        $0.output = "unrelated output"
    }, tool4347("last", .fetch, parent: "root")]
    let rows = ChatRows.make(state, timeZone: .gmt, locale: .current)
    guard case .tools(var group) = rows.first else { Issue.record("Missing tool group"); return }
    try #require(group.lines.count == 3)
    group.lines[1].verb = "malicious"
    group.lines.swapAt(1, 2)
    let calls = LoadedToolCall.history(in: state, rows: [.tools(group)])
    #expect(calls.map(\.id) == ["root", "last", "é"])
    #expect(calls.first?.helperSteps.map(\.verb) == ["Ran", "Fetched"])
    #expect(calls.last?.shortName == nil)
    #expect(calls.last?.line.verb == "malicious")

    group.lines.remove(at: 1)
    var rootOnly = group
    rootOnly.lines.removeLast()
    var duplicate = group
    duplicate.lines.removeFirst()
    duplicate.lines[0].id = "e\u{301}"
    let stale: [[ChatRow]] = [
        [.tools(rootOnly)], [.tools(group), .tools(rootOnly)], [.tools(group), .tools(duplicate)],
    ]
    for rows in stale {
        #expect(LoadedToolCall.history(in: state, rows: rows).allSatisfy { $0.helperSteps.isEmpty })
    }
    for id in ["root", "e\u{301}"] {
        state.approvals = [ChatApproval(itemID: id, request: BNApprovalRequested())]
        #expect(LoadedToolCall.history(in: state, rows: [.tools(group)]).allSatisfy { $0.helperSteps.isEmpty })
    }
}

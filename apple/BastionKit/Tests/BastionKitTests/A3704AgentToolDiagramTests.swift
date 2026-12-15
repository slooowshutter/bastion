import SwiftUI
import Testing
@testable import BastionKit

private func access04(names: [String] = ["Read", "Edit", "Search"]) throws -> ChatToolAccess {
    var report = BNChatTools()
    report.chatID = "thread"
    report.builtinKnown = true
    report.tools = names.map { name in
        BNToolEntry.with {
            $0.name = name
            $0.key = "builtin:claude:\(name)"
            $0.origin = .builtIn
            $0.scope = .workspace
            $0.state = name == "Search" ? .off : .on
            $0.offered = true
        }
    }
    return try #require(ChatToolAccess(report, chatID: "thread"))
}

private func state04(_ calls: [(String, BNToolStatus)] = []) -> ChatState {
    var state = ChatState()
    state.chat.chatID = "thread"
    state.chat.agent = "claude"
    state.entries = calls.enumerated().map { index, call in
        let item = BNItem.with {
            $0.itemID = "item-\(index)"
            $0.kind = .toolCall
            $0.toolKind = .read
            $0.name = call.0
            $0.status = call.1
        }
        return ChatEntry(id: item.itemID, turnID: "turn", tsMs: 1, body: .item(item))
    }
    return state
}

@MainActor @Test func a3704_availableEvenWhenEmptyButDisabledCallsStayReadOnly() throws {
    let history = state04([("Read", .completed), ("Read", .running), ("Search", .failed)])
    let map = AgentToolMap(access: try access04(), state: history)
    var opened: [[String]] = []
    let diagram = AgentToolDiagram(map: map, agentName: "Agent", detail: "", accent: .blue, rowPrefix: "tools") { tool in
        if let calls = tool.calls { opened.append(calls.map(\.id)) }
    }
    #expect(diagram.totals == "3 loaded calls · 1 running")
    #expect(AgentToolDiagram.label(map.rows[0].access) == "Read, Built-in, Available")
    #expect(AgentToolDiagram.value(map.rows[0]) == "2 loaded calls · Running")
    #expect(AgentToolDiagram.value(map.rows[1]) == "No loaded calls")
    #expect(AgentToolDiagram.label(map.rows[2].access) == "Search, Built-in, Off")
    #expect(AgentToolDiagram.value(map.rows[2]) == "1 loaded call · Failed")
    for row in map.rows { diagram.activate(row.id) }
    diagram.activate(-1)
    #expect(opened == [["item-1", "item-0"], []])
}

@MainActor @Test func a3704_absentAndStaleHistoryAreNotReportedAsZero() throws {
    let access = try access04()
    var other = state04()
    other.chat.chatID = "replaced"
    for state: ChatState? in [nil, other, state04()] {
        let map = AgentToolMap(access: access, state: state)
        var opened = false
        let diagram = AgentToolDiagram(map: map, agentName: "Agent", detail: "", accent: .blue, rowPrefix: "tools") { _ in
            opened = true
        }
        diagram.activate(map.rows[0].id)
        let current = state?.chat.chatID == "thread"
        #expect(opened == current)
        #expect(diagram.totals == (current ? "0 loaded calls · 0 running" : "Loaded calls unknown"))
        #expect(AgentToolDiagram.value(map.rows[0]) == (current ? "No loaded calls" : "Loaded calls unknown"))
    }
}

@MainActor @Test func a3704_hiddenNamesStayHiddenAndUnverifiedHistoryCannotOpen() throws {
    let report = try access04(names: ["folder/example", "Read"])
    let map = AgentToolMap(access: report, state: state04([("Read", .running)]))
    let diagram = AgentToolDiagram(map: map, agentName: "Agent", detail: "", accent: .blue, rowPrefix: "tools") { _ in
        Issue.record("An unverified tool opened")
    }
    #expect(AgentToolDiagram.label(map.rows[0].access) == "Hidden tool, Unverified source, Access unknown")
    #expect(diagram.totals == "1 loaded call · 1 running")
    #expect(AgentToolDiagram.value(map.rows[1]) == "Loaded calls unknown")
    for row in map.rows { diagram.activate(row.id) }
}

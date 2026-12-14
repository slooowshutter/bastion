import BastionKit
import Foundation
import Testing

private func a3882Item(_ name: String = "mcp__bastion__docs__find") -> BNItem {
    BNItem.with {
        $0.itemID = "call"
        $0.kind = .toolCall
        $0.toolKind = .mcp
        $0.status = .completed
        $0.name = name
    }
}

private func a3882State(_ item: BNItem) -> ChatState {
    var event = BNAgentEvent()
    event.seq = 1
    event.tsMs = 200
    event.turnID = "turn"
    event.itemID = item.itemID
    event.itemCompleted.item = item
    var state = ChatState()
    ChatStore.apply(&state, event)
    return state
}

private func a3882Lines(_ state: ChatState) -> [ToolLine] {
    let rows = ChatRows.make(state, nestedRuns: [], timeZone: .gmt, locale: .current, agents: [], fileReferences: true)
    return rows.flatMap { row -> [ToolLine] in
        if case .tools(let tools) = row { return tools.lines }
        return []
    }
}

private func a3882Line(_ item: BNItem) throws -> ToolLine {
    try #require(a3882Lines(a3882State(item)).first)
}

@Test func a3882_keepsOriginalNamesAndStatusesForBothAgentSpellings() throws {
    let hub = "scores-2__get__Standings_v2"
    for (name, label) in [("mcp__bastion__" + hub, hub + " (bastion)"), ("bastion_" + hub, "bastion_" + hub)] {
        var item = a3882Item(name)
        for status in [BNToolStatus.completed, .failed] {
            item.status = status
            let line = try a3882Line(item)
            let call = try #require(line.hubCall)
            #expect(call.server == "scores-2" && call.tool == "get__Standings_v2")
            #expect(line.name == label && line.id == item.itemID && line.verb == "Used")
            #expect(line.status == (status == .completed ? ToolLineStatus.done : .failed))
            #expect(line.fileReference == nil && line.editCount == nil)
        }
    }
}

@Test func a3882_onlyUsesTheRecordedMCPNameAndKeepsFileReferences() throws {
    var item = a3882Item()
    item.title = "src/file.swift"
    let line = try a3882Line(item)
    #expect(line.name == item.title && line.hubCall?.server == "docs")
    item.toolKind = .read
    let read = try a3882Line(item)
    #expect(read.fileReference == item.title && read.hubCall == nil)
    item = a3882Item("other")
    item.title = "mcp__bastion__docs__find"
    item.inputJson = #"{"command":"bastion_docs__find"}"#
    item.output = item.title
    #expect(try a3882Line(item).hubCall == nil)
}

@Test func a3882_honorsHostBoundariesAndKeepsShortenedSuffixes() throws {
    let server = "a" + String(repeating: "2", count: Limits.mcpServerNameMax - 1)
    let tail = "_deadbeef"
    let tool = String(repeating: "t", count: Limits.hubNameMax - (server + "__" + tail).utf8.count) + tail
    let name = "mcp__bastion__" + server + "__" + tool
    let line = try a3882Line(a3882Item(name))
    #expect(line.hubCall?.server == server && line.hubCall?.tool == tool)
    #expect(try a3882Line(a3882Item(name + "x")).hubCall == nil)
    #expect(try a3882Line(a3882Item("bastion_" + server + "x__get")).hubCall == nil)
}

@Test func a3882_declinesBuiltInsMalformedAndSensitiveNames() throws {
    for name in [
        "", "docs__find", "bastion_search", "mcp__bastion__search", "mcp__other__docs__find",
        "bastion_bastion__get", "bastion_Docs__get", "bastion_2docs__get", "bastion_my_docs__get",
        "bastion___get", "bastion_docs__", "bastion_docs__find/all", "bastion_docs__fïnd", "bastion_docs__get\n",
        "bastion_docs__get\u{202e}", "bastion_docs__api_key", "bastion_secret__find", "bastion_docs__[redacted]"
    ] {
        #expect(try a3882Line(a3882Item(name)).hubCall == nil)
    }
}

@Test func a3882_requiresCompletedOrFailedUncutMCPCalls() throws {
    for status in BNToolStatus.allCases + [.UNRECOGNIZED(99)] where status != .completed && status != .failed {
        var item = a3882Item()
        item.status = status
        #expect(try a3882Line(item).hubCall == nil)
    }
    for kind in BNToolKind.allCases + [.UNRECOGNIZED(99)] where kind != .mcp {
        var item = a3882Item()
        item.toolKind = kind
        #expect(try a3882Line(item).hubCall == nil)
    }
    for key in [\BNItem.synthetic, \BNItem.redacted, \BNItem.inputCut, \BNItem.textCut, \BNItem.outputCut] {
        var item = a3882Item()
        item[keyPath: key] = true
        #expect(try a3882Line(item).hubCall == nil)
    }
    var item = a3882Item()
    item.inputJson = #"{"cut":true}"#
    #expect(try a3882Line(item).hubCall == nil)
}

@Test func a3882_rejectsStreamingAndAmbiguousRecords() throws {
    var state = a3882State(a3882Item())
    let entry = try #require(state.entries.first)
    var mismatched = entry
    mismatched.id = "other"
    var noTurn = entry
    noTurn.turnID = ""
    var streaming = entry
    streaming.isStreaming = true
    for entries in [[mismatched], [noTurn], [streaming], [entry, entry], [entry, mismatched]] {
        state.entries = entries
        let lines = a3882Lines(state)
        #expect(lines.count == entries.count)
        #expect(lines.allSatisfy { $0.hubCall == nil })
    }
}

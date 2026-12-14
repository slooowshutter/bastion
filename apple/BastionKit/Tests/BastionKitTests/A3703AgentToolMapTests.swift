import Foundation
import Testing
@testable import BastionKit

private func tool03(_ name: String, key: String? = nil, server: String = "",
                    origin: BNToolOrigin = .builtIn, offered: Bool = true) -> BNToolEntry {
    .with {
        $0.name = name
        $0.key = key ?? "builtin:claude:\(name)"
        $0.server = server
        $0.origin = origin
        $0.scope = .workspace
        $0.state = .on
        $0.offered = offered
    }
}

private func access03(_ tools: [BNToolEntry], cut: Bool = false) throws -> ChatToolAccess {
    var report = BNChatTools()
    report.chatID = "thread"
    report.builtinKnown = true
    report.tools = tools
    report.cut = cut
    return try #require(ChatToolAccess(report, chatID: "thread"))
}

private func state03(_ entries: [ChatEntry]) -> ChatState {
    var state = ChatState()
    state.chat.chatID = "thread"
    state.chat.agent = "claude"
    state.entries = entries
    return state
}

private func item03(_ id: String, _ name: String, _ status: BNToolStatus = .completed,
                    change: (inout BNItem) -> Void = { _ in }) -> ChatEntry {
    var item = BNItem()
    item.itemID = id
    item.kind = .toolCall
    item.name = name
    item.title = "Edit"
    item.toolKind = .read
    item.status = status
    change(&item)
    return ChatEntry(id: id, turnID: "turn", tsMs: 1, body: .item(item))
}

@Test func a3703_matchOriginalToolNamesNeverTitlesAndKeepAccessSeparate() throws {
    let report = try access03([tool03("Read"), tool03("Edit"), tool03("Search", offered: false)])
    let state = state03([item03("one", "Read"), item03("two", "Read", .running), item03("old", "Search", .failed)])
    let map = AgentToolMap(access: report, state: state)
    #expect(map.total == 3 && map.running == 1)
    #expect(map.rows[0].calls?.map(\.id) == ["two", "one"])
    #expect(map.rows[0].activity == "Running")
    #expect(map.rows[1].calls?.isEmpty == true)
    #expect(map.rows[2].activity == "Failed")
    #expect(!map.rows[2].access.available)
}

@Test func a3703_unknownProfileOrChatIsNotAnEmptyTranscript() throws {
    let read = tool03("Read")
    let report = try access03([read])
    var state = state03([item03("one", "Read")])
    #expect(AgentToolMap(access: report, state: nil).total == nil)
    #expect(AgentToolMap(access: report, state: state03([])).total == 0)
    for result in [try access03([read, read]), try access03([read], cut: true)] {
        let map = AgentToolMap(access: result, state: state)
        #expect(map.rows.allSatisfy { $0.calls == nil })
    }
    state.chat.chatID = "other"
    #expect(AgentToolMap(access: report, state: state).rows.first?.calls == nil)
}

@Test func a3703_requireAnExactAgentAndAnUnambiguousRegistry() throws {
    let report = try access03([tool03("Read")])
    var state = state03([item03("one", "Read")])
    for id in ["codex", "antigravity", "unknown", "claude\u{301}"] {
        state.chat.agent = id
        #expect(AgentToolMap(access: report, state: state).rows.first?.calls == nil)
    }
    state.chat.agent = "custom"
    var custom = BNAgent()
    custom.kind = .claude
    custom.agentID = "custom"
    #expect(AgentToolMap(access: report, state: state, agents: [custom]).rows.first?.calls?.count == 1)
    #expect(AgentToolMap(access: report, state: state, agents: [custom, custom]).total == nil)
}

@Test func a3703_doNotExposeHiddenAmbiguousOrNestedCalls() throws {
    let report = try access03([tool03("Read")])
    let state = state03([
        item03("wait", "Read", .pending), item03("redacted", "Read") { $0.redacted = true },
        item03("one", "Read"), item03("one", "Read"),
        item03("nested", "Read") { $0.parentItemID = "agent" },
        item03("input", "Read") { $0.inputCut = true },
        item03("id", "Read") { $0.itemID = "wrong" }, item03("wrong", "Read"),
        item03("different", "read"), item03("keep", "Read", .failed)
    ])
    let tool = try #require(AgentToolMap(access: report, state: state).rows.first)
    #expect(tool.calls?.map(\.id) == ["keep"])
    #expect(tool.activity == "Failed")
}

@Test func a3703_serverProfileAndWireNameMustAgree() throws {
    let name = "mcp__bastion__calendar__list"
    let hub = tool03(name, key: "hub:calendar__list", server: "calendar", origin: .outside)
    let agent = tool03("mcp__outside__list", server: "outside", origin: .agentMcp)
    let other = tool03("mcp__bastion__calendar__add", key: "hub:calendar__add", server: "other", origin: .outside)
    let unsafe = tool03("mcp__bastion__calendar__list", key: "hub:calendar__create", server: "calendar", origin: .outside)
    let state = state03([item03("first", name) { $0.toolKind = .mcp }, item03("two", agent.name) { $0.toolKind = .mcp }])
    let map = AgentToolMap(access: try access03([hub, agent, other]), state: state)
    #expect(map.rows[0].calls?.map(\.id) == ["first"])
    #expect(map.rows[1].calls?.map(\.id) == ["two"])
    #expect(map.rows[2].calls == nil)
    #expect(AgentToolMap(access: try access03([unsafe]), state: state).rows[0].calls == nil)
}

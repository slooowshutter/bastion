import Testing
@testable import BastionKit

private func a4161Tool(_ kinds: [BNToolKind], duplicate: Bool = false, change: (inout BNToolEntry) -> Void = { _ in }) throws -> AgentToolMap.Tool {
    var entry = BNToolEntry()
    entry.key = "builtin:claude:Read"
    entry.name = "Read"
    entry.origin = .builtIn
    entry.offered = true
    entry.scope = .workspace
    entry.state = .on
    entry.description_p = "Read a sensitive document"
    change(&entry)
    var reply = BNChatTools()
    reply.chatID = "chat"
    reply.builtinKnown = true
    reply.tools = duplicate ? [entry, entry] : [entry]
    let access = try #require(ChatToolAccess(reply, chatID: "chat"))
    var state = ChatState()
    state.chat.chatID = reply.chatID
    state.chat.agent = "claude"
    state.entries = kinds.enumerated().map { index, kind in
        var item = BNItem()
        item.itemID = "call-\(index)"
        item.kind = .toolCall
        item.toolKind = kind
        item.name = entry.name
        item.title = "Wrong title.swift"
        item.status = .completed
        item.inputJson = #"{"file_path":"Private.swift"}"#
        item.output = "Untrusted output"
        return ChatEntry(id: item.itemID, turnID: "turn", tsMs: 1, body: .item(item))
    }
    return try #require(AgentToolMap(access: access, state: state).rows.first)
}

@Test func a4161_activityUsesOnlyTheMatchedOperationAndReportedAccess() throws {
    let report = try a4161Tool([.read, .read]) { $0.nextPrompt = true }
    #expect(report.activityDescription == "Built-in · Available · Changes apply at the next prompt · File read requests")
    for kinds: [BNToolKind] in [[], [.edit, .read], [.other], [.mcp]] {
        let tool = try a4161Tool(kinds)
        #expect(tool.calls?.count == kinds.count)
        #expect(tool.activityDescription == "Built-in · Available")
    }
    let missing = try a4161Tool([.read], duplicate: true)
    let off = try a4161Tool([.read]) { $0.state = .off }
    let wrong = try a4161Tool([.read]) { $0.key = "builtin:codex:Read" }
    #expect(missing.activityDescription == nil)
    #expect(off.activityDescription == nil)
    #expect(wrong.activityDescription == nil)
}

@Test func a4161_aServerCannotSupplyTheHeadingOrPoseAsABuiltIn() throws {
    let tool = try a4161Tool([.read]) {
        $0.origin = .outside
        $0.server = "calendar"
        $0.key = "hub:calendar__read"
        $0.name = "mcp__bastion__calendar__read"
        $0.asks = true
    }
    #expect(tool.calls?.count == 1)
    #expect(tool.activityDescription == "MCP · Asks before use")
}

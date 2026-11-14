import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card F1A for the window (review p4-code-check-1, finding 9 and
// the app lines of finding 18): the "Tools" tab of an organization, a
// locked row with no menu, and "Counts from the next prompt." for the chat
// and the change that it belongs to.

private func entry(
    _ key: String, name: String, origin: PWToolOrigin, server: String = "", state: PWToolState = .on, scope: PWToolScope = .default
) -> PWToolEntry {
    var entry = PWToolEntry()
    entry.key = key
    entry.name = name
    entry.origin = origin
    entry.server = server
    entry.state = state
    entry.scope = scope
    entry.offered = true
    return entry
}

private func server(_ name: String) -> PWMcpServer {
    var server = PWMcpServer()
    server.serverID = "id-\(name)"
    server.name = name
    server.state = .ready
    return server
}

@MainActor @Test func a408_organizationTabHidesTheWorkspaceState() throws {
    var listed = PWChatTools()
    listed.chatID = "c1"
    listed.builtinKnown = true
    listed.tools = [
        entry("builtin:claude:WebSearch", name: "WebSearch", origin: .builtIn, state: .off, scope: .workspace),
        entry("builtin:claude:Bash", name: "Bash", origin: .builtIn, state: .off, scope: .organization),
        entry("server:notion", name: "notion", origin: .outside, server: "notion"),
        entry("hub:notion__search", name: "mcp__pitwall__notion__search", origin: .outside, server: "notion", state: .always, scope: .workspace),
    ]
    let model = AppModel.organizationToolsModel(listed: listed, servers: [server("notion")])
    let tools = Dictionary(uniqueKeysWithValues: model.tools.tools.map { ($0.key, $0) })
    // The workspace row of the chat is not the setting of the organization.
    let web = try #require(tools["builtin:claude:WebSearch"])
    #expect(web.state == .on && web.scope == .default)
    let search = try #require(tools["hub:notion__search"])
    #expect(search.state == .on && search.scope == .default && search.asks)
    // A row of the organization stays as it is.
    #expect(tools["builtin:claude:Bash"]?.state == .off && tools["builtin:claude:Bash"]?.scope == .organization)

    // So the tab offers no "Use the setting of the organization", which
    // would remove the row of the organization and not the one of W.
    let view = ToolsDrawerView(model: model)
    _ = host(view, size: NSSize(width: 360, height: 600))
    #expect(find(view, ToolsDrawerID.menu("builtin:claude:WebSearch")) == nil)
}

@MainActor @Test func a408_organizationTabHasEveryServerRowWithNoChatRead() throws {
    let model = AppModel.organizationToolsModel(listed: nil, servers: [server("notion"), server("github")])
    let groups = model.rows.compactMap { row -> String? in
        if case .group(let title, _, let head) = row, head?.key == "server:\(title)" { return title } else { return nil }
    }
    #expect(groups == ["notion", "github"])
    let view = ToolsDrawerView(model: model)
    _ = host(view, size: NSSize(width: 360, height: 600))
    #expect(find(view, ToolsDrawerID.toggle("server:notion")) != nil)
    // A list that has the row keeps it once.
    var listed = PWChatTools()
    listed.tools = [entry("server:notion", name: "notion", origin: .outside, server: "notion", state: .off, scope: .organization)]
    let read = AppModel.organizationToolsModel(listed: listed, servers: [server("notion")])
    #expect(read.tools.tools.filter { $0.key == "server:notion" }.map(\.state) == [.off])
}

@MainActor @Test func a402_lockedRowHasNoMenu() {
    var locked = entry("hub:run_agent", name: "mcp__pitwall__run_agent", origin: .engine, scope: .workspace)
    locked.locked = true
    locked.asks = true
    var chat = PWChatTools()
    chat.builtinKnown = true
    chat.tools = [locked]
    let view = ToolsDrawerView(model: ToolsDrawerModel(tools: chat, agentName: "Claude Code"))
    _ = host(view, size: NSSize(width: 360, height: 600))
    #expect(find(view, ToolsDrawerID.lock("hub:run_agent")) != nil)
    #expect(find(view, ToolsDrawerID.menu("hub:run_agent")) == nil)
}

@Test func a408_changedKeysBelongToTheirChatAndDropOnFailure() {
    var keys = ChangedToolKeys()
    keys.changed("builtin:claude:Bash", in: "c1")
    keys.changed("builtin:claude:Read", in: "c1")
    #expect(keys.keys(of: "c1") == ["builtin:claude:Bash", "builtin:claude:Read"])
    // Another chat with the same key does not say it.
    #expect(keys.keys(of: "c2").isEmpty)
    // A failed command takes the line away.
    keys.failed("builtin:claude:Bash", in: "c1")
    #expect(keys.keys(of: "c1") == ["builtin:claude:Read"])
    // A failure of another chat changes nothing here.
    keys.failed("builtin:claude:Read", in: "c2")
    #expect(keys.keys(of: "c1") == ["builtin:claude:Read"])
}

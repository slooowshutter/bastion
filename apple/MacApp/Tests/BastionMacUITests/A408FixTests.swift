import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card F1A for the window (review p4-code-check-1, finding 9 and
// the app lines of finding 18): the "Tools" tab of an organization, a
// locked row with no menu, and "Counts from the next prompt." for the chat
// and the change that it belongs to.

private func entry(
    _ key: String, name: String, origin: BNToolOrigin, server: String = "", state: BNToolState = .on, scope: BNToolScope = .default
) -> BNToolEntry {
    var entry = BNToolEntry()
    entry.key = key
    entry.name = name
    entry.origin = origin
    entry.server = server
    entry.state = state
    entry.scope = scope
    entry.offered = true
    return entry
}

private func server(_ name: String) -> BNMcpServer {
    var server = BNMcpServer()
    server.serverID = "id-\(name)"
    server.name = name
    server.state = .ready
    return server
}

@MainActor @Test func a408_organizationTabHidesTheWorkspaceState() throws {
    var listed = BNChatTools()
    listed.chatID = "c1"
    listed.builtinKnown = true
    listed.tools = [
        entry("builtin:claude:WebSearch", name: "WebSearch", origin: .builtIn, state: .off, scope: .workspace),
        entry("builtin:claude:Bash", name: "Bash", origin: .builtIn, state: .off, scope: .organization),
        entry("server:notion", name: "notion", origin: .outside, server: "notion"),
        entry("hub:notion__search", name: "mcp__bastion__notion__search", origin: .outside, server: "notion", state: .always, scope: .workspace),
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
    var listed = BNChatTools()
    listed.tools = [entry("server:notion", name: "notion", origin: .outside, server: "notion", state: .off, scope: .organization)]
    let read = AppModel.organizationToolsModel(listed: listed, servers: [server("notion")])
    #expect(read.tools.tools.filter { $0.key == "server:notion" }.map(\.state) == [.off])
}

@MainActor @Test func a402_lockedRowHasNoMenu() {
    var locked = entry("hub:run_agent", name: "mcp__bastion__run_agent", origin: .engine, scope: .workspace)
    locked.locked = true
    locked.asks = true
    var chat = BNChatTools()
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

@MainActor private final class SeenActions {
    var actions: [ToolsDrawerAction] = []
}

/// Code check 3, item 6 (the gap left by check 1, finding 9): in the tab of
/// the organization, a row that the workspace of the read chat set shows no
/// state, and does not guess the one of the organization: no switch and no
/// selected item, a line that says why, and items that still set a state.
/// The old tab showed it as a switch that is on.
@MainActor @Test func a408_organizationTabShowsNoStateForAWorkspaceRow() throws {
    var listed = BNChatTools()
    listed.chatID = "c1"
    listed.builtinKnown = true
    listed.tools = [
        entry("builtin:claude:WebSearch", name: "WebSearch", origin: .builtIn, state: .off, scope: .workspace),
        entry("builtin:claude:Bash", name: "Bash", origin: .builtIn, state: .off, scope: .organization),
        entry("server:notion", name: "notion", origin: .outside, server: "notion", state: .off, scope: .workspace),
        entry("hub:notion__create_page", name: "mcp__bastion__notion__create_page", origin: .outside, server: "notion", scope: .workspace),
    ]
    let model = AppModel.organizationToolsModel(listed: listed, servers: [server("notion")])
    let workspaceRows = ["builtin:claude:WebSearch", "server:notion", "hub:notion__create_page"]
    #expect(model.unknownKeys == Set(workspaceRows))
    let view = ToolsDrawerView(model: model)
    let seen = SeenActions()
    view.onAction = { seen.actions.append($0) }
    _ = host(view, size: NSSize(width: 360, height: 600))
    // No state: no switch, and a pull-down that selects nothing.
    for key in workspaceRows {
        #expect(find(view, ToolsDrawerID.toggle(key)) == nil, "\(key)")
        #expect(find(view, ToolsDrawerID.menu(key)) == nil, "\(key)")
        let pull = try #require(find(view, ToolsDrawerID.choose(key)) as? NSPopUpButton)
        #expect(pull.pullsDown, "\(key)")
    }
    #expect((find(view, ToolsDrawerID.unknown("builtin:claude:WebSearch")) as? NSTextField)?.stringValue == ToolsDrawerID.unknownText)
    #expect(find(view, ToolsDrawerID.unknown("hub:notion__create_page")) != nil)
    // On and off; "Always" too for a tool that asks.
    #expect(choiceItems(menuOf(view, ToolsDrawerID.choose("builtin:claude:WebSearch"))).map(\.id) == [ToolsDrawerID.on, ToolsDrawerID.off])
    #expect(choiceItems(menuOf(view, ToolsDrawerID.choose("server:notion"))).map(\.id) == [ToolsDrawerID.on, ToolsDrawerID.off])
    #expect(
        choiceItems(menuOf(view, ToolsDrawerID.choose("hub:notion__create_page"))).map(\.id) == [
            ToolsDrawerID.askEachTime, ToolsDrawerID.always, ToolsDrawerID.off,
        ])
    // A row of the organization keeps its switch and its state.
    #expect((find(view, ToolsDrawerID.toggle("builtin:claude:Bash")) as? NSSwitch)?.state == .off)
    #expect(find(view, ToolsDrawerID.unknown("builtin:claude:Bash")) == nil)
    // Each item sets its state; the wiring sends it for the organization.
    #expect(pickItem(menuOf(view, ToolsDrawerID.choose("builtin:claude:WebSearch")), ToolsDrawerID.off))
    #expect(pickItem(menuOf(view, ToolsDrawerID.choose("hub:notion__create_page")), ToolsDrawerID.always))
    #expect(pickItem(menuOf(view, ToolsDrawerID.choose("server:notion")), ToolsDrawerID.on))
    #expect(
        seen.actions == [
            .set(key: "builtin:claude:WebSearch", state: .off),
            .set(key: "hub:notion__create_page", state: .always),
            .set(key: "server:notion", state: .on),
        ])
}

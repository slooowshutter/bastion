import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A402: the tools drawer of a chat
// (CONTRACTS-4.md 10.4, 11.1, 11.2). The rules are in the doc comments of
// `Tools/ToolsDrawerView.swift`. The fixture `chat-tools.json` is read from
// the resources folder directly, so the test needs no other card.

private func fixture(_ name: String) throws -> String {
    try String(contentsOf: repoRoot.appendingPathComponent("apple/MacApp/Sources/PitwallMacUI/Resources/Fixtures/\(name)"), encoding: .utf8)
}

private func fixtureTools() throws -> PWChatTools { try PWChatTools(jsonString: fixture("chat-tools.json")) }
private func fixtureServers() throws -> [PWMcpServer] { try PWHostSnapshot(jsonString: fixture("mcp-servers.json")).mcpServers }

private func entry(_ key: String, in tools: PWChatTools) -> PWToolEntry? { tools.tools.first { $0.key == key } }

@MainActor
private func drawer(_ model: ToolsDrawerModel) -> (ToolsDrawerView, NSWindow, Box) {
    let view = ToolsDrawerView(model: model)
    let box = Box()
    view.onAction = { box.actions.append($0) }
    let window = host(view, size: NSSize(width: 360, height: 1200))
    return (view, window, box)
}

@MainActor
private final class Box {
    var actions: [ToolsDrawerAction] = []
}

@MainActor @Test func a402_groupsInOrder() throws {
    let tools = try fixtureTools()
    let model = ToolsDrawerModel(tools: tools, agentName: "Claude Code", servers: try fixtureServers())
    #expect(model.meta == "Claude Code")
    let heads = model.rows.compactMap { row -> String? in
        switch row {
        case .group(let title, _, _): "group:\(title)"
        case .subHead(let server): "sub:\(server)"
        case .tool: nil
        }
    }
    #expect(heads == ["group:Built-in", "sub:github", "group:Pitwall", "group:notion", "group:files"])
    // Each entry once; the `server:` entries are in their group heads.
    let keys = model.rows.compactMap { row -> String? in
        switch row {
        case .group(_, _, let entry): entry?.key
        case .tool(let entry): entry.key
        case .subHead: nil
        }
    }
    #expect(keys.sorted() == tools.tools.map(\.key).sorted())
    #expect(ToolsDot.of(.ready) == .ok && ToolsDot.of(.connecting) == .warn && ToolsDot.of(.needsLogin) == .warn)
    #expect(ToolsDot.of(.failed) == .del && ToolsDot.of(.off) == .faint && ToolsDot.of(.unspecified) == .faint)

    // The views come from the top down in the same order.
    let (view, window, _) = drawer(model)
    let tops = ["Built-in", "Pitwall", "notion", "files"].compactMap { title in find(view, ToolsDrawerID.group(title)).map { topFrame($0, in: view).minY } }
    #expect(tops.count == 4 && tops == tops.sorted())
    let bash = try #require(find(view, ToolsDrawerID.row("builtin:claude:Bash")))
    let pitwall = try #require(find(view, ToolsDrawerID.group("Pitwall")))
    #expect(topFrame(bash, in: view).minY < topFrame(pitwall, in: view).minY)
    #expect(isShown(view, ToolsDrawerID.dot("notion")) && !isShown(view, ToolsDrawerID.dot("Pitwall")))
    _ = window
}

@MainActor @Test func a402_switchSendsWorkspaceScope() throws {
    let (view, window, box) = drawer(ToolsDrawerModel(tools: try fixtureTools(), agentName: "Claude Code"))
    #expect(press(view, ToolsDrawerID.toggle("builtin:claude:Bash")))
    #expect(press(view, ToolsDrawerID.toggle("builtin:claude:WebSearch")))
    #expect(press(view, ToolsDrawerID.toggle("server:notion")))
    #expect(
        box.actions == [
            .set(key: "builtin:claude:Bash", state: .off), .set(key: "builtin:claude:WebSearch", state: .on), .set(key: "server:notion", state: .off),
        ])
    // An `ALWAYS` row is on: its switch turns it off.
    #expect((find(view, ToolsDrawerID.toggle("hub:notion__search")) as? NSSwitch)?.state == .on)
    // A new model sends nothing.
    box.actions = []
    view.model = ToolsDrawerModel(tools: try fixtureTools(), agentName: "Claude Code")
    #expect(box.actions.isEmpty)
    _ = window
}

@MainActor @Test func a402_inheritOnlyForWorkspaceRows() throws {
    let tools = try fixtureTools()
    let (view, window, box) = drawer(ToolsDrawerModel(tools: tools, agentName: "Claude Code"))
    // WebSearch: `WORKSPACE`, does not ask: a menu with only "Use the setting of the organization".
    #expect(choiceItems(menuOf(view, ToolsDrawerID.menu("builtin:claude:WebSearch"))).map(\.id) == [ToolsDrawerID.inherit])
    // create_page: `WORKSPACE` and asks: all three.
    #expect(
        choiceItems(menuOf(view, ToolsDrawerID.menu("hub:notion__create_page"))).map(\.id) == [
            ToolsDrawerID.askEachTime, ToolsDrawerID.always, ToolsDrawerID.inherit,
        ])
    // Every row that is not `WORKSPACE` has no "inherit".
    for entry in tools.tools where entry.scope != .workspace {
        #expect(!choiceItems(menuOf(view, ToolsDrawerID.menu(entry.key))).map(\.id).contains(ToolsDrawerID.inherit), "\(entry.key)")
    }
    #expect(pickItem(menuOf(view, ToolsDrawerID.menu("builtin:claude:WebSearch")), ToolsDrawerID.inherit))
    #expect(box.actions == [.set(key: "builtin:claude:WebSearch", state: .inherit)])
    _ = window
}

@MainActor @Test func a402_lockedHasNoSwitch() throws {
    let (view, window, box) = drawer(ToolsDrawerModel(tools: try fixtureTools(), agentName: "Claude Code"))
    #expect(isShown(view, ToolsDrawerID.lock("hub:workspace_info")))
    #expect(find(view, ToolsDrawerID.toggle("hub:workspace_info")) == nil)
    #expect(find(view, ToolsDrawerID.lock("hub:run_agent")) == nil && isShown(view, ToolsDrawerID.toggle("hub:run_agent")))
    #expect(box.actions.isEmpty)
    _ = window
}

@MainActor @Test func a402_notOfferedShowsWhy() throws {
    let (view, window, _) = drawer(ToolsDrawerModel(tools: try fixtureTools(), agentName: "Claude Code"))
    #expect(text(view, ToolsDrawerID.why("hub:notion__move_pages")) == "Its input schema is too large.")
    #expect(text(view, ToolsDrawerID.why("hub:files__read_file")) == "The server is not connected.")
    #expect(close(textColor(view, ToolsDrawerID.why("hub:notion__move_pages")), Theme.Color.mute))
    // An offered row has no `why`.
    #expect(find(view, ToolsDrawerID.why("hub:notion__search")) == nil)
    // The description is one line of plain text, never a link.
    let description = try #require(find(view, ToolsDrawerID.description("hub:notion__search")) as? NSTextField)
    #expect(description.stringValue == "Search the pages of the workspace.")
    #expect(description.maximumNumberOfLines == 1 && !description.allowsEditingTextAttributes)
    #expect(find(view, ToolsDrawerID.description("builtin:claude:Bash")) == nil)
    _ = window

    // A tool left out of the hub has no key (CONTRACTS-4.md 10.4 rule 3):
    // its row shows its `why`, and no switch and no menu.
    var tools = try fixtureTools()
    var nameless = PWToolEntry()
    nameless.name = "read"
    nameless.origin = .outside
    nameless.server = "files"
    nameless.state = .on
    nameless.scope = .default
    nameless.locked = true
    nameless.why = "Its name clashes with another tool of this server."
    tools.tools.append(nameless)
    let (left, leftWindow, _) = drawer(ToolsDrawerModel(tools: tools, agentName: "Claude Code"))
    #expect(text(left, ToolsDrawerID.why("")) == "Its name clashes with another tool of this server.")
    #expect(find(left, ToolsDrawerID.toggle("")) == nil)
    #expect(find(left, ToolsDrawerID.menu("")) == nil)
    _ = leftWindow
}

@MainActor @Test func a402_alwaysMenuOnlyForAskingRows() throws {
    let tools = try fixtureTools()
    let (view, window, box) = drawer(ToolsDrawerModel(tools: tools, agentName: "Claude Code"))
    let runAgent = menuOf(view, ToolsDrawerID.menu("hub:run_agent"))
    #expect(choiceItems(runAgent).map(\.id) == [ToolsDrawerID.askEachTime, ToolsDrawerID.always])
    #expect((find(view, ToolsDrawerID.menu("hub:run_agent")) as? NSPopUpButton)?.selectedItem?.representedObject as? String == ToolsDrawerID.askEachTime)
    #expect((find(view, ToolsDrawerID.menu("hub:notion__search")) as? NSPopUpButton)?.selectedItem?.representedObject as? String == ToolsDrawerID.always)
    for key in ["builtin:claude:Bash", "hub:device_run", "hub:workspace_info", "server:notion"] {
        #expect(find(view, ToolsDrawerID.menu(key)) == nil, "\(key)")
    }
    #expect(pickItem(runAgent, ToolsDrawerID.always))
    #expect(pickItem(menuOf(view, ToolsDrawerID.menu("hub:notion__search")), ToolsDrawerID.askEachTime))
    #expect(box.actions == [.set(key: "hub:run_agent", state: .always), .set(key: "hub:notion__search", state: .on)])
    _ = window
}

@MainActor @Test func a402_nextPromptLineAfterChange() throws {
    var model = ToolsDrawerModel(tools: try fixtureTools(), agentName: "Claude Code")
    let (view, window, _) = drawer(model)
    #expect(findAll(view, prefix: "tools.nextPrompt.").filter { !$0.isHiddenOrHasHiddenAncestor }.isEmpty)
    model.changedKeys = ["builtin:claude:Bash", "hub:notion__get_users"]
    view.model = model
    view.layoutSubtreeIfNeeded()
    #expect(text(view, ToolsDrawerID.nextPrompt("builtin:claude:Bash")) == "Counts from the next prompt.")
    #expect(isShown(view, ToolsDrawerID.nextPrompt("builtin:claude:Bash")))
    // get_users is `OFF` (no `next_prompt`): refused at once, no line.
    #expect(!isShown(view, ToolsDrawerID.nextPrompt("hub:notion__get_users")))
    #expect(!isShown(view, ToolsDrawerID.nextPrompt("builtin:claude:Read")))
    _ = window
}

@MainActor @Test func a402_rowsMatchTheFixture() throws {
    let tools = try fixtureTools()
    let servers = try fixtureServers()
    let model = ToolsDrawerModel(tools: tools, agentName: "Claude Code", servers: servers)
    func e(_ key: String) -> PWToolEntry { entry(key, in: tools) ?? PWToolEntry() }
    let expected: [ToolsDrawerRow] = [
        .group(title: "Built-in", dot: nil, entry: nil),
        .tool(e("builtin:claude:Bash")), .tool(e("builtin:claude:Read")), .tool(e("builtin:claude:WebSearch")),
        .subHead("github"), .tool(e("builtin:claude:mcp__github__create_issue")),
        .group(title: "Pitwall", dot: nil, entry: nil),
        .tool(e("hub:workspace_info")), .tool(e("hub:run_agent")), .tool(e("hub:device_run")),
        .group(title: "notion", dot: .ok, entry: e("server:notion")),
        .tool(e("hub:notion__search")), .tool(e("hub:notion__create_page")), .tool(e("hub:notion__get_users")), .tool(e("hub:notion__move_pages")),
        .group(title: "files", dot: .del, entry: e("server:files")),
        .tool(e("hub:files__read_file")),
    ]
    #expect(model.rows == expected)
    // With no server list, a server group has the `faint` dot.
    #expect(ToolsDrawerModel(tools: tools, agentName: "Claude Code").rows.contains(.group(title: "notion", dot: .faint, entry: e("server:notion"))))

    let (view, window, _) = drawer(model)
    let shown = labels(view)
    for name in ["Built-in", "Bash", "github", "mcp__github__create_issue", "Pitwall", "mcp__pitwall__run_agent", "notion", "files"] {
        #expect(shown.contains(name), "\(name)")
    }
    #expect(!isShown(view, ToolsDrawerID.notReported) && !isShown(view, ToolsDrawerID.cut))
    var other = tools
    other.builtinKnown = false
    other.cut = true
    other.tools.removeAll { $0.origin == .builtIn || $0.origin == .agentMcp }
    view.model = ToolsDrawerModel(tools: other, agentName: "OpenCode")
    view.layoutSubtreeIfNeeded()
    #expect(text(view, ToolsDrawerID.notReported) == "The agent did not report its tools yet.")
    #expect(text(view, ToolsDrawerID.cut) == "Some tools are not shown: the list is too long.")
    #expect(isShown(view, ToolsDrawerID.group("Built-in")))
    _ = window
}

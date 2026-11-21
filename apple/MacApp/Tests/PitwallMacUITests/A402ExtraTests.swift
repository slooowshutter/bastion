import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A402: what the acceptance tests do not reach. They
// build their `ChatTools` in code, so they need no fixture.

private func tool(_ key: String, name: String, origin: PWToolOrigin, server: String = "", state: PWToolState = .on, scope: PWToolScope = .default) -> PWToolEntry {
    var entry = PWToolEntry()
    entry.key = key
    entry.name = name
    entry.origin = origin
    entry.server = server
    entry.state = state
    entry.scope = scope
    entry.offered = true
    entry.nextPrompt = true
    return entry
}

@MainActor
private func drawer(_ tools: [PWToolEntry], size: NSSize = NSSize(width: 360, height: 600)) -> (ToolsDrawerView, NSWindow) {
    var chat = PWChatTools()
    chat.builtinKnown = true
    chat.tools = tools
    let view = ToolsDrawerView(model: ToolsDrawerModel(tools: chat, agentName: "Claude Code"))
    return (view, host(view, size: size))
}

@Test func a402_extra_rowsGroupAgentServersInOrder() {
    var chat = PWChatTools()
    chat.builtinKnown = true
    chat.tools = [
        tool("builtin:claude:Bash", name: "Bash", origin: .builtIn),
        tool("builtin:claude:mcp__b__x", name: "mcp__b__x", origin: .agentMcp, server: "b"),
        tool("builtin:claude:mcp__a__y", name: "mcp__a__y", origin: .agentMcp, server: "a"),
        tool("builtin:claude:mcp__b__z", name: "mcp__b__z", origin: .agentMcp, server: "b"),
    ]
    let rows = ToolsDrawerModel(tools: chat, agentName: "Claude Code").rows
    let shape = rows.map { row -> String in
        switch row {
        case .group(let title, _, _): "g:\(title)"
        case .subHead(let server): "s:\(server)"
        case .tool(let entry): "t:\(entry.name)"
        }
    }
    #expect(shape == ["g:Built-in", "t:Bash", "s:b", "t:mcp__b__x", "t:mcp__b__z", "s:a", "t:mcp__a__y", "g:Pitwall"])
}

@Test func a402_extra_dotOfAnUnknownStateIsFaint() {
    #expect(ToolsDot.of(.UNRECOGNIZED(99)) == .faint)
}

@MainActor @Test func a402_extra_keylessRowsAreRowsWithoutControls() {
    var nameless = tool("", name: "read", origin: .outside, server: "files")
    nameless.locked = true
    nameless.offered = false
    nameless.why = "It has no name."
    var second = nameless
    second.name = "write"
    let (view, window) = drawer([tool("server:files", name: "files", origin: .outside, server: "files"), nameless, second])
    #expect(labels(view).contains("read") && labels(view).contains("write"))
    #expect(findAll(view, prefix: "tools.toggle.").map { $0.identifier?.rawValue } == ["tools.toggle.server:files"])
    #expect(findAll(view, prefix: "tools.menu.").isEmpty)
    _ = window
}

@MainActor @Test func a402_extra_descriptionIsOneLineOfPlainText() throws {
    var entry = tool("hub:x__a", name: "mcp__pitwall__x__a", origin: .outside, server: "x")
    entry.description_p = "See [the docs](https://example.com)\n**now**"
    let (view, window) = drawer([tool("server:x", name: "x", origin: .outside, server: "x"), entry])
    let label = try #require(find(view, ToolsDrawerID.description("hub:x__a")) as? NSTextField)
    #expect(label.stringValue == "See [the docs](https://example.com) **now**")
    #expect(label.attributedStringValue.attribute(.link, at: 0, effectiveRange: nil) == nil)
    #expect(label.lineBreakMode == .byTruncatingTail)
    _ = window
}

@MainActor @Test func a402_extra_serverHeadHasInheritWhenWorkspaceScoped() {
    let (view, window) = drawer([
        tool("server:x", name: "x", origin: .outside, server: "x", scope: .workspace),
        tool("server:y", name: "y", origin: .outside, server: "y", scope: .organization),
    ])
    #expect(choiceItems(menuOf(view, ToolsDrawerID.menu("server:x"))).map(\.id) == [ToolsDrawerID.inherit])
    #expect(find(view, ToolsDrawerID.menu("server:y")) == nil)
    _ = window
}

@MainActor @Test func a402_extra_switchShowsTheModelAfterAClick() throws {
    let (view, window) = drawer([tool("builtin:claude:Bash", name: "Bash", origin: .builtIn)])
    var sent: [ToolsDrawerAction] = []
    view.onAction = { sent.append($0) }
    #expect(press(view, ToolsDrawerID.toggle("builtin:claude:Bash")))
    #expect(sent == [.set(key: "builtin:claude:Bash", state: .off)])
    #expect((find(view, ToolsDrawerID.toggle("builtin:claude:Bash")) as? NSSwitch)?.state == .on)
    _ = window
}

@MainActor @Test func a402_extra_newModelKeepsTheScrollPlace() throws {
    let many = (0..<60).map { tool("builtin:claude:T\($0)", name: "T\($0)", origin: .builtIn) }
    let (view, window) = drawer(many, size: NSSize(width: 360, height: 300))
    let scroll = try #require(view.subviews.compactMap { $0 as? NSScrollView }.first)
    scroll.contentView.scroll(to: NSPoint(x: 0, y: 400))
    scroll.reflectScrolledClipView(scroll.contentView)
    var model = view.model
    model.changedKeys = ["builtin:claude:T0"]
    view.model = model
    #expect(scroll.contentView.bounds.origin.y == 400)
    _ = window
}

@MainActor @Test func a402_extra_noLabelIsCutWithoutAnEllipsis() {
    var long = tool("hub:x__a", name: "mcp__pitwall__x__a_very_long_tool_name_that_does_not_fit", origin: .outside, server: "x")
    long.description_p = String(repeating: "word ", count: 40)
    let (view, window) = drawer([tool("server:x", name: "x", origin: .outside, server: "x"), long])
    #expect(cutLabels(view).isEmpty)
    _ = window
}

@MainActor @Test func a402f_shortNameUnderItsGroup() throws {
    let names = [
        ("builtin:claude:Bash", "Bash", PWToolOrigin.builtIn, ""),
        ("builtin:claude:mcp__github__create_issue", "mcp__github__create_issue", .agentMcp, "github"),
        ("hub:workspace_info", "mcp__pitwall__workspace_info", .engine, ""),
        ("hub:run_agent", "mcp__pitwall__run_agent", .engine, ""),
        ("server:notion", "notion", .outside, "notion"),
        ("hub:notion__search", "mcp__pitwall__notion__search", .outside, "notion"),
    ]
    let (view, window) = drawer(names.map { tool($0.0, name: $0.1, origin: $0.2, server: $0.3) })
    let expected = ["Bash", "create_issue", "workspace_info", "run_agent", "search"]
    let shown = labels(view)
    for short in expected { #expect(shown.contains(short), "\(short)") }
    #expect(!shown.contains { $0.hasPrefix("mcp__") })
    // The full name stays as the tooltip and the accessibility label of the name label.
    let row = try #require(find(view, ToolsDrawerID.row("hub:notion__search")))
    let label = try #require(textFields(row).first { $0.stringValue == "search" })
    #expect(label.toolTip == "mcp__pitwall__notion__search")
    #expect(label.accessibilityLabel() == "mcp__pitwall__notion__search")
    #expect(row.identifier?.rawValue == "tools.row.hub:notion__search")
    _ = window
}

@MainActor @Test func a402f_pullDownShowsNoText() throws {
    let (view, window) = drawer([tool("builtin:claude:WebSearch", name: "WebSearch", origin: .builtIn, state: .off, scope: .workspace)])
    let button = try #require(find(view, ToolsDrawerID.menu("builtin:claude:WebSearch")) as? NSPopUpButton)
    #expect(button.pullsDown)
    let head = try #require(button.menu?.items.first)
    #expect(head.title.isEmpty && head.image != nil)
    #expect(button.title.isEmpty)
    _ = window
}

@MainActor private func textFields(_ root: NSView) -> [NSTextField] {
    (root as? NSTextField).map { [$0] } ?? [] + root.subviews.flatMap(textFields)
}

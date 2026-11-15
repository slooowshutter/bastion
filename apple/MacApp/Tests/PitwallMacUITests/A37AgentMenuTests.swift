import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A37: the agent menu of "+", the arrow that opens
// it, and the agent chip of the composer. The rules are in the doc comments
// of `Chat/AgentMenu.swift`, `ChatTabsView` ("The agent menu") and
// `ComposerView` ("The agent chip"). CONTRACTS-5.md 18.1.

private typealias Look = Theme.Chat

private let lines = [
    AgentMenuLine(id: "claude", name: "Claude Code"),
    AgentMenuLine(id: "codex", name: "Codex", note: "Codex is not logged in", isBlocked: true, buttons: [AgentLineButton(title: "Log in…", action: .logIn)]),
    AgentMenuLine(id: "opencode", name: "OpenCode", note: "OpenCode 1.19.2, not tested with Pitwall"),
    AgentMenuLine(
        id: "gemini", name: "Gemini CLI", note: "Gemini CLI is not installed on Home Mac", isBlocked: true,
        buttons: [AgentLineButton(title: "Open a terminal on Home Mac", action: .openTerminal), AgentLineButton(title: "Check again", action: .checkAgain)]),
]

@MainActor @Test func a37_theMenuOfPlusListsTheAgentsAndWhatBlocksThem() throws {
    // `performActionForItem` sends through `NSApp`, which is nil until some
    // test makes the application: without it no pick arrives (card A42).
    _ = NSApplication.shared
    let seen = Seen<AgentMenuAction>()
    let menu = AgentMenu.make(lines: lines) { seen.actions.append($0) }
    #expect(choiceItems(menu).map(\.id) == [
        AgentMenuID.line("claude"),
        AgentMenuID.line("codex"), AgentMenuID.note("codex"), AgentMenuID.button("codex", 0),
        AgentMenuID.line("opencode"), AgentMenuID.note("opencode"),
        AgentMenuID.line("gemini"), AgentMenuID.note("gemini"), AgentMenuID.button("gemini", 0), AgentMenuID.button("gemini", 1),
        AgentMenuID.manage,
    ])
    let items = Dictionary(uniqueKeysWithValues: choiceItems(menu).map { ($0.id, $0.item) })
    #expect(items[AgentMenuID.line("claude")]?.title == "Claude Code" && items[AgentMenuID.line("claude")]?.isEnabled == true)
    #expect(items[AgentMenuID.line("codex")]?.isEnabled == false, "a blocked line makes no chat")
    #expect(items[AgentMenuID.line("opencode")]?.isEnabled == true, "an untested version still makes a chat")
    let note = try #require(items[AgentMenuID.note("codex")])
    #expect(note.attributedTitle?.string == "Codex is not logged in" && !note.isEnabled && note.indentationLevel == 1)
    let noteColor = note.attributedTitle?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
    #expect(noteColor.map { close($0, Theme.Color.amber) } == true)
    let untested = items[AgentMenuID.note("opencode")]?.attributedTitle?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
    #expect(untested.map { close($0, Theme.Color.mute) } == true)
    #expect(items[AgentMenuID.button("codex", 0)]?.title == "Log in…" && items[AgentMenuID.button("codex", 0)]?.indentationLevel == 1)
    #expect(items[AgentMenuID.manage]?.title == "Manage agents…")
    #expect(menu.items.contains { $0.isSeparatorItem })
    #expect(menu.items.last?.representedObject as? String == AgentMenuID.manage)

    // A pick sends an action and changes nothing.
    #expect(pickItem(menu, AgentMenuID.line("claude")))
    #expect(!pickItem(menu, AgentMenuID.line("codex")))
    #expect(pickItem(menu, AgentMenuID.button("codex", 0)))
    #expect(pickItem(menu, AgentMenuID.button("gemini", 1)))
    #expect(pickItem(menu, AgentMenuID.manage))
    #expect(seen.actions == [.newChat(agentID: "claude"), .line(agentID: "codex", .logIn), .line(agentID: "gemini", .checkAgain), .manageAgents])

    // The answers of `check_agent` come while the menu is open.
    var fresh = lines
    fresh[1] = AgentMenuLine(id: "codex", name: "Codex")
    AgentMenu.update(menu, lines: fresh)
    #expect(!choiceItems(menu).map(\.id).contains(AgentMenuID.note("codex")))
    #expect(pickItem(menu, AgentMenuID.line("codex")) && seen.actions.last == .newChat(agentID: "codex"))
}

@MainActor @Test func a37_theArrowAfterPlusOpensTheAgentMenu() throws {
    let tabs = ChatTabsView(tabs: [ChatTab(id: "c1", title: "Tie-break rule", dot: .idle)], selectedID: "c1")
    let seen = Seen<ChatTabsAction>()
    tabs.onAction = { seen.actions.append($0) }
    let plain = tabs.fittingWidth
    tabs.showsAgentMenu = false
    #expect(find(tabs, ChatTabsID.agentMenu) == nil || !isShown(tabs, ChatTabsID.agentMenu))
    #expect(tabs.agentMenuAnchor == nil)
    tabs.showsAgentMenu = true
    #expect(abs(tabs.fittingWidth - plain - Look.tabAgentArrowWidth) <= 0.5)
    let window = host(tabs, size: NSSize(width: tabs.fittingWidth, height: Look.tabHeight))
    _ = window

    let add = topFrame(try #require(find(tabs, ChatTabsID.add)), in: tabs)
    let arrow = topFrame(try #require(find(tabs, ChatTabsID.agentMenu)), in: tabs)
    #expect(abs(arrow.minX - add.maxX) <= 0.5 && abs(arrow.width - Look.tabAgentArrowWidth) <= 0.5 && abs(arrow.height - Look.tabAddButton) <= 0.5)
    #expect(abs(arrow.midY - add.midY) <= 0.5 && abs(arrow.maxX - tabs.fittingWidth) <= 0.5)
    #expect(find(tabs, ChatTabsID.agentMenu)?.toolTip == "New chat with another agent")
    #expect(tabs.agentMenuAnchor === find(tabs, ChatTabsID.agentMenu))
    #expect(press(tabs, ChatTabsID.agentMenu) && seen.actions == [.agentMenu])
    #expect(press(tabs, ChatTabsID.add) && seen.actions.last == .new, "a click on + itself still makes a chat")

    // Narrow: + and the arrow stay at the right edge.
    tabs.frame = NSRect(x: 0, y: 0, width: 120, height: Look.tabHeight)
    tabs.layoutSubtreeIfNeeded()
    let narrowArrow = topFrame(try #require(find(tabs, ChatTabsID.agentMenu)), in: tabs)
    let narrowAdd = topFrame(try #require(find(tabs, ChatTabsID.add)), in: tabs)
    #expect(abs(narrowArrow.maxX - 120) <= 0.5 && abs(narrowAdd.maxX - narrowArrow.minX) <= 0.5)
    #expect(strays(tabs).isEmpty, "\(strays(tabs))")

    tabs.frame = NSRect(x: 0, y: 0, width: tabs.fittingWidth, height: Look.tabHeight)
    let (page, size) = blackPage(tabs, size: NSSize(width: tabs.fittingWidth, height: Look.tabHeight), inset: 8)
    let png = try shoot(page, size: size, as: "a37-tabs.png")
    let ink = try #require(inkBounds(of: png))
    #expect(ink.maxX > 8 + arrow.minX + 2, "the chevron of the arrow is drawn")
}

@MainActor @Test func a37_theAgentChipOfAChat() throws {
    var model = ComposerModel()
    model.modelID = "opus"
    model.agentName = "OpenCode"
    model.hostName = "Home Mac"
    let composer = ComposerView(model: model)
    let width = Theme.Metric.referenceSize.width
    let window = host(composer, size: NSSize(width: width, height: composer.preferredHeight))
    _ = window

    let chip = try #require(find(composer, ComposerID.agent))
    #expect(!(chip is NSControl), "the chip is a label: the agent of a chat never changes")
    #expect(text(composer, ComposerID.agentName) == "OpenCode" && textColor(composer, ComposerID.agentName) == Theme.Color.soft)
    #expect(find(composer, ComposerID.agentName)?.toolTip == "OpenCode")
    let chipFrame = topFrame(chip, in: composer)
    let box = topFrame(try #require(find(composer, ComposerID.box)), in: composer)
    let modelPill = topFrame(try #require(find(composer, ComposerID.model)), in: composer)
    #expect(abs(chipFrame.minX - box.minX - Look.controlRowPaddingX) <= 0.5, "the first control of the row")
    #expect(abs(modelPill.minX - chipFrame.maxX - Look.controlGap) <= 0.5 && abs(chipFrame.height - Look.pillHeight) <= 0.5 && abs(chipFrame.midY - modelPill.midY) <= 0.5)
    #expect(cutLabels(composer).isEmpty && strays(composer).isEmpty, "\(cutLabels(composer)) \(strays(composer))")

    let page = TopDownView()
    page.wantsLayer = true
    page.layer?.backgroundColor = Theme.Color.bg.cgColor
    page.addSubview(composer)
    let png = try shoot(page, size: NSSize(width: width, height: composer.preferredHeight), as: "a37-chip.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: chipFrame.minX + 3, y: chipFrame.midY)), Theme.Color.raised), "the chip is on `raised`")

    // A long name is cut, and the chip is never wider than its limit.
    model.agentName = "A very long name of an agent that the owner added himself"
    composer.model = model
    composer.layoutSubtreeIfNeeded()
    let long = topFrame(try #require(find(composer, ComposerID.agent)), in: composer)
    #expect(long.width <= Look.agentChipMaxWidth + 2 * Look.pillPaddingX + 0.5 && isCut(composer, ComposerID.agentName))

    // With no name: no chip, and the model picker is first again.
    model.agentName = ""
    composer.model = model
    composer.layoutSubtreeIfNeeded()
    #expect(find(composer, ComposerID.agent) == nil || !isShown(composer, ComposerID.agent))
}

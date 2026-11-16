import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

@MainActor @Test func a37_aMenuOfZeroLinesHasOnlyTheSeparatorAndManageAgents() {
    // A pick goes through `NSApp`: nil until the application is made (card A42).
    _ = NSApplication.shared
    let seen = Seen<AgentMenuAction>()
    let menu = AgentMenu.make(lines: []) { seen.actions.append($0) }
    #expect(menu.items.count == 2)
    #expect(menu.items.first?.isSeparatorItem == true)
    #expect(menu.items.last?.title == "Manage agents…")
    #expect(pickItem(menu, AgentMenuID.manage) && seen.actions == [.manageAgents])
}

@MainActor @Test func a37_updateKeepsTheSameOnAction() {
    // A pick goes through `NSApp`: nil until the application is made (card A42).
    _ = NSApplication.shared
    let seen = Seen<AgentMenuAction>()
    let menu = AgentMenu.make(lines: []) { seen.actions.append($0) }
    AgentMenu.update(menu, lines: [AgentMenuLine(id: "claude", name: "Claude Code")])
    #expect(choiceItems(menu).map(\.id) == [AgentMenuID.line("claude"), AgentMenuID.manage])
    #expect(pickItem(menu, AgentMenuID.line("claude")))
    #expect(seen.actions == [.newChat(agentID: "claude")])
    AgentMenu.update(menu, lines: [])
    #expect(menu.items.count == 2, "update replaces every item")
    #expect(pickItem(menu, AgentMenuID.manage) && seen.actions.last == .manageAgents)
}

@MainActor @Test func a37_aChipWithOneCharacterIsNotNarrowerThanItsPadding() throws {
    var model = ComposerModel()
    model.agentName = "X"
    let composer = ComposerView(model: model)
    let window = host(composer, size: NSSize(width: Theme.Metric.referenceSize.width, height: composer.preferredHeight))
    _ = window
    let chip = topFrame(try #require(find(composer, ComposerID.agent)), in: composer)
    #expect(chip.width >= 2 * Theme.Chat.pillPaddingX)
    #expect(cutLabels(composer).isEmpty)
}

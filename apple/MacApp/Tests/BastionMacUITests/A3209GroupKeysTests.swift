import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor
private func a3209B(_ window: NSWindow, _ flags: NSEvent.ModifierFlags = [.option, .command]) throws -> NSEvent {
    try #require(
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "∫", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11))
}

@MainActor @Test func a3209_toolsSidebarAndTerminalsCanHideAtOnceWithoutClosingPanels() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = scene.dock
    let original = dock.placement
    let saved = dock.model
    let tools = try scene.groupID(holding: "changes")
    let shell = try scene.groupID(holding: "term:t-tests")
    let terminal = try #require(dock.panel("term:t-tests")?.view)
    let chat = try scene.groupID(holding: "chat:chat-tie-rule")
    let key = try a3209B(scene.window)
    var saves = 0
    dock.onChange = { _ in saves += 1 }
    #expect(scene.window.performKeyEquivalent(with: key))
    #expect(dock.placement.rect(of: tools) == nil)
    #expect(dock.placement.rect(of: shell)?.height == dock.rootRect.height)
    let list = scene.controller.palette.commands()
    let term = try #require(list.first { $0.id == "view.terminal" })
    term.run()
    #expect(terminal.window == nil)
    let side = try #require(list.first { $0.id == "view.workspaces" })
    side.run()
    #expect(dock.placement.rect(of: chat) == dock.rootRect && dock.placement.sashes.isEmpty)
    #expect(!dock.toggleGroup(holding: "chat:chat-tie-rule"))
    let review = try #require(list.first { $0.id == "view.tools" })
    #expect(review.keys == ["⌥", "⌘", "B"])
    review.run()
    term.run()
    side.run()
    #expect(dock.placement == original && dock.model == saved && saves == 0)
    #expect(terminal.window === scene.window && dock.panel("term:t-tests")?.view === terminal)
    #expect(SettingsModel(style: scene.style).shortcuts.contains { $0.keys == review.keys && $0.title.contains("tools") })
}

@MainActor @Test func a3209_maximizeActivationAndLayoutResetRevealTheRequestedGroup() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = scene.dock
    let tools = try scene.groupID(holding: "changes")
    let chat = try scene.groupID(holding: "chat:chat-tie-rule")
    let key = try a3209B(scene.window)
    dock.change { $0.maximize(chat) }
    let maximized = dock.model
    #expect(scene.controller.toolsKey(key))
    #expect(dock.groupView(tools) != nil && dock.model == maximized)
    #expect(scene.controller.toolsKey(key))
    #expect(dock.placement.rect(of: chat) == dock.rootRect && dock.model == maximized)
    dock.change { $0.restore() }
    dock.change { $0.activate("files") }
    #expect(dock.groupView(tools) != nil && dock.model.group(tools)?.active == "files")
    let front = try #require(dock.groupView(tools))
    #expect(scene.window.makeFirstResponder(front))
    #expect(!scene.controller.root.hasSheet && !scene.controller.palette.isOpen)
    #expect(scene.controller.toolsKey(key))
    #expect(dock.groupView(tools) == nil)
    dock.reset()
    #expect(dock.groupView(tools) != nil && dock.model == dock.standard)
    for modifier: NSEvent.ModifierFlags in [.shift, .control, .function] {
        #expect(try !scene.controller.toolsKey(a3209B(scene.window, [.option, .command, modifier])))
    }
    scene.controller.openPalette(animated: false)
    #expect(!scene.controller.toolsKey(key))
    scene.controller.palette.close()
}

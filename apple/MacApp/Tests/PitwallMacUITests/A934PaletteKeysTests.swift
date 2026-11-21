import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A934: ⌃G and ⇧⌘O on the command bar, and its memory across
// runs ("Recently used", "Recently opened"). The defaults are a suite of
// their own, never the user's.

/// A suite of the test's own; `a934Remove` takes it away again, with its file.
private func a934Defaults(_ name: String) -> UserDefaults {
    let suite = "pitwall.a934.\(name)"
    UserDefaults().removePersistentDomain(forName: suite)
    return UserDefaults(suiteName: suite) ?? .standard
}

private func a934Remove(_ names: String...) {
    for name in names { UserDefaults().removePersistentDomain(forName: "pitwall.a934.\(name)") }
}

@MainActor
private func key(_ window: NSWindow, _ characters: String, code: UInt16, flags: NSEvent.ModifierFlags) throws -> NSEvent {
    try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
}

@MainActor @Test func a934_controlGOpensTheBarOnALineAndShiftCommandOOnASymbol() throws {
    let scene = try A905Scene(theme: "graphite")
    defer {
        if scene.controller.palette.isOpen { scene.controller.palette.close() }
        scene.finish()
    }
    let palette = scene.controller.palette
    #expect(scene.window.performKeyEquivalent(with: try key(scene.window, "g", code: 5, flags: .control)))
    #expect(palette.isOpen && palette.text == ":")
    #expect(scene.window.performKeyEquivalent(with: try key(scene.window, "O", code: 31, flags: [.command, .shift])))
    #expect(palette.text == "@")
    palette.close()
    // ⌘G alone is not the bar's key.
    #expect(!palette.keyEquivalent(try key(scene.window, "g", code: 5, flags: .command)))
}

@MainActor @Test func a934_theGoMenuHasBothItemsWithTheirKeys() throws {
    let items = try #require(PaletteMenu.make().submenu?.items)
    let line = try #require(items.first { $0.title == "Go to Line…" })
    #expect(line.keyEquivalent == "g" && line.keyEquivalentModifierMask == .control)
    let symbol = try #require(items.first { $0.title == "Go to Symbol in File…" })
    #expect(symbol.keyEquivalent == "o" && symbol.keyEquivalentModifierMask == [.command, .shift])
}

@MainActor @Test func a934_theBarsRowsShowTheKeys() throws {
    let scene = try A905Scene(theme: "graphite")
    defer {
        if scene.controller.palette.isOpen { scene.controller.palette.close() }
        scene.finish()
    }
    try #require(scene.controller.review).openFile(Fixture.reviewFile, line: nil)
    let palette = scene.controller.palette
    palette.open(">", animated: false)
    #expect(palette.items.first { $0.key == "go.line" }?.keys == ["⌃", "G"])
    #expect(palette.items.first { $0.key == "go.symbol" }?.keys == ["⇧", "⌘", "O"])
}

@MainActor @Test func a934_aCommandUsedIsRememberedByANewController() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let defaults = a934Defaults("commands")
    defer { a934Remove("commands") }
    let first = PaletteController(owner: scene.controller, style: scene.controller.palette.style, defaults: defaults)
    for id in ["a", "b", "c", "d", "e", "f", "g", "chat.new"] { first.remember(id) }
    #expect(first.recentCommands == ["chat.new", "g", "f", "e", "d", "c"])
    let second = PaletteController(owner: scene.controller, style: scene.controller.palette.style, defaults: defaults)
    #expect(second.recentCommands == ["chat.new", "g", "f", "e", "d", "c"])
    second.open(">", animated: false)
    defer { second.close() }
    #expect(second.items.first?.label == "Chat: New chat" && second.items.first?.group == "Recently used")
}

@MainActor @Test func a934_filesOpenedStayUnderRecentlyOpenedOfTheirWorkspace() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let defaults = a934Defaults("files")
    defer { a934Remove("files", "other") }
    let first = PaletteController(owner: scene.controller, style: scene.controller.palette.style, defaults: defaults)
    try #require(scene.controller.review).openFile(Fixture.reviewFile, line: nil)
    first.fileShown(Fixture.reviewFile)
    let second = PaletteController(owner: scene.controller, style: scene.controller.palette.style, defaults: defaults)
    #expect(second.recentFiles.values.first == [Fixture.reviewFile])
    second.open("", animated: false)
    defer { second.close() }
    #expect(second.items.first?.group == "Recently opened")
    // Another workspace's list is its own.
    let other = PaletteController(owner: scene.controller, style: scene.controller.palette.style, defaults: a934Defaults("other"))
    #expect(other.recentFiles.isEmpty)
}

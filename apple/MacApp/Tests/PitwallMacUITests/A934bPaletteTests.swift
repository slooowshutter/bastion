import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A934b: ⌃G stays with a terminal, the memory stays out of
// the person's settings, and "Recently opened" has a limit.

private func ctrlG(_ window: NSWindow) throws -> NSEvent {
    try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .control, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "g", charactersIgnoringModifiers: "g", isARepeat: false, keyCode: 5))
}

@MainActor @Test func a934b_controlGGoesToATerminalAndOpensTheBarElsewhere() throws {
    let scene = try A905Scene(theme: "graphite")
    defer {
        if scene.controller.palette.isOpen { scene.controller.palette.close() }
        scene.finish()
    }
    let palette = scene.controller.palette
    let root = scene.controller.root
    let holder = PaletteMenu.make()
    let item = try #require(holder.submenu?.items.first { $0.title == "Go to Line…" })
    let validator = try #require(item.target as? NSMenuItemValidation)

    let terminal = SwiftTermSurface(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
    root.addSubview(terminal)
    #expect(scene.window.makeFirstResponder(terminal))
    #expect(!palette.keyEquivalent(try ctrlG(scene.window)))
    #expect(!palette.isOpen)
    #expect(!validator.validateMenuItem(item))
    terminal.removeFromSuperview()

    // A text view stands for the chat's composer.
    let composer = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
    root.addSubview(composer)
    #expect(scene.window.makeFirstResponder(composer))
    #expect(!PaletteController.terminalHasKeyboard(scene.window))
    #expect(palette.keyEquivalent(try ctrlG(scene.window)))
    #expect(palette.isOpen && palette.text == ":")
    palette.close()
    composer.removeFromSuperview()
    #expect(validator.validateMenuItem(item))
    withExtendedLifetime(holder) {}
}

@MainActor @Test func a934b_aRunOutsideTheAppWritesNothingToTheSettings() throws {
    let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences")
    func ours() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("pitwall.palette") || $0.hasPrefix("pitwall.a934") })
    }
    let before = try ours()
    let standardBefore = UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix("pitwall.palette") }
    #expect(PaletteController.appDefaults() == nil)
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let palette = PaletteController(owner: scene.controller, style: scene.controller.palette.style)
    palette.remember("chat.new")
    try #require(scene.controller.review).openFile(Fixture.reviewFile, line: nil)
    palette.fileShown(Fixture.reviewFile)
    #expect(palette.recentCommands == ["chat.new"])
    #expect(UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix("pitwall.palette") } == standardBefore)
    #expect(try ours() == before)
}

@MainActor @Test func a934b_recentlyOpenedKeepsTenFilesOfTwentyWorkspaces() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let palette = PaletteController(owner: scene.controller, style: scene.controller.palette.style, defaults: nil)
    let review = try #require(scene.controller.review)
    let id = PaletteController.recentKey(try #require(review.key))
    for number in 1...30 { palette.fileShown("f\(number).ts") }
    #expect(palette.recentFiles[id] == (21...30).reversed().map { "f\($0).ts" })

    // 25 workspaces: the 20 newest stay (a workspace is its key; the others are made by hand).
    for number in 1...25 { palette.recordShown("f.ts", workspace: "host/w\(number)") }
    #expect(palette.recentFiles.count == 20)
    #expect(palette.recentFiles["host/w25"] != nil && palette.recentFiles["host/w6"] != nil && palette.recentFiles["host/w5"] == nil)
}

@MainActor @Test func a934b_aFileTheWorkspaceNoLongerHasLeavesTheList() throws {
    let scene = try A905Scene(theme: "graphite")
    defer {
        if scene.controller.palette.isOpen { scene.controller.palette.close() }
        scene.finish()
    }
    let palette = scene.controller.palette
    let review = try #require(scene.controller.review)
    let id = PaletteController.recentKey(try #require(review.key))
    palette.recentFiles[id] = ["gone/nothing.ts", Fixture.reviewFile]
    palette.open("", animated: false)
    #expect(palette.recentFiles[id] == [Fixture.reviewFile])
}

import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor
private func a3164F1(in window: NSWindow, flags: NSEvent.ModifierFlags = .function) throws -> NSEvent {
    try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\u{F704}", charactersIgnoringModifiers: "\u{F704}", isARepeat: false, keyCode: 122))
}

@MainActor @Test
func a3164_f1OpensCommandsOnlyInItsOwnDockWithoutModifiersOrSheets() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer {
        palette.close()
        scene.finish()
    }
    let f1 = try a3164F1(in: scene.window)
    #expect(scene.window.performKeyEquivalent(with: f1))
    #expect(palette.isOpen && palette.text == ">")
    #expect((scene.window.firstResponder as? NSTextView)?.delegate === palette.card?.field)
    palette.close()
    for modifier: NSEvent.ModifierFlags in [.shift, .command, .option, .control] {
        #expect(try !palette.keyEquivalent(a3164F1(in: scene.window, flags: [.function, modifier])))
    }
    let other = NSWindow(contentRect: scene.window.frame, styleMask: .titled, backing: .buffered, defer: false)
    #expect(try !palette.keyEquivalent(a3164F1(in: other)))
    #expect(!palette.isOpen)
    scene.root.addSubview(NSView(frame: scene.root.bounds))
    #expect(!scene.window.performKeyEquivalent(with: f1))
    #expect(!palette.isOpen)
}

@MainActor @Test
func a3164_aTerminalKeepsF1() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let surface = SwiftTermSurface(frame: CGRect(x: 0, y: DockMetrics.titleBar, width: 540, height: 300))
    scene.root.addSubview(surface)
    let input = try #require(surface.subviews.first { $0.acceptsFirstResponder })
    #expect(scene.window.makeFirstResponder(input))
    #expect(PaletteController.terminalHasKeyboard(scene.window))
    #expect(try !scene.controller.palette.keyEquivalent(a3164F1(in: scene.window)))
    #expect(!scene.controller.palette.isOpen && scene.window.firstResponder === input)
}

@MainActor @Test
func a3164_commandsOpenShortcutsAndRunTheExistingAccountUsageActionOnce() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer {
        palette.close()
        scene.finish()
    }
    var destinations: [SettingsPageID] = []
    palette.openSettingsPage = { page, _ in destinations.append(page) }
    palette.open(">keyboard shortcuts", animated: false)
    let shortcuts = try #require(palette.items.firstIndex { $0.label == "Preferences: Keyboard shortcuts" })
    palette.run(shortcuts)
    #expect(destinations == [.shortcuts] && !palette.isOpen)

    var opens = 0
    scene.controller.paletteActions.usage = .init(run: { opens += 1 })
    palette.open(">show the usage of each account", animated: false)
    let usage = try #require(palette.items.firstIndex { $0.label == "Usage: Show the usage of each account" })
    #expect(palette.items[usage].keys == ["⇧", "⌘", "U"])
    #expect(palette.items.filter { $0.key == "usage.open" }.count == 1)
    palette.run(usage)
    #expect(opens == 1 && !palette.isOpen)
    scene.controller.paletteActions.usage = nil
    palette.open(">usage", animated: false)
    #expect(!palette.items.contains { $0.key == "usage.open" })
}

@MainActor @Test
func a3164_settingsUseTheMenusAndFindActualDockAndEditorGestures() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let menu = NSMenu()
    menu.addItem(PaletteMenu.make())
    let toggle = NSMenuItem(title: "Toggle Terminal", action: nil, keyEquivalent: "j")
    menu.addItem(toggle)
    let settings = SettingsModel(style: scene.style, groups: [[.shortcuts]])
    settings.appMenu = { menu }
    let keys = Dictionary(uniqueKeysWithValues: settings.shortcuts.map { ($0.title, $0.keys) })
    #expect(keys["Go to file"] == ["⌘", "P"])
    #expect(keys["Show all commands"] == ["⇧", "⌘", "P"])
    #expect(keys["Open the command picker"] == ["F1"])
    #expect(keys["Go Back"] == ["⌃", "-"])
    #expect(keys["Show the terminal or return to chat"] == ["⌘", "J"])
    #expect(keys["Open a definition"] == ["⌘", "Click"])
    #expect(keys["Close a tab"] == nil)
    toggle.keyEquivalentModifierMask = [.option, .command]
    #expect(settings.shortcuts.first { $0.menuTitle == "Toggle Terminal" }?.keys == ["⌥", "⌘", "J"])
    settings.query = "F1"
    #expect(settings.results?.first?.rows.map(\.label) == ["Open the command picker"])
}

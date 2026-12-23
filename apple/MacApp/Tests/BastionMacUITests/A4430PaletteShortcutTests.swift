import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4430Window(chat: ChatSettings, menu: @escaping @MainActor () -> NSMenu?) throws -> DockWindowController {
    _ = NSApplication.shared
    let style = StyleModel(defaults: MemoryDefaults())
    let owner = try Fixture.dockWindow(style: style)
    let palette = PaletteController(owner: owner, style: style, defaults: MemoryDefaults())
    owner.palette = palette
    let model = SettingsModel(style: style, groups: [[.chatPage(settings: chat), .shortcuts]])
    model.appMenu = menu
    palette.pageModel = model
    owner.root.layoutSubtreeIfNeeded()
    return owner
}

@MainActor @Test func a4430_shortcutResultsShowAndSpeakOnlyAssignedKeysFromOneMenuSnapshot() throws {
    _ = NSApplication.shared
    let menu = NSMenu()
    let toggle = menu.addItem(withTitle: "Toggle Terminal", action: nil, keyEquivalent: "j")
    toggle.keyEquivalentModifierMask = [.option, .command]
    menu.addItem(withTitle: "Settings…", action: nil, keyEquivalent: ",")
    menu.addItem(withTitle: "Unassigned Example", action: nil, keyEquivalent: "")
    menu.addItem(withTitle: "Hidden Example", action: nil, keyEquivalent: "k").isHidden = true
    var reads = 0
    let owner = try a4430Window(chat: ChatSettings(defaults: MemoryDefaults())) {
        reads += 1
        return menu
    }
    let palette = owner.palette
    defer { palette.close(); owner.close() }
    var opened: [String] = []
    palette.openSettingsPage = { page, row in opened.append("\(page.rawValue) \(row)") }
    palette.open(">", animated: false)
    #expect(palette.items.filter { $0.label == "Preferences: Open settings" }.map(\.key) == ["prefs.open"])
    #expect(!palette.items.contains { $0.label == "Preferences: Unassigned Example" || $0.label == "Preferences: Hidden Example" })
    #expect(palette.items.first { $0.key == "set:chat.times" }?.keys.isEmpty == true)
    palette.setText(">Toggle Terminal")
    let label = "Preferences: Show the terminal or return to chat"
    #expect(palette.items.first { $0.label == label }?.keys == ["⌥", "⌘", "J"])
    palette.setText(">" + label)
    let card = try #require(palette.card)
    let selected = try #require(card.list.accessibilitySelectedChildren()?.first as? NSAccessibilityElement)
    #expect(selected.accessibilityLabel() == label + ", ⌥⌘J")
    #expect(card.field.accessibilityValueDescription() == selected.accessibilityLabel())
    #expect(reads == 1)
    let gear = try #require(palette.items.first?.gear)
    gear()
    #expect(!palette.isOpen && opened == ["shortcuts shortcuts.Show the terminal or return to chat"])
    toggle.keyEquivalentModifierMask = [.command]
    palette.open(">" + label, animated: false)
    #expect(palette.items.first?.keys == ["⌘", "J"] && reads == 2)
}

@MainActor @Test func a4430_reopeningReadsTheCurrentSendAndNewlineKeysFromThisWindow() throws {
    let chat = ChatSettings(defaults: MemoryDefaults())
    let owner = try a4430Window(chat: chat) { nil }
    let palette = owner.palette
    defer { palette.close(); owner.close() }
    func keys(_ title: String) -> [String]? {
        palette.items.first { $0.key == "set:shortcuts." + title }?.keys
    }
    palette.open(">message", animated: false)
    #expect(keys("Send a message") == ["Return"])
    #expect(keys("A new line in a message") == ["⇧", "Return"])
    palette.close()
    try #require(chat.set(ChatSetting.send, to: "cmd"))
    palette.open(">message", animated: false)
    #expect(keys("Send a message") == ["⌘", "Return"])
    #expect(keys("A new line in a message") == ["Return"])
    palette.setText(">F1")
    #expect(keys("Open the command picker") == ["F1"])
    #expect(owner.window?.isVisible == false)
}

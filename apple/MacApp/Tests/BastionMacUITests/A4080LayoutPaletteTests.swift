import AppKit
import Combine
import Testing
@testable import BastionMacUI

@MainActor private func a4080Window(_ store: AppearanceSettings) throws -> DockWindowController {
    _ = NSApplication.shared
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    owner.root.layoutSubtreeIfNeeded()
    owner.palette.settingsGroups = [[.appearance(settings: store)]]
    return owner
}

@MainActor @Test func a4080_theLayoutPickerCommitsOnlyOnAnExplicitChoiceAndKeepsTheSettingsLink() throws {
    let defaults = MemoryDefaults()
    let store = AppearanceSettings(defaults: defaults)
    let owner = try a4080Window(store)
    let palette = owner.palette
    defer { palette.close(); owner.close() }
    let key = AppearanceSettings.Key.layout.defaultsKey
    var changes = 0
    let observer = NotificationCenter.default.publisher(for: AppearanceSettings.layoutDidChange, object: store)
        .sink { _ in changes += 1 }
    defer { observer.cancel() }
    var opened = ""
    palette.openSettingsPage = { page, row in opened = page.rawValue + "/" + row }
    palette.open(">Appearance: Layout", animated: false)
    let rows = palette.items.filter { $0.key == "set:appearance.layout" }
    try #require(rows.count == 1 && palette.items.first?.key == rows.first?.key)
    let row = try #require(rows.first)
    #expect(row.aside == .text("Classic"))
    let card = try #require(palette.card)
    let selected = try #require(card.list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
    #expect(selected.accessibilityLabel() == "Appearance: Layout, Classic")
    let editor = try #require(card.field.currentEditor() as? NSTextView)
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    #expect(palette.items.map(\.label) == AppearanceRow.layouts.map(\.label))
    #expect(palette.items.map(\.detail) == AppearanceRow.layouts.map(\.note))
    #expect(palette.items.filter(\.checked).map(\.key) == ["classic"])
    editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
    #expect(palette.selected == 1 && store.layout == .classic && changes == 0)
    palette.hover(0)
    palette.hover(1)
    #expect(store.layout == .classic && defaults.object(forKey: key) == nil)
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    #expect(!palette.isOpen && changes == 1 && opened.isEmpty)
    #expect(store.layout == .notion && defaults.string(forKey: key) == "notion")
    #expect(palette.shownToast == "Appearance: Layout, Notion" && palette.recentCommands.first == row.key)

    palette.open(">Appearance: Layout", animated: false)
    #expect(palette.items.first?.aside == .text("Notion"))
    palette.runSelected()
    #expect(palette.items.filter(\.checked).map(\.key) == ["notion"])
    palette.setText("Classic")
    #expect(palette.items.map(\.key) == ["classic"] && store.layout == .notion)
    palette.back()
    #expect(changes == 1 && store.layout == .notion)
    let gear = try #require(palette.items.first { $0.key == row.key }?.gear)
    gear()
    #expect(!palette.isOpen && opened == "appearance/appearance.layout" && changes == 1)
}

@MainActor @Test func a4080_aRetainedLayoutChoiceCannotOutliveDismissalRestoreOrAReplacedStore() throws {
    let store = AppearanceSettings(defaults: MemoryDefaults())
    let owner = try a4080Window(store)
    let palette = owner.palette
    defer { palette.close(); owner.close() }
    @MainActor func notion() throws -> PaletteItem {
        palette.open(">Appearance: Layout", animated: false)
        palette.runSelected()
        return try #require(palette.items.first { $0.key == "notion" })
    }

    let dismissed = try notion()
    palette.close()
    dismissed.run()
    #expect(!palette.isOpen && store.layout == .classic)
    let stale = try notion()
    store.layout = .notion
    store.layout = .classic
    stale.run()
    #expect(palette.isOpen && store.layout == .classic)
    palette.close()
    let restored = try notion()
    store.restore()
    restored.run()
    #expect(palette.isOpen && store.layout == .classic)
    palette.close()
    let old = try notion()
    let other = AppearanceSettings(defaults: MemoryDefaults())
    palette.settingsGroups = [[.appearance(settings: other)]]
    old.run()
    #expect(!store.isChanged && !other.isChanged && palette.isOpen)
    #expect(palette.recentCommands.isEmpty && palette.shownToast == nil)
}

import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func choose50(_ palette: PaletteController, _ key: String) throws {
    palette.open(">", animated: false)
    let choices = palette.items.indices.filter { palette.items[$0].key == "set:" + key }
    try #require(choices.count == 1)
    let index = try #require(choices.first)
    try #require(palette.items[index].gear != nil)
    palette.run(index)
}

@MainActor @Test func a3850_chatPreviewBelongsToTheCurrentPickerAndNeverWritesTemporaryDefaults() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let defaults = MemoryDefaults()
    let store = AppearanceSettings(defaults: defaults)
    let key = AppearanceSettings.Key.chatSize.defaultsKey
    palette.settingsGroups = [[.appearance(settings: store)]]
    try choose50(palette, "appearance.chatSize")
    let original = store.savedChatSize
    let editor = try #require(palette.card?.field.currentEditor() as? NSTextView)
    editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
    let preview = palette.items[palette.selected]
    #expect(store.chatSize != original && AppearanceSettings.text(of: store.chatSize) == preview.key)
    #expect(defaults.object(forKey: key) == nil && !store.isChanged)
    palette.setText("unmatched-choice")
    #expect(palette.items.isEmpty && store.chatSize == original)
    palette.setText("")
    palette.move(1)
    palette.back()
    #expect(store.chatSize == original && defaults.object(forKey: key) == nil)
    preview.run()
    #expect(defaults.object(forKey: key) == nil)
    palette.close()
    try choose50(palette, "appearance.chatSize")
    palette.move(1)
    let stale = palette.items[palette.selected]
    store.chatSize = 13
    stale.run()
    #expect(store.chatSize == 13 && defaults.string(forKey: key) == "13")
    palette.close()
    try choose50(palette, "appearance.chatSize")
    palette.move(1)
    let chosen = palette.items[palette.selected].key
    palette.runSelected()
    #expect(!palette.isOpen && defaults.string(forKey: key) == chosen)
    #expect(store.palettePreview.id == nil)
}

@MainActor @Test func a3850_editorSizeFollowsFocusAndRestoreInvalidatesThePicker() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    palette.settingsGroups = [[.editor]]
    let store = EditorSettings(defaults: MemoryDefaults())
    let model = SettingsModel(style: palette.style, groups: palette.settingsGroups)
    model.editorSettings = store
    palette.pageModel = model
    try choose50(palette, EditorSetting.size.id)
    let original = store.look
    palette.move(1)
    let stale = palette.items[palette.selected]
    #expect(store.look.size != original.size && !store.isChanged)
    store.restore()
    #expect(store.look == original)
    stale.run()
    #expect(!store.isChanged)
    palette.close()
    try choose50(palette, EditorSetting.wrap.id)
    #expect(!palette.isOpen && store.wrap != original.wrap)
    try choose50(palette, EditorSetting.size.id)
    palette.move(-1)
    let next = palette.items[palette.selected].key
    palette.runSelected()
    #expect(store.value(of: .size) == next)
    #expect(store.palettePreview.id == nil && palette.recentCommands.first == "set:editor.size")
}

@MainActor @Test func a3850_terminalCursorCanPreviewButOnlyACommittedSizeChangesTheGrid() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let store = TerminalSettings(defaults: MemoryDefaults())
    palette.settingsGroups = [[.terminalPage(settings: store)]]
    let cursor = store.cursor, size = store.fontSize, height = store.lineHeight
    try choose50(palette, "terminal.cursor")
    palette.move(1)
    #expect(store.cursor != cursor && !store.isChanged)
    palette.close()
    #expect(store.cursor == cursor)
    try choose50(palette, "terminal.size")
    palette.move(1)
    #expect(store.fontSize == size && store.lineHeight == height && !store.isChanged)
    palette.runSelected()
    #expect(store.fontSize != size && store.isChanged)
    try choose50(palette, "terminal.cursor")
    palette.move(1)
    let wanted = store.cursor
    palette.runSelected()
    #expect(store.cursor == wanted && store.palettePreview.id == nil)
    var destination = ""
    palette.openSettingsPage = { _, row in destination = row }
    palette.open(">", animated: false)
    let row = try #require(palette.items.first { $0.key == "set:terminal.blink" })
    #expect(row.aside == .toggle(store.blinks))
    let open = try #require(row.gear)
    open()
    #expect(destination == "terminal.blink" && !palette.isOpen)
}

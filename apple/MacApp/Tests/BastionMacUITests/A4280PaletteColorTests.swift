import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4280Open(_ palette: PaletteController, _ field: ThemeField) throws -> PaletteItem {
    let row = try #require(ThemeRow.all.first { $0.field == field })
    palette.open(">" + row.label, animated: false)
    let command = try #require(palette.items.first { $0.key == "set:" + row.id })
    command.run()
    try #require(palette.items.contains { $0.checked })
    return command
}

@MainActor @Test(arguments: [ThemeField.preset, .codePreset])
func a4280_noMatchesRestoreTheSavedLookAndClearingTheFilterResumesPreview(_ field: ThemeField) throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let defaults = try #require(UserDefaults(suiteName: scene.suite))
    let saved = scene.style.settings
    let bytes = defaults.data(forKey: StyleModel.defaultsKey)
    let command = try a4280Open(palette, field)
    let owner = try #require(scene.style.previewID)
    let choice = field == .preset ? "Cursor" : "const green"
    palette.setText(choice)
    let stale = try #require(palette.items.first)
    let preview = scene.style.settings
    #expect(preview != saved && palette.settings.value(of: field) == stale.key)

    palette.setText("No matching color")
    #expect(palette.items.isEmpty && scene.style.settings == saved)
    #expect(Theme.style == scene.style.tokens && scene.style.previewID == owner)
    #expect(stale.contentAvailable?() == false)
    stale.focus?()
    stale.run()
    command.run()
    #expect(palette.isOpen && palette.items.isEmpty && scene.style.settings == saved)
    #expect(scene.style.previewID == owner && palette.recentCommands.isEmpty)
    #expect(defaults.data(forKey: StyleModel.defaultsKey) == bytes)

    palette.setText("")
    let first = try #require(palette.items.first)
    #expect(palette.settings.value(of: field) == first.key)
    let checked = try #require(palette.items.first { $0.checked })
    #expect(checked.key == (field == .preset ? saved.themeID : saved.codePreset))
    palette.setText(choice)
    #expect(scene.style.settings == preview && scene.style.previewID == owner)
    stale.run()
    #expect(palette.isOpen && palette.recentCommands.isEmpty)
    #expect(defaults.data(forKey: StyleModel.defaultsKey) == bytes)
    let fresh = try #require(palette.items.first)
    palette.close()
    fresh.focus?()
    fresh.run()
    command.run()
    #expect(!palette.isOpen && scene.style.previewID == nil && scene.style.settings == saved)
    #expect(defaults.data(forKey: StyleModel.defaultsKey) == bytes && palette.recentCommands.isEmpty)
}

@MainActor @Test func a4280_stalePickerCannotClearAnotherWindowsPreviewOrReplaceItsSelection() throws {
    let scene = try A905Scene(theme: "graphite")
    let first = scene.controller.palette
    let other = try Fixture.dockWindow(style: scene.style)
    let second = other.palette
    defer { first.close(); second.close(); scene.finish() }
    let defaults = try #require(UserDefaults(suiteName: scene.suite))
    let saved = scene.style.settings
    let command = try a4280Open(first, .preset)
    first.setText("Cursor")
    let stale = try #require(first.items.first)
    _ = try a4280Open(second, .codePreset)
    second.setText("const green")
    let owner = try #require(scene.style.previewID)
    let preview = scene.style.settings
    #expect(preview.themeID == saved.themeID && preview.codePreset != saved.codePreset)
    stale.focus?()
    stale.run()
    first.setText("No matching color")
    first.setText("")
    first.runSelected()
    command.run()
    #expect(scene.style.settings == preview && scene.style.previewID == owner)
    #expect(first.recentCommands.isEmpty && StyleModel(defaults: defaults).settings == saved)

    second.runSelected()
    #expect(!second.isOpen && scene.style.previewID == nil)
    stale.focus?()
    stale.run()
    first.setText("Cursor")
    first.runSelected()
    first.close()
    #expect(scene.style.settings == preview && StyleModel(defaults: defaults).settings == preview)
    #expect(first.recentCommands.isEmpty)
    #expect(!scene.window.isVisible && other.window?.isVisible == false)
}

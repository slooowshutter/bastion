import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a3523Open(_ palette: PaletteController, _ field: ThemeField) throws {
    let row = try #require(ThemeRow.all.first { $0.field == field })
    palette.open(">" + row.label, animated: false)
    let index = try #require(palette.items.firstIndex { $0.key == "set:" + row.id })
    palette.run(index)
    palette.owner?.root.layoutSubtreeIfNeeded()
    let selected = try #require(palette.items.first { $0.checked })
    #expect(palette.items[palette.selected].key == selected.key)
}

@MainActor @Test func a3523_themeHighlightDrawsOverridesWithoutSavingOrSwitchingLayout() throws {
    let previous = AppearanceSettings.current
    let appearance = MemoryDefaults()
    AppearanceSettings.current = AppearanceSettings(defaults: appearance)
    defer { AppearanceSettings.current = previous }
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let defaults = try #require(UserDefaults(suiteName: scene.suite))
    scene.style.setCustom(ThemeCustom(depth: 0), for: "notion")
    let saved = scene.style.settings
    let bytes = defaults.data(forKey: StyleModel.defaultsKey)

    try a3523Open(palette, .preset)
    let notion = try #require(palette.items.firstIndex { $0.key == "notion" })
    palette.move(notion - palette.selected)
    #expect(scene.style.settings.themeID == "notion" && Theme.style == scene.style.tokens)
    #expect(scene.style.settings.look.depth == 0)
    #expect(appearance.object(forKey: AppearanceSettings.Key.layout.defaultsKey) == nil)
    #expect(defaults.data(forKey: StyleModel.defaultsKey) == bytes)
    #expect(StyleModel(defaults: defaults).settings == saved)
    palette.back()
    #expect(scene.style.settings == saved && palette.text == ">")
    #expect(defaults.data(forKey: StyleModel.defaultsKey) == bytes && palette.recentCommands.isEmpty)

    try a3523Open(palette, .preset)
    palette.hover(notion)
    palette.runSelected()
    #expect(AppearanceSettings.current.layout == .notion)
    #expect(StyleModel(defaults: defaults).settings.themeID == "notion")
}

@MainActor @Test func a3523_codePreviewFollowsKeyboardAndVoiceOverAndOnlySavesOnReturn() throws {
    let scene = try A905Scene(theme: "cursor")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let defaults = try #require(UserDefaults(suiteName: scene.suite))
    let custom = RGB(red: 12, green: 24, blue: 36)
    scene.style.setCodeColor(custom, for: .keywords)
    let base = scene.style.settings
    var announced: [String] = []
    palette.announceConfirmation = { text, _ in announced.append(text) }
    try a3523Open(palette, .codePreset)
    let card = try #require(palette.card)
    let editor = try #require(card.field.currentEditor() as? NSTextView)
    let rows = try #require(card.list.accessibilityRows() as? [NSAccessibilityElement])
    let original = palette.selected
    let alternative = try #require(rows.last)
    card.list.setAccessibilitySelectedRows([alternative])
    #expect(scene.style.settings.codePreset == palette.items[palette.selected].key)
    #expect(scene.style.settings.codePreset != base.codePreset)
    #expect(Theme.style.code == scene.style.tokens.code && Theme.style.code[CodeRole.keywords] == custom)
    #expect(palette.items[original].checked && !palette.items[palette.selected].checked)
    editor.doCommand(by: #selector(NSResponder.moveUp(_:)))
    let picked = palette.items[palette.selected]
    #expect(scene.style.settings.codePreset == picked.key && announced.isEmpty)
    #expect(StyleModel(defaults: defaults).settings == base)
    #expect(!alternative.accessibilityPerformPress())
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    var expected = base
    expected.codePreset = picked.key
    #expect(!palette.isOpen && announced == ["Theme: Code colors, " + picked.label])
    #expect(scene.style.settings == expected && StyleModel(defaults: defaults).settings == expected)
}

@MainActor @Test func a3523_cancelReopenGearAndWindowCloseDiscardCodePreviews() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let base = scene.style.settings
    var gear: String?
    palette.openSettingsPage = { page, id in if page == .theme { gear = id } }

    try a3523Open(palette, .codePreset)
    palette.move(1)
    let editor = try #require(palette.card?.field.currentEditor() as? NSTextView)
    editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    #expect(!palette.isOpen && scene.style.settings == base)
    try a3523Open(palette, .codePreset)
    palette.move(1)
    let stale = palette.items[palette.selected]
    palette.open(">code colors", animated: false)
    #expect(scene.style.settings == base)
    let index = try #require(palette.items.firstIndex { $0.key == "set:appearance.syntax" })
    let open = try #require(palette.items[index].gear)
    palette.run(index)
    palette.move(1)
    open()
    #expect(!palette.isOpen && gear == "appearance.syntax" && scene.style.settings == base)
    stale.focus?()
    stale.run()
    #expect(scene.style.settings == base && palette.recentCommands.isEmpty)
    try a3523Open(palette, .codePreset)
    palette.move(1)
    scene.window.close()
    #expect(!palette.isOpen && scene.style.settings == base)
}

@MainActor @Test func a3523_aNewWindowTakesOverAndThePreviousPickerCannotChangeItsChoice() throws {
    let scene = try A905Scene(theme: "graphite")
    let first = scene.controller.palette
    let other = try Fixture.dockWindow(style: scene.style)
    let second = other.palette
    defer { first.close(); second.close(); scene.finish() }
    let defaults = try #require(UserDefaults(suiteName: scene.suite))
    let base = scene.style.settings
    try a3523Open(first, .preset)
    first.move(1)
    let stale = try #require(first.card?.list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
    try a3523Open(second, .codePreset)
    second.move(1)
    let expected = scene.style.settings
    #expect(expected.themeID == base.themeID && expected.codePreset != base.codePreset)
    #expect(!stale.accessibilityPerformPress())
    first.move(1)
    first.runSelected()
    first.close()
    #expect(scene.style.settings == expected && StyleModel(defaults: defaults).settings == base)
    let list = try #require(second.card?.list)
    let rect = try #require(list.rect(ofRow: second.selected))
    let window = try #require(other.window)
    try A905Pointer(window: window).click(at: CGPoint(x: rect.midX, y: rect.midY), in: list)
    #expect(!second.isOpen && StyleModel(defaults: defaults).settings == expected)
}

@MainActor @Test func a3523_settingsChangesSupersedePreviewsEvenWhenPickingTheSameValue() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let defaults = try #require(UserDefaults(suiteName: scene.suite))
    let settings = SettingsModel(style: scene.style)
    let base = scene.style.settings
    try a3523Open(palette, .codePreset)
    palette.move(1)
    settings.set(.code(.keywords), to: "#102030")
    let changed = scene.style.settings
    #expect(changed.codePreset == base.codePreset && changed.codeColors[.keywords]?.hex == "#102030")
    palette.runSelected()
    palette.close()
    #expect(scene.style.settings == changed && StyleModel(defaults: defaults).settings == changed)

    try a3523Open(palette, .preset)
    palette.move(1)
    settings.set(.preset, to: base.themeID)
    palette.runSelected()
    #expect(scene.style.settings == changed && palette.recentCommands.isEmpty)
    try a3523Open(palette, .codePreset)
    palette.move(1)
    let explicit = scene.style.settings
    settings.set(.codePreset, to: explicit.codePreset)
    palette.move(1)
    palette.close()
    #expect(scene.style.settings == explicit && StyleModel(defaults: defaults).settings == explicit)
}

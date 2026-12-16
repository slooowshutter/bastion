import AppKit
import BastionKit
import Combine
import Testing
@testable import BastionMacUI

@MainActor private func a4405Window(_ groups: [[SettingsPage]]) throws -> DockWindowController {
    _ = NSApplication.shared
    let style = StyleModel(defaults: MemoryDefaults())
    let owner = try Fixture.dockWindow(style: style)
    owner.palette = PaletteController(owner: owner, style: style, defaults: MemoryDefaults())
    owner.palette.settingsGroups = groups
    owner.palette.announceConfirmation = { _, _ in }
    owner.root.layoutSubtreeIfNeeded()
    let window = try #require(owner.window)
    try #require(!window.isVisible && !window.isKeyWindow)
    return owner
}

@MainActor @discardableResult private func a4405Pick(_ key: String, in palette: PaletteController, previews: Bool) throws -> NSTextView {
    palette.open(">", animated: false)
    let row = try #require(palette.items.first { $0.key == "set:" + key })
    row.run()
    let field = try #require(palette.card?.field)
    let prompt = try #require(field.placeholderAttributedString?.string)
    try #require(!palette.step.isRoot && !palette.items.isEmpty)
    #expect(field.accessibilityLabel() == row.label)
    if previews {
        #expect(prompt.contains("arrow keys") && prompt.contains("preview") && prompt.contains("Return saves"))
        #expect(field.accessibilityHelp() == prompt)
    } else {
        #expect(!prompt.contains("preview") && field.accessibilityHelp()?.contains("preview") != true)
    }
    return try #require(field.currentEditor() as? NSTextView)
}

@MainActor @Test func a4405_arrowsChangeTheMountedBarAndOnlyReturnSavesOnce() throws {
    let store = StatusBarSettings(defaults: MemoryDefaults())
    let key = StatusBarSettings.styleKey
    let owner = try a4405Window([[.statusBarPage(settings: store)]])
    let palette = owner.palette
    defer { palette.close(); owner.close() }
    StatusBarPresenter.present(StatusBarSample(items: Fixture.statusBarItems { _ in }, settings: store), on: owner)
    owner.root.layoutSubtreeIfNeeded()
    let bar = try #require(owner.root.statusBar)
    let saved = store.style
    var writes = 0
    let watch = store.objectWillChange.sink { writes += 1 }
    defer { watch.cancel() }

    let editor = try a4405Pick(key, in: palette, previews: true)
    let field = try #require(palette.card?.field)
    #expect(field.placeholderAttributedString?.string.contains("Style") == true)
    editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
    let stale = palette.items[palette.selected]
    #expect(bar.look.style.id == stale.key && stale.key != saved && store.style == saved)
    editor.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
    #expect(palette.step.isRoot && bar.look.style.id == saved && field.accessibilityHelp()?.contains("preview") != true)
    stale.run()
    #expect(writes == 0 && !store.isChanged)

    let escape = try a4405Pick(key, in: palette, previews: true)
    escape.doCommand(by: #selector(NSResponder.moveUp(_:)))
    #expect(bar.look.style.id != saved && store.style == saved)
    escape.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    #expect(!palette.isOpen && bar.look.style.id == saved && writes == 0)

    let confirm = try a4405Pick(key, in: palette, previews: true)
    confirm.doCommand(by: #selector(NSResponder.moveDown(_:)))
    let choice = palette.items[palette.selected]
    confirm.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    choice.run()
    #expect(!palette.isOpen && writes == 1 && store.defaults.string(forKey: key) == choice.key)
    #expect(bar.look.style.id == choice.key && owner.window?.isVisible == false)
    store.show = false
    try a4405Pick(key, in: palette, previews: false)
    #expect(owner.root.statusBar == nil)
}

@MainActor @Test func a4405_theFieldOffersPreviewOnlyForSettingsWithALiveOverride() throws {
    let store = AppearanceSettings(defaults: MemoryDefaults())
    let terminal = TerminalSettings(defaults: MemoryDefaults())
    let owner = try a4405Window([[.appearance(settings: store), .editor, .terminalPage(settings: terminal)]])
    let palette = owner.palette
    defer { palette.close(); owner.close() }
    let model = SettingsModel(style: palette.style, groups: palette.settingsGroups)
    model.editorSettings = EditorSettings(defaults: MemoryDefaults())
    palette.pageModel = model
    for key in ["theme.preset", "appearance.syntax", "appearance.chatSize", EditorSetting.size.id, "terminal.cursor"] {
        try a4405Pick(key, in: palette, previews: true)
    }
    for key in ["terminal.size", EditorSetting.tabSize.id, "appearance.motion", "appearance.layout", "theme.depth"] {
        try a4405Pick(key, in: palette, previews: false)
    }
    #expect(!store.isChanged && !terminal.isChanged && owner.window?.isKeyWindow == false)
}

@MainActor @Test func a4405_replacingThePageReleasesTheOldPreviewAndRejectsItsRetainedChoice() throws {
    let old = AppearanceSettings(defaults: MemoryDefaults())
    let new = AppearanceSettings(defaults: MemoryDefaults())
    let owner = try a4405Window([[.appearance(settings: old)]])
    let palette = owner.palette
    defer { palette.close(); owner.close() }
    let key = "appearance.chatSize"
    let editor = try a4405Pick(key, in: palette, previews: true)
    editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
    let stale = palette.items[palette.selected]
    #expect(old.chatSize != old.savedChatSize && !old.isChanged)
    palette.settingsGroups = [[.appearance(settings: new)]]
    #expect(old.palettePreview.id == nil && old.chatSize == old.savedChatSize && palette.step.isRoot)

    let replacement = try a4405Pick(key, in: palette, previews: true)
    replacement.doCommand(by: #selector(NSResponder.moveUp(_:)))
    let chosen = new.chatSize
    stale.focus?()
    stale.run()
    #expect(palette.isOpen && new.chatSize == chosen && !old.isChanged)
    replacement.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    stale.run()
    #expect(!old.isChanged && new.savedChatSize == chosen && new.isChanged)
}

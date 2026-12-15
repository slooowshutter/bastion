import AppKit
import Testing
@testable import BastionMacUI

@MainActor private func motion4257(_ palette: PaletteController) throws -> PaletteItem {
    palette.open(">reduce", animated: false)
    let rows = palette.items.filter { $0.key == "set:appearance.motion" }
    try #require(rows.count == 1)
    return try #require(rows.first)
}

@MainActor @Test func a4257_motionFollowsOnlyTheCommittedChoiceAndAnnouncesIt() throws {
    let original = AppearanceSettings.current
    let reduces = Motion.systemReduces
    defer { AppearanceSettings.current = original; Motion.systemReduces = reduces }
    let defaults = MemoryDefaults()
    let store = AppearanceSettings(defaults: defaults)
    AppearanceSettings.current = store
    Motion.systemReduces = { true }
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    try #require(!scene.window.isVisible && !scene.window.isKeyWindow)
    palette.settingsGroups = [[.appearance(settings: store)]]
    palette.openSettingsPage = { _, _ in Issue.record("Choosing motion opened Settings.") }
    var messages: [String] = []
    palette.announceConfirmation = { text, _ in messages.append(text) }
    let key = AppearanceSettings.Key.motion.defaultsKey
    let row = try motion4257(palette)
    #expect(row.aside == .text("System") && !Motion.moves)
    row.run()
    try #require(palette.items.map(\.label) == ["System", "Less", "Full"])
    #expect(palette.items.filter(\.checked).map(\.key) == ["system"])
    palette.move(-1)
    #expect(palette.items[palette.selected].key == "full")
    #expect(!Motion.moves && store.motion == .system && defaults.object(forKey: key) == nil)
    #expect(messages.isEmpty && store.palettePreview.value == nil)
    palette.runSelected()
    #expect(!palette.isOpen && Motion.moves && store.motion == .full)
    #expect(defaults.string(forKey: key) == "full" && palette.recentCommands.first == row.key)
    #expect(messages == [row.label + ", Full"] && palette.shownToast == messages.first)
    let updated = try motion4257(palette)
    #expect(updated.aside == .text("Full"))
    updated.run()
    let checked = try #require(palette.items.first { $0.checked })
    #expect(checked.key == "full" && palette.items[palette.selected].checked)
    palette.setText("less")
    #expect(palette.items.map(\.key) == ["less"] && Motion.moves)
    palette.runSelected()
    #expect(store.motion == .less && !Motion.moves)
    try motion4257(palette).run()
    palette.setText("system")
    palette.runSelected()
    #expect(store.motion == .system && !Motion.moves)
    Motion.systemReduces = { false }
    #expect(Motion.moves)
    #expect(!scene.window.isVisible && !scene.window.isKeyWindow)
}

@MainActor @Test func a4257_backDismissalAndAnOutsideChangeRetireChoicesAndTheGearKeepsItsDestination() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    try #require(!scene.window.isVisible && !scene.window.isKeyWindow)
    let store = AppearanceSettings(defaults: MemoryDefaults())
    palette.settingsGroups = [[.appearance(settings: store)]]
    var destination = ""
    palette.openSettingsPage = { page, row in destination = page.rawValue + "/" + row }
    let row = try motion4257(palette)
    row.run()
    let previous = try #require(palette.items.first { $0.key == "less" })
    palette.back()
    previous.run()
    #expect(!store.isChanged && palette.isOpen)
    try motion4257(palette).run()
    let dismissed = try #require(palette.items.first { $0.key == "full" })
    palette.close()
    dismissed.run()
    #expect(!store.isChanged)
    try motion4257(palette).run()
    let stale = try #require(palette.items.first { $0.key == "less" })
    store.motion = .full
    stale.run()
    #expect(store.motion == .full && !palette.recentCommands.contains(row.key))
    palette.close()
    let current = try motion4257(palette)
    let gear = try #require(current.gear)
    gear()
    #expect(destination == "appearance/appearance.motion" && !palette.isOpen && store.motion == .full)
    #expect(!scene.window.isVisible && !scene.window.isKeyWindow)
}

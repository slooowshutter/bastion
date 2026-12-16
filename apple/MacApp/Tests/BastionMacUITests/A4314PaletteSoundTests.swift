import AppKit
import Combine
import Testing
@testable import BastionMacUI

private let a4314Title = "Notifications: Change sound…"

@MainActor private func a4314Window(_ settings: NotificationSettings) throws -> DockWindowController {
    _ = NSApplication.shared
    let style = StyleModel(defaults: MemoryDefaults())
    let owner = try Fixture.dockWindow(style: style)
    owner.palette = PaletteController(owner: owner, style: style, defaults: MemoryDefaults())
    owner.palette.settingsGroups = [[.notifications(settings: settings)]]
    owner.root.layoutSubtreeIfNeeded()
    return owner
}

@MainActor @Test func a4314_arrowsAreSilentAndReturnConfirmsTheRegisteredSoundOnce() throws {
    let defaults = MemoryDefaults()
    let store = NotificationSettings(defaults: defaults)
    let owner = try a4314Window(store)
    let palette = owner.palette
    defer { palette.close(); owner.close() }
    var messages = [String](), changes = 0
    palette.announceConfirmation = { text, _ in messages.append(text) }
    let watch = NotificationCenter.default.publisher(for: NotificationSettings.didChange, object: store).sink { _ in changes += 1 }
    defer { watch.cancel() }
    let choices = NotificationRow.sounds
    let saved = try #require(choices.first { $0.value == store.sound.rawValue })
    palette.open(">" + a4314Title, animated: false)
    let command = try #require(palette.items.first)
    #expect(command.label == a4314Title && command.aside == .text(saved.label))
    let card = try #require(palette.card)
    let row = try #require(card.list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
    #expect(row.accessibilityLabel() == "\(a4314Title), \(saved.label)")
    let editor = try #require(card.field.currentEditor() as? NSTextView)
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    #expect(palette.items.map(\.label) == choices.map(\.label))
    #expect(palette.items.filter(\.checked).map(\.key) == [saved.value])
    editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
    let choice = try #require(choices.first { $0.value == NotificationSound.ping.rawValue })
    try #require(palette.items.indices.contains(palette.selected))
    #expect(palette.items[palette.selected].key == choice.value)
    #expect(!store.isChanged && changes == 0 && messages.isEmpty)
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    #expect(!palette.isOpen && changes == 1 && store.sound == .ping)
    #expect(messages == ["\(a4314Title), \(choice.label)"] && palette.shownToast == messages.first)
    #expect(palette.recentCommands.first == command.key)
    for key in NotificationSettings.Key.allCases where key != .sound {
        #expect(defaults.object(forKey: key.defaultsKey) == nil)
    }
    for review in NotificationSettings.Review.allCases {
        #expect(defaults.object(forKey: review.defaultsKey) == nil)
    }
    #expect(owner.window?.isVisible == false && owner.window?.isKeyWindow == false)
}

@MainActor @Test func a4314_theOriginalRowAndBothGearsStillGoStraightToTheSameSetting() throws {
    let store = NotificationSettings(defaults: MemoryDefaults())
    let owner = try a4314Window(store)
    let palette = owner.palette
    defer { palette.close(); owner.close() }
    var opened = [String]()
    palette.openSettingsPage = { page, row in opened.append("\(page.rawValue)/\(row)") }
    for useGear in [false, true] {
        palette.open(">notifications sound", animated: false)
        let links = palette.items.filter { $0.key == "set:notify.sound" }
        try #require(links.count == 1)
        let link = try #require(links.first)
        #expect(link.aside == nil && link.gear != nil)
        if useGear { link.gear?() } else { link.run() }
        #expect(!palette.isOpen)
    }
    palette.open(">change sound", animated: false)
    let gear = try #require(palette.items.first?.gear)
    gear()
    gear()
    #expect(!palette.isOpen && opened == Array(repeating: "notifications/notify.sound", count: 3))
    #expect(!store.isChanged && palette.recentCommands.isEmpty)
}

@MainActor @Test func a4314_filterEscapeAndStaleOrCoveredChoicesNeverSave() throws {
    let defaults = MemoryDefaults()
    let store = NotificationSettings(defaults: defaults)
    let owner = try a4314Window(store)
    let palette = owner.palette
    defer { palette.close(); owner.close() }
    palette.open(">change sound", animated: false)
    palette.runSelected()
    let card = try #require(palette.card)
    let editor = try #require(card.field.currentEditor() as? NSTextView)
    palette.setText("Pop")
    let stale = try #require(palette.items.first)
    #expect(stale.label == "Pop")
    palette.setText("not an option")
    stale.run()
    #expect(palette.items.isEmpty && palette.isOpen)
    palette.setText("")
    let candidate = try #require(palette.items.first { $0.key == NotificationSound.none.rawValue })
    let cover = NSView(frame: owner.root.bounds)
    owner.root.addSubview(cover)
    candidate.run()
    #expect(palette.isOpen)
    cover.removeFromSuperview()
    editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    #expect(!palette.isOpen)
    palette.open(">change sound", animated: false)
    palette.runSelected()
    candidate.run()
    #expect(palette.isOpen && !palette.step.isRoot)
    #expect(!store.isChanged && defaults.object(forKey: NotificationSettings.Key.sound.defaultsKey) == nil)
    #expect(palette.shownToast == nil && palette.recentCommands.isEmpty)
}

@MainActor @Test func a4314_aChangedValueRegistrationOrOwnerRetiresTheOldChoice() throws {
    let store = NotificationSettings(defaults: MemoryDefaults())
    let other = NotificationSettings(defaults: MemoryDefaults())
    let owner = try a4314Window(store)
    let palette = owner.palette
    defer { palette.close(); owner.close() }
    func option() throws -> PaletteItem {
        palette.open(">change sound", animated: false)
        palette.runSelected()
        return try #require(palette.items.first { $0.key == NotificationSound.tink.rawValue })
    }
    let changed = try option()
    store.sound = .ping
    changed.run()
    #expect(palette.isOpen && store.sound == .ping)
    store.restore()
    changed.run()
    #expect(palette.isOpen && !store.isChanged)
    let removed = try option()
    palette.settingsGroups = []
    removed.run()
    palette.open(">change sound", animated: false)
    #expect(!palette.items.contains { $0.label == a4314Title })
    palette.settingsGroups = [[.notifications(settings: store)]]
    let replaced = try option()
    palette.settingsGroups = [[.notifications(settings: other)]]
    replaced.run()
    let retired = try option()
    owner.palette = PaletteController(owner: owner, style: palette.style, defaults: MemoryDefaults())
    retired.run()
    #expect(palette.isOpen && !store.isChanged && !other.isChanged)
    #expect(palette.shownToast == nil && palette.recentCommands.isEmpty)
}

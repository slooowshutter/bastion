import AppKit
import Testing

@testable import BastionMacUI

@MainActor @Test func a3836_nextUnreadMatchesSettingsAndRunsOnlyItsOwnAction() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer {
        palette.close()
        scene.finish()
    }
    let menu = NSMenu()
    let unread = NextUnreadMenu.makeItem(target: nil, action: nil)
    menu.addItem(unread)
    let settings = try #require(Shortcut.all(in: menu).first { $0.menuTitle == unread.title })
    #expect(settings.keys == ["⇧", "⌘", "J"])

    var runs = 0
    scene.controller.paletteActions.nextUnread = .init(isOn: { unread.isEnabled }, run: { runs += 1 })
    unread.isEnabled = false
    #expect(!palette.commands().contains { $0.id == "chat.nextUnread" })
    unread.isEnabled = true
    palette.open(">next unread", animated: false)
    let index = try #require(palette.items.firstIndex { $0.key == "chat.nextUnread" })
    #expect(palette.items[index].keys == settings.keys)
    #expect(runs == 0)
    palette.run(index)
    #expect(runs == 1 && !palette.isOpen)
    scene.controller.paletteActions.nextUnread = nil
    #expect(!palette.commands().contains { $0.id == "chat.nextUnread" })
}

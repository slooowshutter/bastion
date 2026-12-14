import AppKit
import Testing
@testable import BastionMacUI

@MainActor private final class A3880Changes: NSObject {
    var events = [Notification.Name]()

    init(_ chat: ChatSettings, _ alerts: NotificationSettings) {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(record(_:)), name: ChatSettings.didChange, object: chat)
        center.addObserver(self, selector: #selector(record(_:)), name: NotificationSettings.didChange, object: alerts)
    }

    @objc private func record(_ change: Notification) { events.append(change.name) }
}

@MainActor private func a3880Item(_ id: String, in palette: PaletteController) throws -> PaletteItem {
    let rows = palette.items.filter { $0.key == "set:" + id }
    try #require(rows.count == 1)
    return try #require(rows.first)
}

@MainActor @Test func a3880_chatAndNotificationRowsToggleTheirOwnStoresAndKeepTheirGears() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let defaults = MemoryDefaults()
    let chat = ChatSettings(defaults: defaults)
    let alerts = NotificationSettings(defaults: defaults)
    palette.settingsGroups = [[.chatPage(settings: chat), .notifications(settings: alerts)]]
    let changes = A3880Changes(chat, alerts)
    var messages = [String]()
    var destination = ""
    palette.announceConfirmation = { text, _ in messages.append(text) }
    palette.openSettingsPage = { page, row in destination = page.rawValue + "/" + row }
    let rows = [
        ("chat.thinking", true), ("chat.toolsOpen", false), ("chat.times", true),
        ("notify.needsYou", true), ("notify.done", true), ("notify.failed", true),
        ("notify.background", false), ("notify.badge", true)
    ]
    for (index, row) in rows.enumerated() {
        let (id, before) = row
        let isChat = id.hasPrefix("chat.")
        palette.open(">", animated: false)
        let item = try a3880Item(id, in: palette)
        #expect(item.aside == .toggle(before))
        item.run()
        let confirmation = item.label + (before ? ", Off" : ", On")
        #expect(!palette.isOpen && palette.shownToast == confirmation)
        #expect(messages.count == index + 1 && messages.last == confirmation)
        #expect(changes.events.count == index + 1)
        #expect(changes.events.last == (isChat ? ChatSettings.didChange : NotificationSettings.didChange))
        #expect(palette.recentCommands.first == item.key)
        let key = "settings." + id.replacingOccurrences(of: "notify.", with: "notifications.")
        #expect(defaults.object(forKey: key) as? Bool == !before)
        palette.open(">", animated: false)
        let updated = try a3880Item(id, in: palette)
        #expect(updated.aside == .toggle(!before))
        let gear = try #require(updated.gear)
        gear()
        #expect(!palette.isOpen && destination == (isChat ? "chat/" : "notifications/") + id)
    }
    #expect(!chat.showsThinking && chat.opensTools && !chat.showsTimes)
    #expect(!alerts.isOn(.needsYou) && !alerts.isOn(.done) && !alerts.isOn(.failed))
    #expect(alerts.isOn(.background) && !alerts.isOn(.badge))
    #expect(alerts.sound == .glass && !alerts.reviewEnabled(.merged) && !alerts.reviewEnabled(.readyToMerge))
    #expect(!chat.sendsWithCommand && chat.steersWhileWorking)
}

@MainActor @Test func a3880_anOldToggleCannotReverseAnOutsideEditOrActOnANewVisit() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let chat = ChatSettings(defaults: MemoryDefaults())
    let alerts = NotificationSettings(defaults: MemoryDefaults())
    palette.settingsGroups = [[.chatPage(settings: chat), .notifications(settings: alerts)]]
    var messages = [String]()
    palette.announceConfirmation = { text, _ in messages.append(text) }
    palette.open(">open tool groups", animated: false)
    let stale = try a3880Item("chat.toolsOpen", in: palette)
    chat.set(.toolsOpen, to: "true")
    stale.run()
    #expect(palette.isOpen && chat.opensTools)
    let current = try a3880Item("chat.toolsOpen", in: palette)
    #expect(current.aside == .toggle(true))
    palette.setText(">")
    current.run()
    #expect(chat.opensTools && palette.isOpen)
    let old = try a3880Item("notify.done", in: palette)
    palette.close()
    palette.open(">", animated: false)
    old.run()
    #expect(alerts.isOn(.done) && palette.isOpen)
    let updated = try a3880Item("notify.done", in: palette)
    alerts.set(.done, to: false)
    updated.run()
    #expect(!alerts.isOn(.done) && palette.isOpen)
    let refreshed = try a3880Item("notify.done", in: palette)
    #expect(refreshed.aside == .toggle(false))
    let other = NotificationSettings(defaults: MemoryDefaults())
    palette.settingsGroups = [[.notifications(settings: other)]]
    refreshed.run()
    #expect(!alerts.isOn(.done) && other.isOn(.done) && palette.isOpen)
    #expect(messages.isEmpty && palette.recentCommands.isEmpty)
}

@MainActor @Test func a3880_unrelatedRowsStillNavigateWithoutChangingPreferences() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let chat = ChatSettings(defaults: MemoryDefaults())
    let alerts = NotificationSettings(defaults: MemoryDefaults())
    palette.settingsGroups = [[.chatPage(settings: chat), .notifications(settings: alerts)]]
    var destination = ""
    palette.openSettingsPage = { _, row in destination = row }
    for id in ["chat.send", "chat.whileWorking", "chat.model", "chat.effort", "notify.sound"] {
        palette.open(">", animated: false)
        let item = try a3880Item(id, in: palette)
        #expect(item.gear != nil && item.aside == nil)
        item.run()
        #expect(!palette.isOpen && destination == id)
    }
    #expect(!alerts.isChanged && !chat.isChanged)
}

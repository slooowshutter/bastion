import AppKit
import Combine
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A944: the Settings pages of train 2 together. "Restore the defaults" puts every page back and is on
// when any page differs from its defaults; the Shortcuts page's keys of a message follow the Chat page's "Send
// with"; the chat's turning arc asks `Motion`. Each test keeps its values in suites of its own; the app's motion
// values, which every view reads, are put back with no wait in between.

/// A store of each page on defaults of its own, and a Settings window on them that never comes on the screen.
@MainActor
private final class A944Window {
    let suite = "a944-\(UUID().uuidString)"
    let defaults: UserDefaults
    let style: StyleModel
    let appearance: AppearanceSettings
    let chat: ChatSettings
    let editor: EditorSettings
    let terminal: TerminalSettings
    let notifications: NotificationSettings
    let statusBar: StatusBarSettings
    let controller: SettingsWindowController
    var model: SettingsModel { controller.model }

    init(theme: String = "graphite") throws {
        _ = NSApplication.shared
        defaults = try #require(UserDefaults(suiteName: suite))
        style = StyleModel(defaults: defaults)
        style.select(theme)
        appearance = AppearanceSettings(defaults: defaults)
        chat = ChatSettings(defaults: defaults)
        editor = EditorSettings(defaults: defaults)
        terminal = TerminalSettings(defaults: defaults)
        notifications = NotificationSettings(defaults: defaults)
        statusBar = StatusBarSettings(defaults: defaults)
        let pages: [SettingsPageID: SettingsPage] = [
            .appearance: .appearance(settings: appearance), .chat: .chatPage(settings: chat), .terminal: .terminalPage(settings: terminal),
            .notifications: .notifications(settings: notifications), .statusBar: .statusBarPage(settings: statusBar),
        ]
        let groups = SettingsPage.groups.map { group in group.map { pages[$0.id] ?? $0 } }
        controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
        controller.model.editorSettings = editor
        controller.model.appMenu = { NSMenu() }
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// The window as a PNG once SwiftUI took in the changes, kept in `shotsDir`.
    func shot(_ name: String) throws -> Data {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
        let png = try controller.picture()
        try png.write(to: shotsDir.appendingPathComponent(name))
        return png
    }
}

/// How many pixels differ by more than 12 in a channel between two pictures of the same size, in a rectangle of
/// points from the top left.
private func differences(_ a: Data, _ b: Data, in rect: CGRect) throws -> Int {
    let one = try #require(NSBitmapImageRep(data: a))
    let two = try #require(NSBitmapImageRep(data: b))
    try #require(one.pixelsWide == two.pixelsWide && one.pixelsHigh == two.pixelsHigh && one.samplesPerPixel == two.samplesPerPixel)
    let scale = CGFloat(one.pixelsWide) / SettingsMetrics.width
    var count = 0
    var p = [Int](repeating: 0, count: one.samplesPerPixel)
    var q = p
    for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
        for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
            one.getPixel(&p, atX: x, y: y)
            two.getPixel(&q, atX: x, y: y)
            if zip(p, q).contains(where: { abs($0 - $1) > 12 }) { count += 1 }
        }
    }
    return count
}

@MainActor @Test func a944_restoreTheDefaultsPutsEveryPageBackAndIsOnWhenAnyPageDiffers() throws {
    // Clay in front: "Restore the defaults" keeps the theme in front.
    let window = try A944Window(theme: "clay")
    defer { window.finish() }
    let model = window.model
    // Every page as its card made it: nothing to restore.
    #expect(!model.hasChanges)
    let off = try window.shot("a944-restore-off.png")
    var told = 0
    let watch = model.objectWillChange.sink { told += 1 }
    defer { watch.cancel() }

    // One change on any page turns it on, and the window hears it; "Restore the defaults" puts that page back.
    let changes: [(String, () -> Void, () -> Bool)] = [
        ("Theme", { _ = model.set(.depth, to: "30") }, { window.style.settings.customs.isEmpty }),
        ("Appearance", { window.appearance.motion = .less }, { window.appearance.motion == .system }),
        ("Chat", { window.chat.set(ChatSetting.send, to: "cmd") }, { !window.chat.sendsWithCommand }),
        ("Editor", { window.editor.set(.wrap, to: "true") }, { !window.editor.wrap }),
        ("Terminal", { window.terminal.set(TerminalSettings.blink, to: "false") }, { window.terminal.value(TerminalSettings.blink) == "true" }),
        ("Notifications", { window.notifications.set(.done, to: false) }, { window.notifications.isOn(.done) }),
        ("Status bar", { window.statusBar.show = false }, { window.statusBar.show }),
    ]
    for (page, change, isDefault) in changes {
        let heard = told
        change()
        #expect(!isDefault() && model.hasChanges, "\(page)")
        #expect(told > heard, "the window hears a change of \(page)")
        model.confirmingRestore = true
        model.restoreDefaults()
        #expect(isDefault() && !model.hasChanges && !model.confirmingRestore, "\(page)")
    }

    // Every page changed at once: one restore puts each back; the theme in front stays in front.
    for (_, change, _) in changes { change() }
    window.appearance.tabCounts = false
    window.notifications.sound = .tink
    window.terminal.set(TerminalSettings.size, to: "14")
    let item = try #require(StatusBarCatalog.entries.first)
    window.statusBar.set(item.id, on: !item.on)
    #expect(model.hasChanges)
    let on = try window.shot("a944-restore-on.png")
    // The foot of the side: "Restore the defaults" is drawn on (full strength) with a change, dimmed with none.
    let foot = CGRect(
        x: SettingsMetrics.sidePadding, y: SettingsMetrics.height - SettingsMetrics.sidePadding - SettingsMetrics.sectionHeight,
        width: SettingsMetrics.side - 2 * SettingsMetrics.sidePadding, height: SettingsMetrics.sectionHeight)
    #expect(try differences(off, on, in: foot) > 20)
    model.restoreDefaults()
    #expect(!model.hasChanges)
    #expect(window.style.settings.themeID == "clay" && window.style.settings.customs.isEmpty)
    #expect(window.appearance.tabCounts && window.appearance.motion == .system)
    #expect(window.notifications.sound == .glass && window.notifications.isOn(.done))
    #expect(TerminalSettings.rows.allSatisfy { window.terminal.value($0) == $0.initial })
    #expect(EditorSetting.allCases.allSatisfy { window.editor.value(of: $0) == $0.initial })
    #expect(ChatSetting.all.allSatisfy { window.chat.value(of: $0) == $0.initial })
    #expect(window.statusBar.show && StatusBarCatalog.entries.allSatisfy { window.statusBar.isOn($0.id) == $0.on })
    let restored = try window.shot("a944-restore-after.png")
    #expect(try differences(off, restored, in: foot) == 0)
}

@MainActor @Test func a944_theKeysOfAMessageFollowTheChatPagesSendWith() throws {
    let window = try A944Window()
    defer { window.finish() }
    let model = window.model
    func keys() -> [String: [String]] {
        Dictionary(uniqueKeysWithValues: Shortcut.all(in: model.appMenu(), chat: model.chatSettings).map { ($0.title, $0.keys) })
    }
    // The Shortcuts page reads the Chat page of its own window.
    #expect(model.chatSettings === window.chat)
    // "Return", as the web starts: Return sends, ⇧ Return adds a line.
    #expect(keys()["Send a message"] == ["Return"] && keys()["A new line in a message"] == ["⇧", "Return"])
    // "⌘ Return": ⌘ Return sends, Return adds a line (`ComposerView.handleKey`).
    #expect(window.chat.set(ChatSetting.send, to: "cmd"))
    #expect(keys()["Send a message"] == ["⌘", "Return"] && keys()["A new line in a message"] == ["Return"])
    model.page = .shortcuts
    _ = try window.shot("a944-shortcuts-send-cmd.png")
    #expect(window.chat.set(ChatSetting.send, to: "enter"))
    #expect(keys()["Send a message"] == ["Return"])
    // The page's search finds both rows.
    model.query = "message"
    #expect(model.results?.first { $0.page.id == .shortcuts }?.rows.map(\.label) == ["Send a message", "A new line in a message"])
    model.query = ""
}

/// True when a layer under `view` turns.
@MainActor
private func turns(_ view: NSView) -> Bool {
    (view.layer.map(turns) ?? false) || view.subviews.contains { turns($0) }
}

@MainActor
private func turns(_ layer: CALayer) -> Bool {
    layer.animation(forKey: "turn") != nil || (layer.sublayers ?? []).contains { turns($0) }
}

@MainActor @Test func a944_theChatsArcAsksMotion() throws {
    let suite = "a944-motion-\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let settings = AppearanceSettings(defaults: try #require(UserDefaults(suiteName: suite)))
    // Less, and System with the Mac's "Reduce motion": the arc stands still; Full turns even with it.
    for (choice, reduces, moves) in [(Motion.Choice.less, false, false), (.system, true, false), (.system, false, true), (.full, true, true)] {
        settings.motion = choice
        let app = AppearanceSettings.current
        let system = Motion.systemReduces
        AppearanceSettings.current = settings
        Motion.systemReduces = { reduces }
        defer {
            AppearanceSettings.current = app
            Motion.systemReduces = system
        }
        let list = ChatListView()
        _ = host(list, size: Theme.Metric.referenceSize)
        list.setRows([.working(WorkingRow(id: "working", gapAbove: .message, text: "Working"))], hasOlder: false)
        list.applyPending()
        list.layoutSubtreeIfNeeded()
        let cell = try #require(list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true))
        #expect(turns(cell) == moves, "\(choice) with Reduce motion \(reduces)")
    }
}

@MainActor @Test func a944_thePageStoresKeepNoMemoryOutsideTheRealApp() throws {
    // The person's defaults only in the app bundle run as itself.
    #expect(SettingsDefaults.app(arguments: ["Bastion"], bundlePath: "/Applications/Bastion.app") === UserDefaults.standard)
    for (arguments, path) in [
        (["Bastion", "--fixture"], "/Applications/Bastion.app"), (["Bastion", "--root", "/tmp/try"], "/Applications/Bastion.app"),
        (["BastionApp"], "/Users/someone/ide/apple/MacApp/.build/debug"),
    ] {
        #expect(SettingsDefaults.app(arguments: arguments, bundlePath: path) is MemoryDefaults, "\(arguments) \(path)")
    }
    // A test is not the app: the app's stores keep their values in memory.
    #expect(EditorSettings.shared.defaults is MemoryDefaults && StatusBarSettings.shared.defaults is MemoryDefaults)

    // Memory keeps what a store writes, for the stores on it alone, and writes nothing to the person's defaults.
    let key = "settings.a944.\(UUID().uuidString)"
    let memory = MemoryDefaults()
    memory.set(true, forKey: key)
    #expect(memory.object(forKey: key) as? Bool == true && memory.bool(forKey: key))
    memory.set("cmd", forKey: key)
    #expect(memory.string(forKey: key) == "cmd")
    #expect(UserDefaults.standard.object(forKey: key) == nil && MemoryDefaults().object(forKey: key) == nil)
    memory.removeObject(forKey: key)
    #expect(memory.object(forKey: key) == nil)
    // A page's store on it: a second store on the same memory reads the first one's change.
    let chat = ChatSettings(defaults: memory)
    #expect(chat.set(ChatSetting.send, to: "cmd"))
    #expect(ChatSettings(defaults: memory).sendsWithCommand)
    let terminal = TerminalSettings(defaults: memory)
    #expect(terminal.set(TerminalSettings.blink, to: "false"))
    #expect(TerminalSettings(defaults: memory).value(TerminalSettings.blink) == "false")
}

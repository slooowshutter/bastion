import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A938: the Notifications page of Settings, and what its values do to the notifications and the
// Dock icon. No test here makes a call to the notification center of macOS (a scripted poster records each post)
// or touches the Dock icon (a scripted badge records each label). Each test keeps its values in defaults of its own.

/// Values in defaults of their own, gone at `finish()`.
@MainActor
private final class A938Values {
    let suite = "a938-\(UUID().uuidString)"
    let defaults: UserDefaults
    let settings: NotificationSettings

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        settings = NotificationSettings(defaults: defaults)
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
}

@MainActor
private final class A938Poster: NotificationPoster {
    var onOpen: (@MainActor (String, String) -> Void)?
    var posted: [(id: String, kind: ChatNotification.Kind, sound: NotificationSound)] = []

    func requestPermission() {}

    func post(id: String, notification: ChatNotification) {
        Issue.record("the notifier gives the sound")
    }

    func post(id: String, notification: ChatNotification, sound: NotificationSound) {
        posted.append((id, notification.kind, sound))
    }
}

/// A notifier on these values, with a scripted poster and a scripted Dock icon.
@MainActor
private final class A938Notifier {
    let poster = A938Poster()
    let notifier: Notifier
    /// Each label the Dock icon got, in order.
    var badges: [String?] = []
    private var seconds: TimeInterval = 0

    init(_ values: A938Values) {
        let poster = self.poster
        notifier = Notifier(bundleIdentifier: "com.marclamy.bastion.a938") { poster }
        notifier.settings = values.settings
        notifier.showBadge = { [unowned self] in badges.append($0) }
    }

    /// One change of the dots, `after` seconds after the one before (by default past the gap of a chat), and
    /// what went out.
    @discardableResult
    func update(_ chats: [ChatDotInfo], onScreen: String? = nil, active: Bool = false, after: TimeInterval = 60) -> [ChatNotification.Kind] {
        seconds += after
        return notifier.update(current: chats, onScreenChatID: onScreen, appActive: active, now: Date(timeIntervalSince1970: 1_800_000_000 + seconds))
            .map(\.kind)
    }
}

private func chat(_ id: String, _ dot: AgentDot) -> ChatDotInfo {
    ChatDotInfo(id: id, workspaceID: "w1", workspaceName: "Standings tie-break", chatTitle: "Chat \(id)", dot: dot, approvalTool: "Bash")
}

/// Three chats at work, then one needs the owner, one finishes and one fails.
private let working = [chat("a", .working), chat("b", .working), chat("c", .working)]
private let changed = [chat("a", .needsYou), chat("b", .unread), chat("c", .error)]

@MainActor @Test func a938_theValuesAreTheWebsUntilChangedAndLiveInTheirOwnKeys() throws {
    let values = try A938Values()
    defer { values.finish() }
    let settings = values.settings
    // The web's initial values while nothing is saved.
    #expect(NotificationSettings.Key.allCases.filter { $0 != .sound }.map { settings.isOn($0) } == [true, true, true, false, true])
    #expect(settings.sound == .glass)
    #expect(NotificationSettings.Key.allCases.allSatisfy { values.defaults.object(forKey: $0.defaultsKey) == nil })

    // A change is saved under `settings.notifications.<id>`, and a second store on the same defaults reads it.
    settings.set(.done, to: false)
    settings.set(.background, to: true)
    settings.sound = .tink
    #expect(values.defaults.object(forKey: "settings.notifications.done") as? Bool == false)
    #expect(values.defaults.object(forKey: "settings.notifications.background") as? Bool == true)
    #expect(values.defaults.string(forKey: "settings.notifications.sound") == "tink")
    let again = NotificationSettings(defaults: values.defaults)
    #expect(!again.isOn(.done) && again.isOn(.background) && again.sound == .tink && again.isOn(.needsYou))
    // A sound the page does not know reads as the web's.
    values.defaults.set("trumpet", forKey: "settings.notifications.sound")
    #expect(again.sound == .glass)
    // The sounds are the Mac's, by their names.
    #expect(NotificationSound.allCases.map(\.name) == [nil, "Glass", "Ping", "Pop", "Tink"])
    #expect(NotificationRow.sounds.map(\.label) == ["None", "Glass", "Ping", "Pop", "Tink"])
}

@MainActor @Test func a938_eachKindIsPostedOrNotAsItsSettingSays() throws {
    let values = try A938Values()
    defer { values.finish() }
    let settings = values.settings
    let scene = A938Notifier(values)

    // As the web starts: every kind goes out, with the sound Glass.
    scene.update(working)
    #expect(scene.update(changed) == [.needsYou, .finished, .failed])
    #expect(scene.poster.posted.map(\.id) == ["chat.a", "chat.b", "chat.c"])
    #expect(scene.poster.posted.allSatisfy { $0.sound == .glass })

    // Each switch off holds back its kind alone; the others still go out.
    let switches: [(NotificationSettings.Key, ChatNotification.Kind)] = [(.needsYou, .needsYou), (.done, .finished), (.failed, .failed)]
    for (key, kind) in switches {
        settings.set(key, to: false)
        scene.update(working)
        let out = scene.update(changed)
        #expect(out == [ChatNotification.Kind.needsYou, .finished, .failed].filter { $0 != kind }, "\(key)")
        settings.set(key, to: true)
    }
    // All three off: nothing goes out, and nothing is posted.
    for (key, _) in switches { settings.set(key, to: false) }
    let before = scene.poster.posted.count
    scene.update(working)
    #expect(scene.update(changed, after: 1).isEmpty)
    #expect(scene.poster.posted.count == before)
    // A kind held back leaves no time behind for the gap of its chat: back on, a change seconds later goes out.
    for (key, _) in switches { settings.set(key, to: true) }
    scene.update(working, after: 1)
    #expect(scene.update(changed, after: 1).count == 3)

    // The sound is the one chosen, read at each post; None posts with no sound.
    for sound in [NotificationSound.none, .ping, .tink] {
        settings.sound = sound
        scene.update(working)
        scene.update(changed)
        #expect(scene.poster.posted.suffix(3).allSatisfy { $0.sound == sound }, "\(sound)")
    }
}

@MainActor @Test func a938_onlyInTheBackgroundHoldsBackWhileTheAppIsActive() throws {
    let values = try A938Values()
    defer { values.finish() }
    let scene = A938Notifier(values)

    // Off, as the web starts: with the app active, a chat that is not on the screen still notifies.
    scene.update(working, active: true)
    #expect(scene.update(changed, onScreen: "a", active: true) == [.finished, .failed])

    // On: nothing while the app is active, whatever is on the screen.
    values.settings.set(.background, to: true)
    scene.update(working, active: true)
    #expect(scene.update(changed, active: true).isEmpty)
    scene.update(working, active: true)
    #expect(scene.update(changed, onScreen: "a", active: true).isEmpty)
    // In the background, everything goes out.
    scene.update(working, active: false)
    #expect(scene.update(changed, active: false) == [.needsYou, .finished, .failed])
    #expect(scene.poster.posted.count == 5)
}

@MainActor @Test func a938_theDockCountFollowsTheUnreadChatsAndGoesWhenTheSettingIsOff() throws {
    let values = try A938Values()
    defer { values.finish() }
    let scene = A938Notifier(values)

    // The count of "Next Unread": the chats that need the owner, are unread, or failed.
    scene.update(working)
    #expect(scene.badges == [nil])
    scene.update(changed)
    #expect(scene.badges == [nil, "3"])
    #expect(NextUnread.count(rail: changed) == 3)
    // The same count again: the icon is not set again.
    scene.update(changed)
    #expect(scene.badges == [nil, "3"])
    scene.update([chat("a", .idle), chat("b", .unread), chat("c", .working)])
    #expect(scene.badges.last == "1")
    // The first snapshot after a reconnect counts too.
    scene.notifier.reset()
    scene.update([chat("a", .needsYou), chat("b", .unread), chat("c", .working)])
    #expect(scene.badges.last == "2")

    // Off: the count goes from the icon at once, with no change of the chats; and stays away.
    values.settings.set(.badge, to: false)
    #expect(scene.badges.last == .some(nil))
    let count = scene.badges.count
    scene.update(changed)
    #expect(scene.badges.count == count)
    // On again: the count of now, at once.
    values.settings.set(.badge, to: true)
    #expect(scene.badges.last == "3")
    // No chat waits: no count; above 99, "99+".
    scene.update(working)
    #expect(scene.badges.last == .some(nil))
    scene.update((0..<120).map { chat("x\($0)", .unread) })
    #expect(scene.badges.last == "99+")
    // A change of another value leaves the icon as it is.
    let shown = scene.badges.count
    values.settings.sound = .pop
    values.settings.set(.done, to: false)
    #expect(scene.badges.count == shown)
}

// The page.

/// A Settings window that never comes on the screen, on its own defaults, with the Notifications page built on
/// `values`, and the other pages as `built` says.
@MainActor
private final class A938Window {
    let suite = "a938-style-\(UUID().uuidString)"
    let style: StyleModel
    let controller: SettingsWindowController
    var model: SettingsModel { controller.model }

    init(_ values: A938Values, theme: String = "graphite", built: Set<SettingsPageID> = [.theme, .shortcuts]) throws {
        _ = NSApplication.shared
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        let groups = SettingsPage.groups.map { group in
            group.map { page -> SettingsPage in
                if page.id == .notifications { return .notifications(settings: values.settings) }
                var page = page
                page.isBuilt = built.contains(page.id)
                return page
            }
        }
        controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
        controller.model.appMenu = { NSMenu() }
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// The window as a PNG once SwiftUI took in the changes, kept in `/tmp/a938-shots/` and in `shotsDir`.
    @discardableResult
    func shot(_ name: String) throws -> Data {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
        let png = try controller.picture()
        let tmp = URL(fileURLWithPath: "/tmp/a938-shots", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        try png.write(to: tmp.appendingPathComponent(name))
        try png.write(to: shotsDir.appendingPathComponent(name))
        return png
    }
}

@MainActor @Test func a938_thePageIsInTheSidebarInTheWebsPlaceAndTheSearchFindsEachRow() throws {
    // The page as the app has it: built, with the web's words, in the web's place.
    #expect(SettingsPage.notifications.isBuilt)
    #expect(SettingsPage.notifications.label == "Notifications" && SettingsPage.notifications.category == "Notifications")
    #expect(SettingsPage.groups[1].map(\.id) == [.appearance, .theme, .statusBar, .chat, .editor, .terminal, .notifications, .approvals])

    let values = try A938Values()
    defer { values.finish() }
    let window = try A938Window(values)
    defer { window.finish() }
    let model = window.model
    #expect(model.sidebar.map { $0.map(\.id) } == [[.theme, .notifications], [.shortcuts]])
    model.page = .notifications
    #expect(model.current.id == .notifications)
    // With every page built, it sits between Terminal and Approvals.
    let every = try A938Window(values, built: Set(SettingsPageID.allCases))
    defer { every.finish() }
    let order = every.model.sidebar.joined().map(\.id)
    let at = try #require(order.firstIndex(of: .notifications))
    #expect(order[at - 1] == .terminal && order[at + 1] == .approvals)

    // Its rows, in the web's order and words, for the search and the command bar.
    let rows = model.pageRows.filter { $0.page.id == .notifications }.map(\.row)
    #expect(rows.map(\.id) == ["notify.needsYou", "notify.done", "notify.failed", "notify.background", "notify.sound", "notify.badge"])
    #expect(rows.map(\.label) == [
        "When an agent needs me", "When an agent finishes", "When a check fails", "Only while Bastion is in the background", "Sound",
        "Count on the Dock icon",
    ])
    #expect(rows.map(\.description) == ["A command to allow, or a question.", nil, nil, nil, nil, "The number of agents that wait for you."])
    // The search finds each row by its label, under the page's name.
    for row in rows {
        model.query = row.label
        let found = try #require(model.results?.first { $0.page.id == .notifications }, "\(row.label)")
        #expect(found.rows.map(\.id).contains(row.id), "\(row.label)")
    }
    // By the page's name, every row; by its own words, the Dock count.
    model.query = "notifications"
    #expect(model.results?.first { $0.page.id == .notifications }?.rows.count == 6)
    model.query = "dock"
    #expect(model.results?.map(\.page.id) == [.notifications])
    #expect(model.results?.first?.rows.map(\.label) == ["Count on the Dock icon"])
    try window.shot("a938-search-dock.png")
    model.query = "sound"
    #expect(model.results?.first { $0.page.id == .notifications }?.rows.map(\.label) == ["Sound"])
    model.query = ""
}

/// The runs of the switch's blue down the column `x` of `png`: one for each switch that is on.
@MainActor
private func blueRuns(_ png: Data, x: CGFloat, from top: CGFloat, to bottom: CGFloat) -> Int {
    var runs = 0
    var inside = false
    for y in stride(from: top, through: bottom, by: 1) {
        let blue = close(Snapshotter.color(in: png, at: NSPoint(x: x, y: y)), SettingsMetrics.blue.color(), tolerance: 6)
        if blue, !inside { runs += 1 }
        inside = blue
    }
    return runs
}

@MainActor @Test func a938_thePageDrawsItsRowsAndValuesInEachTheme() throws {
    let values = try A938Values()
    defer { values.finish() }
    // Left of the knob of a switch that is on: its blue.
    let x = SettingsMetrics.side + SettingsMetrics.pageWidth - SettingsMetrics.pageInset - SettingsMetrics.switchWidth + 5
    let top = SettingsMetrics.header
    let bottom = SettingsMetrics.height - 1
    for theme in ["graphite", "cursor", "clay"] {
        let window = try A938Window(values, theme: theme)
        defer { window.finish() }
        // The Theme page beside it, for the eye.
        window.model.page = .theme
        try window.shot("a938-theme-\(theme).png")
        window.model.page = .notifications
        let png = try window.shot("a938-notifications-\(theme).png")
        // The web's values: four switches on (needs me, finishes, a check fails, the Dock count), one off.
        #expect(blueRuns(png, x: x, from: top, to: bottom) == 4, "\(theme)")
        // The page's ground is the theme's, and the page has its words.
        let tokens = window.style.tokens
        #expect(close(Snapshotter.color(in: png, at: NSPoint(x: SettingsMetrics.side + 8, y: bottom - 8)), tokens.sheet.color()), "\(theme)")
        #expect(inkShare(of: png, background: tokens.sheet.color()) > 0.01, "\(theme)")
    }

    // A change shows at once: two off, another sound.
    let window = try A938Window(values)
    defer { window.finish() }
    window.model.page = .notifications
    values.settings.set(.done, to: false)
    values.settings.set(.badge, to: false)
    values.settings.set(.background, to: true)
    values.settings.sound = .ping
    let png = try window.shot("a938-notifications-changed.png")
    #expect(blueRuns(png, x: x, from: top, to: bottom) == 3)
}

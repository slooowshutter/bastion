import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of card A933: the status bar on the app's state, the web's clicks,
// its right-click menu and the Settings page "Status bar". Each test keeps
// the bar's settings in defaults of its own.

/// The pictures of these tests, for the review.
private let a933Shots = URL(fileURLWithPath: "/tmp/a933-shots")

/// Settings of the bar in a suite of their own. `finish()` removes them.
@MainActor
private final class A933Settings {
    let suite = "a933-\(UUID().uuidString)"
    let settings: StatusBarSettings

    init() throws {
        settings = StatusBarSettings(defaults: try #require(UserDefaults(suiteName: suite)))
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
}

/// What each click asked for.
@MainActor
private final class A933Clicks {
    var drawers: [DrawerKind] = []
    var ports: [UInt16] = []
    var chats: [String] = []
    var terminals: [String] = []
    var modelMenus = 0
    var usage = 0
    var nextUnread = 0
    var goToLine = 0
    var machines = 0

    func actions(machines hasMachines: Bool = true) -> AppStatusActions {
        var openMachines: (@MainActor () -> Void)?
        if hasMachines { openMachines = { self.machines += 1 } }
        let showDrawer: @MainActor (DrawerKind) -> Void = { self.drawers.append($0) }
        let openPort: @MainActor (UInt16) -> Void = { self.ports.append($0) }
        let showChat: @MainActor (String, String) -> Void = { chat, _ in self.chats.append(chat) }
        let showTerminal: @MainActor (String) -> Void = { self.terminals.append($0) }
        return AppStatusActions(
            showDrawer: showDrawer, openPort: openPort, showChat: showChat, showTerminal: showTerminal, openModelMenu: { self.modelMenus += 1 }, openUsage: { self.usage += 1 },
            nextUnread: { self.nextUnread += 1 }, goToLine: { self.goToLine += 1 }, openMachines: openMachines)
    }
}

/// The state of the fixture's workspace "Standings tie-break", as the app
/// would read it: the web's sample values.
private func a933FixtureState() -> AppStatusState {
    AppStatusState(
        machines: [
            .init(id: "home", name: "Home Mac"), .init(id: "this", name: "This Mac", isLocal: true),
            .init(id: "work", name: "Work Mac", state: .offline("no answer for 30 s")),
        ],
        hostID: "home", workspaceID: "ws-standings", branch: "bern/standings-tie-break", unpushed: 2,
        checks: .init(passed: 3, failed: 0, running: ["iOS simulator build"]),
        ports: [.init(port: 3000, command: "next-server"), .init(port: 41020, command: "node")],
        waiting: [
            .init(chatID: "chat-tie-rule", workspaceID: "ws-standings", chat: "Tie-break rule", workspace: "Standings tie-break"),
            .init(chatID: "chat-gloss", workspaceID: "ws-gloss", chat: "Glossary check", workspace: "Police Nationale glossary"),
        ],
        frontChatID: "chat-tie-rule", cursor: .init(line: 15, column: 22, file: "score-fight.ts"), model: .init(name: "Opus 5.5", effort: "Extra high"),
        usage: .init(account: "a", fiveHour: 21, week: 38), unread: 3)
}

/// The items of a state, by id.
@MainActor
private func a933Items(_ state: AppStatusState, _ actions: AppStatusActions = AppStatusActions.none) -> [StatusBarItem.ID: StatusBarItem] {
    Dictionary(AppStatusWords.items(state, actions: actions).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
}

/// The rows of the open menu of a bar: their ids and words.
@MainActor
private func a933Rows(_ bar: StatusBarView) -> [StatusBarMenuRow] {
    bar.shownMenu?.panel.rows ?? []
}

@MainActor @Test func a933_theCatalogHasEveryItemOnceInTheWebsOrderWithItsPresets() {
    #expect(StatusBarCatalog.entries.map(\.id) == StatusBarItem.ID.allCases)
    #expect(StatusBarCatalog.entries.count == 22)
    let calm = StatusBarCatalog.presets[0]
    #expect(calm.label == "Calm" && calm.items == [.host, .branch, .checks, .servers, .needsYou, .cursor, .model, .usage, .update, .notifications])
    #expect(StatusBarCatalog.presets.map(\.label) == ["Calm", "Agents", "Code", "Usage", "Everything"])
    #expect(StatusBarCatalog.presets[4].items.count == 22)
    #expect(StatusBarItem.ID.allCases.filter { $0.side == .left } == [.host, .branch, .changes, .checks, .stage, .servers, .terminals])
    #expect(StatusBarCatalog.styles.map(\.name) == ["Classic"])
    // Every item has a symbol of the system.
    for id in StatusBarItem.ID.allCases { #expect(NSImage(systemSymbolName: id.symbol, accessibilityDescription: nil) != nil, "\(id)") }
}

@MainActor @Test func a933_onAScriptedStateEachItemSaysWhatTheWebSays() throws {
    var state = a933FixtureState()
    var items = a933Items(state)
    #expect(
        AppStatusWords.items(state, actions: .none).map(\.id) == [.host, .branch, .checks, .servers, .needsYou, .working, .cursor, .model, .usage, .notifications])
    func check(_ id: StatusBarItem.ID, _ text: String, _ tone: StatusBarItem.Tone, _ tooltip: String) {
        #expect(items[id]?.text == text, "\(id)")
        #expect(items[id]?.tone == tone, "\(id)")
        #expect(items[id]?.tooltip == tooltip, "\(id)")
    }
    check(.host, "Home Mac", .ok, "Runs on Home Mac")
    check(.branch, "bern/standings-tie-break", .plain, "On bern/standings-tie-break, 2 commits not pushed yet")
    check(.checks, "3 of 4", .busy, "Checks: 3 of 4 passed, iOS simulator build running")
    check(.servers, "2 running", .ok, "2 servers run in this workspace")
    check(.needsYou, "2 need you", .warn, "Waiting for you: Tie-break rule and Glossary check")
    check(.cursor, "Ln 15, Col 22", .plain, "Line 15, column 22 of score-fight.ts. Click to go to a line")
    check(.model, "Opus 5.5", .plain, "Opus 5.5 with extra high effort, for the chat in front. Click to change")
    check(.usage, "21%", .plain, "Account a: 21% of the 5-hour window, 38% of the week")
    check(.notifications, "3", .accent, "3 chats to read. Click for the next")
    #expect(items[.update] == nil)

    // The machine of this Mac runs here; one that is not connected is an error, on its plate.
    state.hostID = "this"
    items = a933Items(state)
    check(.host, "This Mac", .ok, "Running here, on this Mac")
    state.hostID = "work"
    items = a933Items(state)
    check(.host, "Work Mac", .error, "Runs on Work Mac. Not connected: no answer for 30 s")
    #expect(items[.host]?.isLoud == true)

    // Every commit pushed, one waiting, a failed check, a full window, one to read.
    state.unpushed = 0
    state.checks = .init(passed: 2, failed: 1, running: [])
    state.waiting.removeLast()
    state.usage?.fiveHour = 92.4
    state.usage?.week = nil
    state.unread = 1
    items = a933Items(state)
    check(.branch, "bern/standings-tie-break", .plain, "On bern/standings-tie-break, every commit pushed")
    check(.checks, "2 of 3", .error, "Checks: 2 of 3 passed, 1 failed")
    check(.needsYou, "1 needs you", .warn, "Waiting for you: Tie-break rule")
    check(.usage, "92%", .error, "Account a: 92% of the 5-hour window")
    check(.notifications, "1", .accent, "1 chat to read. Click for it")
    state.usage?.fiveHour = 80
    #expect(a933Items(state)[.usage]?.tone == .warn)

    // Nothing to say: no item, but "No one waits".
    let empty = a933Items(AppStatusState(machines: state.machines, hostID: "home"))
    #expect(Set(empty.keys) == [.host, .needsYou, .working])
    #expect(empty[.working]?.text == "0 working" && empty[.working]?.tooltip == "No agent works now")
    #expect(empty[.needsYou]?.text == "No one waits" && empty[.needsYou]?.tone == .plain && empty[.needsYou]?.tooltip == "No agent waits for you")

    // The other items the app knows, off in "Calm".
    state = a933FixtureState()
    state.diff = .init(added: 26, removed: 2, files: 3)
    state.terminals = [.init(id: "t-tests", title: "tests"), .init(id: "t-zsh", title: "zsh")]
    state.working = [.init(chatID: "chat-ide", workspaceID: "ws-ide", chat: "Writing variants", workspace: "Conductor IDE rebuild")]
    state.language = AppStatusWords.language(ofFile: "web/lib/scoring/score-fight.ts")
    state.lineEnds = AppStatusWords.lineEnds(of: "a\nb\n")
    state.usage?.resetsAtMs = 1_794_493_380_000
    items = a933Items(state)
    check(.changes, "+26 \u{2212}2", .plain, "26 lines added and 2 removed, in 3 files")
    check(.terminals, "2 terminals", .plain, "2 terminals in this workspace: tests and zsh")
    check(.working, "1 working", .busy, "Working: Writing variants")
    check(.language, "TypeScript", .plain, "TypeScript")
    check(.encoding, "UTF-8", .plain, "UTF-8, lines end with LF")
    #expect(items[.reset]?.tooltip.hasPrefix("The 5-hour window of account a starts again at ") == true)
    #expect(items[.usage]?.tooltip.hasPrefix("Account a: 21% of the 5-hour window, 38% of the week. Resets at ") == true)
    #expect(AppStatusWords.language(ofFile: "a/Package.swift") == "Swift" && AppStatusWords.language(ofFile: "notes") == "Plain text")
    #expect(AppStatusWords.lineEnds(of: "a\r\nb") == "CRLF" && AppStatusWords.lineEnds(of: "a\rb") == "CR")

    // The line and the column of a caret, with every kind of line end.
    let text = "one\ntwo\r\nthree\rfour" as NSString
    #expect(AppStatusReader.cursor(in: text, at: 0, file: "a") == .init(line: 1, column: 1, file: "a"))
    #expect(AppStatusReader.cursor(in: text, at: 5, file: "a") == .init(line: 2, column: 2, file: "a"))
    #expect(AppStatusReader.cursor(in: text, at: 11, file: "a") == .init(line: 3, column: 3, file: "a"))
    #expect(AppStatusReader.cursor(in: text, at: text.length, file: "a") == .init(line: 4, column: 5, file: "a"))
}

@MainActor @Test func a933_aChangeOfTheBranchTheChecksOrAnUnreadChatChangesTheBar() throws {
    let suite = try A933Settings()
    defer { suite.finish() }
    Theme.style = StyleTokens.of("graphite")
    defer { Theme.style = Theme.defaultStyle }
    // The state the app would have now, changed by the test between two renders.
    final class Now {
        var state = a933FixtureState()
    }
    let now = Now()
    let source = AppStatusSource(settings: suite.settings, actions: .none) { now.state }
    let bar = StatusBarView(source: source)
    bar.frame = CGRect(x: 0, y: 0, width: 1512, height: StatusBarLook.height)
    bar.layoutSubtreeIfNeeded()
    var told = 0
    let tell = source.changed
    source.changed = {
        told += 1
        tell?()
    }
    func text(_ id: StatusBarItem.ID) -> String? { bar.shown.first { $0.item.id == id }?.item.text }
    #expect(text(.branch) == "bern/standings-tie-break" && text(.checks) == "3 of 4" && text(.notifications) == "3")

    // A render with nothing new tells the bar nothing.
    source.refresh()
    #expect(told == 0)
    now.state.branch = "bern/other-branch"
    source.refresh()
    #expect(told == 1 && text(.branch) == "bern/other-branch")
    now.state.checks = .init(passed: 4, failed: 0, running: [])
    source.refresh()
    #expect(text(.checks) == "4 of 4" && bar.shown.first { $0.item.id == .checks }?.item.tone == .ok)
    now.state.unread = 4
    source.refresh()
    #expect(text(.notifications) == "4")
    now.state.unread = 0
    source.refresh()
    #expect(text(.notifications) == nil)
    #expect(told == 4)
}

@MainActor @Test func a933_eachClickDoesWhatTheWebsDoes() throws {
    let suite = try A933Settings()
    defer { suite.finish() }
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let clicks = A933Clicks()
    var state = a933FixtureState()
    state.diff = .init(added: 26, removed: 2, files: 3)
    state.terminals = [.init(id: "t-tests", title: "tests")]
    let source = AppStatusSource(settings: suite.settings, actions: clicks.actions()) { state }
    scene.controller.statusBar = source
    scene.root.layoutSubtreeIfNeeded()
    let bar = try #require(scene.controller.root.statusBar)
    func view(_ id: StatusBarItem.ID) throws -> StatusBarItemView { try #require(bar.shown.first { $0.item.id == id }) }

    // A tab in front, a model menu, the usage, the next unread, a line to go to; a terminal, with every item on.
    suite.settings.apply(StatusBarCatalog.presets[4])
    scene.root.layoutSubtreeIfNeeded()
    #expect(try view(.branch).accessibilityPerformPress())
    #expect(try view(.checks).accessibilityPerformPress())
    #expect(try view(.model).accessibilityPerformPress())
    #expect(try view(.usage).accessibilityPerformPress())
    #expect(try view(.notifications).accessibilityPerformPress())
    #expect(try view(.cursor).accessibilityPerformPress())
    #expect(try view(.changes).accessibilityPerformPress())
    #expect(try view(.terminals).accessibilityPerformPress())
    #expect(clicks.drawers == [.changes, .checks, .changes] && clicks.modelMenus == 1 && clicks.usage == 1 && clicks.nextUnread == 1 && clicks.goToLine == 1)
    #expect(clicks.terminals == ["t-tests"])
    // The items the bar draws with every item on: the state has no update, no stage, no retry.
    #expect(bar.shown.map(\.item.id) == [.host, .branch, .changes, .checks, .servers, .terminals, .needsYou, .working, .cursor, .model, .usage, .notifications])
    #expect(bar.shownMenu == nil)

    // The machine lists every Mac with its state; the one of the workspace has the check.
    let pointer = A905Pointer(window: scene.window)
    func click(_ id: StatusBarItem.ID) throws {
        let item = try view(id)
        try pointer.click(at: item.convert(CGPoint(x: item.bounds.midX, y: item.bounds.midY), to: scene.root), in: scene.root)
    }
    try click(.host)
    var menu = try #require(bar.shownMenu)
    let host = try view(.host)
    #expect(menu.kind == .item(.host) && menu.superview === scene.root && host.isOpen)
    #expect(a933Rows(bar).map(\.spec.text) == ["Home Mac", "This Mac", "Work Mac", "Open Machines settings"])
    #expect(a933Rows(bar).map(\.spec.detail) == ["Connected", "Running here, on this Mac", "Not connected: no answer for 30 s", nil])
    #expect(a933Rows(bar).map(\.spec.selected) == [true, false, false, false])
    // The menu sits 6 above the item, at its left, inside the window.
    let card = menu.cardFrame
    let anchor = host.convert(host.bounds, to: scene.root)
    #expect(card.maxY == anchor.minY - 6 && card.minX == 8 && card.width == 300)
    a933Rows(bar).last?.press()
    #expect(clicks.machines == 1 && bar.shownMenu == nil && !host.isOpen)

    // A second click on the item closes its menu; Escape and a click elsewhere do too.
    try click(.servers)
    #expect(bar.shownMenu?.kind == .item(.servers))
    #expect(a933Rows(bar).map(\.spec.text) == ["next-server  :3000", "node  :41020"])
    try click(.servers)
    #expect(bar.shownMenu == nil)
    try click(.servers)
    a933Rows(bar).first?.press()
    #expect(clicks.ports == [3000] && bar.shownMenu == nil)

    // Needs you lists the waiting chats; a row opens its chat.
    try click(.needsYou)
    #expect(a933Rows(bar).map(\.spec.text) == ["Tie-break rule", "Glossary check"])
    #expect(a933Rows(bar).map(\.spec.selected) == [true, false])
    menu = try #require(bar.shownMenu)
    // A click on another item closes this menu and opens that one.
    try click(.host)
    #expect(menu.isClosing && bar.shownMenu?.kind == .item(.host))
    try click(.needsYou)
    a933Rows(bar)[1].press()
    #expect(clicks.chats == ["chat-gloss"])

    // With no Machines page, no last row.
    let plain = AppStatusSource(settings: suite.settings, actions: clicks.actions(machines: false)) { a933FixtureState() }
    scene.controller.statusBar = plain
    scene.root.layoutSubtreeIfNeeded()
    let other = try #require(scene.controller.root.statusBar)
    #expect(other.openMenu(of: .host, animated: false))
    #expect(a933Rows(other).map(\.spec.text) == ["Home Mac", "This Mac", "Work Mac"])
}

@MainActor @Test func a933_theRightClickMenuShowsAndChangesWhatTheBarShowsAndHidesIt() throws {
    let suite = try A933Settings()
    defer { suite.finish() }
    let settings = suite.settings
    let panels = [DockPanel(id: "list", title: "List", view: NSView()), DockPanel(id: "chat", title: "Chat", isWork: true, view: NSView())]
    let scene = try A905Scene(theme: "graphite", panels: panels, layout: DockLayout.standard(left: ["list"], middle: ["chat"], right: [], bottom: []))
    defer { scene.finish() }
    var state = a933FixtureState()
    state.unpushed = 0
    let source = AppStatusSource(settings: settings, actions: .none) { state }
    StatusBarPresenter.present(source, on: scene.controller, openSettings: {})
    scene.root.layoutSubtreeIfNeeded()
    let bar = try #require(scene.controller.root.statusBar)
    let height = scene.root.bounds.height

    // A right click on the bar opens the menu at the pointer, 4 above it.
    let point = CGPoint(x: 700, y: 12)
    let down = try #require(
        NSEvent.mouseEvent(
            with: .rightMouseDown, location: bar.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: scene.window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    bar.rightMouseDown(with: down)
    let menu = try #require(bar.shownMenu)
    #expect(menu.kind == .context(bar.convert(point, to: scene.root)))
    let card = menu.cardFrame
    #expect(card.maxY == bar.convert(point, to: scene.root).y - 4 && card.minX == 700 && card.width == 252)
    #expect(card.height <= min(560, (height * 0.7).rounded()))
    func row(_ id: String) throws -> StatusBarMenuRow { try #require(a933Rows(bar).first { $0.spec.id == id }) }
    func checked(_ id: String) throws -> Bool {
        if case .check(let on) = try row(id).spec.leading { return on }
        return false
    }
    // Each item of the catalog by its group, a check for those shown, the sets, then hide and the page.
    #expect(a933Rows(bar).map(\.spec.id).prefix(22) == ArraySlice(StatusBarGroup.allCases.flatMap { group in
        StatusBarCatalog.entries.filter { $0.group == group }.map { "item.\($0.id.rawValue)" }
    }))
    let (branchOn, changesOn, calmOn, codeOn) = (try checked("item.branch"), try checked("item.changes"), try checked("preset.calm"), try checked("preset.code"))
    #expect(branchOn && !changesOn && calmOn && !codeOn)
    #expect(a933Rows(bar).suffix(2).map(\.spec.text) == ["Hide the status bar", "Status bar settings"])

    // The branch off: the bar drops it at once, the menu stays and its check follows.
    try row("item.branch").press()
    #expect(!settings.isOn(.branch) && !bar.shown.contains { $0.item.id == .branch })
    let (branchAfter, calmAfter) = (try checked("item.branch"), try checked("preset.calm"))
    #expect(bar.shownMenu === menu && !branchAfter && !calmAfter)
    // A set: "Code" shows the branch and the cursor again, and no model.
    try row("preset.code").press()
    let codeAfter = try checked("preset.code")
    #expect(settings.preset?.id == "code" && codeAfter)
    #expect(bar.shown.map(\.item.id) == [.host, .branch, .checks, .cursor, .notifications])

    try FileManager.default.createDirectory(at: a933Shots, withIntermediateDirectories: true)
    try scene.png().write(to: a933Shots.appending(path: "right-click-graphite.png"))

    // Hide: the bar goes, the dock goes down to the bottom, the menu closes.
    try row("hide").press()
    #expect(!settings.show && scene.controller.statusBar == nil && scene.controller.root.statusBar == nil)
    scene.root.layoutSubtreeIfNeeded()
    #expect(scene.dock.frame.maxY == height)
    #expect(scene.root.subviews.compactMap { $0 as? StatusBarMenuView }.isEmpty)
    // The page's switch shows it again, with the same items.
    settings.show = true
    scene.root.layoutSubtreeIfNeeded()
    let again = try #require(scene.controller.root.statusBar)
    #expect(again.source === source && again.shown.map(\.item.id) == [.host, .branch, .checks, .cursor, .notifications])
    #expect(scene.dock.frame.maxY == height - 24)
}

@MainActor @Test func a933_thePagesSwitchesAndSetsChangeTheBarAtOnce() throws {
    let suite = try A933Settings()
    defer { suite.finish() }
    let settings = suite.settings
    Theme.style = StyleTokens.of("graphite")
    defer { Theme.style = Theme.defaultStyle }
    let source = AppStatusSource(settings: settings, actions: .none) { a933FixtureState() }
    let bar = StatusBarView(source: source)
    bar.frame = CGRect(x: 0, y: 0, width: 1512, height: 24)
    bar.layoutSubtreeIfNeeded()
    #expect(settings.preset?.id == "calm" && settings.shown.count == 10)

    // The rows of the page, as the web lists them: show, the look, then each item under its group.
    let rows = StatusBarPageRows.all
    #expect(rows.prefix(2).map(\.row.label) == ["Show the status bar", "Style"])
    #expect(rows.dropFirst(2).map(\.row.label) == StatusBarGroup.allCases.flatMap { group in StatusBarCatalog.entries.filter { $0.group == group }.map(\.name) })
    #expect(rows.compactMap(\.group).first == "This workspace" && Set(rows.compactMap(\.group)).count == 5)
    #expect(SettingsPage.statusBar.isBuilt && SettingsPage.statusBar.rows(SettingsModel(style: StyleModel(defaults: suite.settings.defaults))).count == 24)

    // A switch of the page: the bar follows at once.
    settings.set(.model, on: false)
    #expect(!bar.shown.contains { $0.item.id == .model })
    #expect(settings.preset == nil && settings.shown.count == 9)
    settings.set(.model, on: true)
    #expect(settings.preset?.id == "calm" && bar.shown.contains { $0.item.id == .model })
    // A set from the page.
    settings.apply(StatusBarCatalog.presets[1])
    #expect(bar.shown.map(\.item.id) == [.host, .servers, .needsYou, .working, .model, .usage, .notifications])
    // Kept in the defaults with the web's keys, the defaults left out.
    #expect(settings.defaults.object(forKey: "statusBar.item.branch") as? Bool == false)
    #expect(settings.defaults.object(forKey: "statusBar.item.host") == nil)
    settings.apply(StatusBarCatalog.presets[0])
    #expect(settings.defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("statusBar.") }.isEmpty)
    settings.style = "classic"
    #expect(settings.defaults.object(forKey: "statusBar.style") == nil)
}

/// The page alone, as the Settings window draws it right of its sidebar,
/// `height` high (taller than the window shows every row), in a window
/// that is never on the screen.
@MainActor
private func a933PagePicture(_ theme: String, settings: StatusBarSettings, name: String, height: CGFloat = SettingsMetrics.height - SettingsMetrics.header) throws {
    let style = StyleModel(defaults: settings.defaults)
    style.select(theme)
    Theme.style = style.tokens
    defer { Theme.style = Theme.defaultStyle }
    let model = SettingsModel(style: style)
    let size = NSSize(width: SettingsMetrics.width - SettingsMetrics.side, height: height)
    let hosting = NSHostingView(rootView: StatusBarPageView(model: model, settings: settings).background(Color(style.tokens.sheet)))
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = hosting
    try FileManager.default.createDirectory(at: a933Shots, withIntermediateDirectories: true)
    try Snapshotter.png(of: hosting, size: size).write(to: a933Shots.appending(path: name))
}

@MainActor @Test(arguments: ["graphite", "cursor", "clay"])
func a933_picturesOfTheMenusAndOfThePage(_ theme: String) throws {
    let suite = try A933Settings()
    defer { suite.finish() }
    // The fixture's window, on the state of its workspace, with each menu open.
    for id in [StatusBarItem.ID.host, .servers, .needsYou] {
        let scene = try A905Scene(theme: theme)
        defer { scene.finish() }
        let source = AppStatusSource(settings: suite.settings, actions: A933Clicks().actions()) { a933FixtureState() }
        scene.controller.statusBar = source
        scene.root.layoutSubtreeIfNeeded()
        let bar = try #require(scene.controller.root.statusBar)
        #expect(bar.openMenu(of: id, animated: false))
        try FileManager.default.createDirectory(at: a933Shots, withIntermediateDirectories: true)
        try scene.png().write(to: a933Shots.appending(path: "menu-\(id.rawValue)-\(theme).png"))
    }
    let scene = try A905Scene(theme: theme)
    defer { scene.finish() }
    let source = AppStatusSource(settings: suite.settings, actions: .none) { a933FixtureState() }
    StatusBarPresenter.present(source, on: scene.controller, openSettings: {})
    scene.root.layoutSubtreeIfNeeded()
    let bar = try #require(scene.controller.root.statusBar)
    #expect(bar.openContextMenu(at: CGPoint(x: 1080, y: 12), animated: false))
    try scene.png().write(to: a933Shots.appending(path: "menu-right-click-\(theme).png"))

    // The Settings window at the page, with its sidebar: the page is built.
    let style = StyleModel(defaults: suite.settings.defaults)
    style.select(theme)
    let window = SettingsWindowController(style: style, drawsLights: true)
    window.model.page = .statusBar
    #expect(window.model.current.id == .statusBar)
    #expect(window.model.sidebar.joined().map(\.id).contains(.statusBar))
    try window.picture().write(to: a933Shots.appending(path: "settings-window-\(theme).png"))

    // The page, with the bar shown (whole, then as the window shows it), then hidden with a set of its own.
    try a933PagePicture(theme, settings: suite.settings, name: "page-all-\(theme).png", height: 1900)
    try a933PagePicture(theme, settings: suite.settings, name: "page-\(theme).png")
    suite.settings.show = false
    suite.settings.set(.changes, on: true)
    try a933PagePicture(theme, settings: suite.settings, name: "page-hidden-\(theme).png")
}

// MARK: - On a real engine (as `a919_`)

private final class A933Tokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func token(forHost hostID: String) throws -> String? { lock.withLock { tokens[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { lock.withLock { tokens[hostID] = token } }
}

private func a933Run(_ program: String, _ arguments: [String], in folder: URL) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: program)
    process.arguments = arguments
    process.currentDirectoryURL = folder
    let output = Pipe()
    process.standardOutput = output
    process.standardError = output
    try process.run()
    let text = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    process.waitUntilExit()
    try #require(process.terminationStatus == 0, "\(program) \(arguments.joined(separator: " ")): \(text)")
}

/// Waits until `condition` holds. Fails after 90 seconds, with `what`.
@MainActor
private func a933Eventually(_ what: String, _ condition: @MainActor () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(90)
    while !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record("not in 90 seconds: \(what)")
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(20))
    }
}

/// An app on its own Local engine in /tmp, in its dock window made by
/// `AppWindow` as `main.swift` makes it, its bar on settings of its own.
@MainActor
private final class A933Rig {
    let scratch = URL(fileURLWithPath: "/private/tmp/pw-a933-\(UUID().uuidString.prefix(8).lowercased())")
    let suite = "pitwall.test.a933.\(UUID().uuidString)"
    let app: AppModel
    let controller: DockWindowController
    let style: StyleModel
    let settings: StatusBarSettings
    var repo: URL { scratch.appendingPathComponent("repo") }

    init() throws {
        let bin = repoRoot.appendingPathComponent("engine/target/debug")
        let engine = bin.appendingPathComponent("pitwalld")
        let tool = bin.appendingPathComponent("pitwall")
        try #require(FileManager.default.isExecutableFile(atPath: engine.path), "\(engine.path) is missing. Run `cargo build` in engine/ first")
        try #require(FileManager.default.isExecutableFile(atPath: tool.path), "\(tool.path) is missing. Run `cargo build` in engine/ first")
        // A short root: the path of a Unix socket is at most 103 bytes.
        let root = scratch.appendingPathComponent("e")
        let repo = scratch.appendingPathComponent("repo")
        for folder in [repo, root.appendingPathComponent("state")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("# repo\n".utf8).write(to: repo.appendingPathComponent("README.md"))
        try a933Run("/usr/bin/git", ["init", "-q", "-b", "main"], in: repo)
        try a933Run("/usr/bin/git", ["add", "."], in: repo)
        try a933Run(
            "/usr/bin/git", ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "one"],
            in: repo)
        let program = scratch.appendingPathComponent("codex")
        let replay = repoRoot.appendingPathComponent("tests/codex-stream/replay_agent.py").path
        let wrapper = """
            #!/bin/sh
            for arg in "$@"; do
                if [ "$arg" = "features.multi_agent=false" ]; then
                    exec python3 '\(replay)' --fixture text --hub-ready --only-hub
                fi
            done
            exec python3 '\(replay)' --fixture config-read-two

            """
        try Data(wrapper.utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        try JSONSerialization.data(withJSONObject: ["agent_paths": ["codex": program.path]]).write(to: root.appendingPathComponent("state/settings.json"))
        setenv("SHELL", "/bin/sh", 1)
        let defaults = try #require(UserDefaults(suiteName: suite))
        let style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite + ".style")))
        self.style = style
        settings = StatusBarSettings(defaults: try #require(UserDefaults(suiteName: suite + ".bar")))
        let config = AppConfig(enginePath: engine, toolPath: tool, hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root)
        let (app, controller) = AppWindow.open(style: style, layouts: root.appendingPathComponent("dock")) { dock in
            AppModel(config: config, tokens: A933Tokens(), defaults: defaults, dock: dock)
        }
        self.app = app
        self.controller = controller
        // The bar of `AppWindow`, on this test's own settings.
        let dock = try #require(app.host as? DockAppHost)
        StatusBarPresenter.present(AppStatusSource.make(app: app, dock: dock, style: style, settings: settings), on: controller, openSettings: {})
        Theme.style = Theme.defaultStyle
        app.chat.windowIsKey = { true }
        app.appIsActive = { true }
    }

    var hostID: String { app.host.model.hosts.first?.id ?? "" }
    var bar: StatusBarView? { controller.root.statusBar }

    func item(_ id: StatusBarItem.ID) -> StatusBarItem? {
        bar?.shown.first { $0.item.id == id }?.item
    }

    func run(_ body: () async throws -> Void) async throws {
        do {
            try await app.start()
            try await a933Eventually("the host sent its organizations") { !self.app.work.sections.isEmpty }
            try await body()
        } catch {
            await stop()
            throw error
        }
        await stop()
    }

    private func stop() async {
        await app.stop()
        for name in [suite, suite + ".style", suite + ".bar"] { UserDefaults.standard.removePersistentDomain(forName: name) }
        try? FileManager.default.removeItem(at: scratch)
    }

    /// A picture of the window in `theme`, with the menu of `item` open
    /// (the right-click menu for nil). It must not wait.
    func picture(_ theme: String, menu item: StatusBarItem.ID?) throws {
        style.select(theme)
        Theme.style = style.tokens
        defer { Theme.style = Theme.defaultStyle }
        let root = controller.root
        root.layoutSubtreeIfNeeded()
        let bar = try #require(self.bar)
        if let item {
            #expect(bar.openMenu(of: item, animated: false))
        } else {
            #expect(bar.openContextMenu(at: CGPoint(x: root.bounds.width - 300, y: 12), animated: false))
        }
        try FileManager.default.createDirectory(at: a933Shots, withIntermediateDirectories: true)
        try Snapshotter.png(of: root, size: root.bounds.size).write(to: a933Shots.appending(path: "engine-\(item?.rawValue ?? "right-click")-\(theme).png"))
        bar.shownMenu?.close(animated: false)
    }
}

@MainActor @Test func a933_onARealEngineTheBarShowsTheWorkspacesMachineAndBranch() async throws {
    let rig = try A933Rig()
    try await rig.run {
        // Before any workspace: the machine, and no one waits.
        try await a933Eventually("the bar shows the machine") { rig.item(.host)?.text == "This Mac" }
        #expect(rig.item(.host)?.tooltip == "Running here, on this Mac" && rig.item(.host)?.tone == .ok)
        #expect(rig.item(.needsYou)?.text == "No one waits")

        let projectID = try await rig.app.work.openProject(atPath: rig.repo.path, onHost: rig.hostID)
        let workspaceID = try #require(await rig.app.work.newWorkspace(projectID: projectID, onHost: rig.hostID))
        try await a933Eventually("the new workspace is ready and selected") {
            rig.app.work.selected?.workspace.workspaceID == workspaceID && rig.app.work.selected?.workspace.state == .ready
        }
        let workspace = try #require(rig.app.work.selected?.workspace)
        try await a933Eventually("the bar shows the branch of the workspace") { rig.item(.branch)?.text == workspace.branch }
        #expect(!workspace.branch.isEmpty)
        #expect(rig.item(.branch)?.tooltip.hasPrefix("On \(workspace.branch), ") == true)
        #expect(rig.bar?.shown.first?.item.id == .host && rig.bar?.edge?.item.text == "This Mac")
        // The machine's menu lists the Mac of the engine, with its check.
        let bar = try #require(rig.bar)
        #expect(bar.openMenu(of: .host, animated: false))
        #expect(bar.shownMenu?.panel.rows.first?.spec.text == "This Mac" && bar.shownMenu?.panel.rows.first?.spec.selected == true)
        bar.shownMenu?.close(animated: false)
        // A click on the branch brings Changes forward.
        let dock = rig.controller.dock
        dock.change { $0.activate(DockReviewHost.panelID(.files)) }
        #expect(bar.shown.first { $0.item.id == .branch }?.accessibilityPerformPress() == true)
        #expect(dock.model.group(holding: DockReviewHost.panelID(.changes))?.active == DockReviewHost.panelID(.changes))

        for theme in ["graphite", "cursor", "clay"] {
            try rig.picture(theme, menu: .host)
            try rig.picture(theme, menu: .needsYou)
            try rig.picture(theme, menu: nil)
        }
    }
}

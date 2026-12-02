import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of part 25, card A2501 (CONTRACTS-25.md sections 4.3, 4.4 and 5):
// "Restart to update" in the status bar, with the web's words, its two rows,
// a newer update, and the version of About Bastion. Each test keeps the
// bar's settings in defaults of its own.

/// This Mac, and the 14.
private let a2501Machines = [AppStatusState.Machine(id: "local", name: "This Mac", isLocal: true), AppStatusState.Machine(id: "14", name: "14")]

/// How many times each block of an update ran.
@MainActor
private final class A2501Runs {
    var count: [String: Int] = [:]

    func block(_ name: String) -> () -> Void {
        { self.count[name, default: 0] += 1 }
    }
}

/// The state the app would have now, changed by a test between two renders.
@MainActor
private final class A2501Now {
    var state = AppStatusState()
}

/// The bar of a small dock window, on a state of the test and an
/// `AppUpdates` of its own, wired as the app wires them.
@MainActor
private final class A2501Rig {
    let suite = "a2501-\(UUID().uuidString)"
    let settings: StatusBarSettings
    let updates: AppUpdates
    let now: A2501Now
    let runs = A2501Runs()
    let scene: A905Scene
    let source: AppStatusSource

    init(machines: [AppStatusState.Machine] = a2501Machines) throws {
        settings = StatusBarSettings(defaults: try #require(UserDefaults(suiteName: suite)))
        let panels = [DockPanel(id: "list", title: "List", view: NSView()), DockPanel(id: "chat", title: "Chat", isWork: true, view: NSView())]
        scene = try A905Scene(theme: "graphite", panels: panels, layout: DockLayout.standard(left: ["list"], middle: ["chat"], right: [], bottom: []))
        let now = A2501Now()
        now.state.machines = machines
        now.state.hostID = machines.first?.id
        self.now = now
        let updates = AppUpdates()
        self.updates = updates
        var actions = AppStatusActions.none
        actions.restartNow = { updates.restartNow() }
        actions.restartWhenIdle = { updates.restartWhenIdle() }
        source = AppStatusSource(settings: settings, actions: actions, updates: updates) { now.state }
        scene.controller.statusBar = source
        scene.root.layoutSubtreeIfNeeded()
    }

    func finish() {
        bar?.shownMenu?.close(animated: false)
        scene.finish()
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    var bar: StatusBarView? { scene.controller.root.statusBar }

    /// The update as the bar draws it.
    var shown: StatusBarItem? {
        scene.root.layoutSubtreeIfNeeded()
        return bar?.shown.first { $0.item.id == .update }?.item
    }

    /// Opens the update's menu as a click does, and gives its rows.
    func openMenu() throws -> [StatusBarMenuRow] {
        let bar = try #require(bar)
        scene.root.layoutSubtreeIfNeeded()
        try #require(bar.openMenu(of: .update, animated: false))
        return bar.shownMenu?.panel.rows ?? []
    }

    /// A click on the row `id` of the update's menu.
    func press(_ id: String) throws {
        try #require(try openMenu().first { $0.spec.id == id }).press()
    }

    /// The workspaces at work on the machine `id` change, and the app renders.
    func work(_ id: String, _ count: Int) {
        if let index = now.state.machines.firstIndex(where: { $0.id == id }) { now.state.machines[index].working = count }
        source.refresh()
    }
}

@MainActor @Test func a2501_noUpdateNoItem() throws {
    let rig = try A2501Rig()
    defer { rig.finish() }
    #expect(!rig.source.items.contains { $0.id == .update })
    #expect(rig.bar?.shown.isEmpty == false && rig.shown == nil)
    #expect(rig.updates.version == nil)
    // With nothing ready, neither row has a block to run, and nothing waits.
    rig.updates.restartNow()
    rig.updates.restartWhenIdle()
    #expect(!rig.updates.waitsForIdle && rig.shown == nil)
    #expect(!AppStatusWords.items(AppStatusState(machines: a2501Machines, hostID: "local"), actions: .none).contains { $0.id == .update })
}

@MainActor @Test func a2501_theItemSaysTheWebWords() throws {
    let rig = try A2501Rig()
    defer { rig.finish() }
    rig.updates.ready(version: "13", install: rig.runs.block("13"))
    // The bar shows it at once: no render of the app was needed.
    let item = try #require(rig.shown)
    #expect(item.text == "Restart to update" && item.detail == "13" && item.tone == .accent)
    #expect(item.tooltip == "Bastion 13 is ready. Restart now, or when no agent works")
    #expect(item.figure == "13" && item.group == .app && item.click == nil)
    let menu = try #require(item.menu)
    #expect(menu.title == "Bastion 13 is ready" && menu.footer == nil)
    #expect(menu.rows.map(\.id) == ["now", "idle"])
    #expect(menu.rows.map(\.text) == ["Restart now", "Restart when idle"])
    #expect(menu.rows.map(\.detail) == ["Chats on 14 go on", "When no agent works on this Mac"])
    #expect(menu.rows.map(\.selected) == [false, false])
    #expect(menu.rows.allSatisfy { $0.tone == nil && $0.run != nil })
    // On the right, between the 5-hour window and the bell, as the catalog orders them.
    #expect(rig.bar?.right.items.map(\.item.id).contains(.update) == true)
    #expect(StatusBarCatalog.entry(.update).on)
    // Its menu opens above it with the same words.
    let rows = try rig.openMenu()
    #expect(rows.map(\.spec.text) == ["Restart now", "Restart when idle"])
    #expect(rows.map(\.spec.detail) == ["Chats on 14 go on", "When no agent works on this Mac"])
    #expect(rig.runs.count.isEmpty)

    // Every machine that is not this Mac goes on, in the order of the bar; with none, the chats do.
    func goOn(_ machines: [AppStatusState.Machine]) -> String? {
        var state = AppStatusState(machines: machines)
        state.update = AppStatusState.Update(version: "13")
        return AppStatusWords.update(state, .none)?.menu?.rows.first?.detail
    }
    let studio = AppStatusState.Machine(id: "studio", name: "Studio", state: .offline(""))
    #expect(goOn(a2501Machines + [studio]) == "Chats on 14 and Studio go on")
    #expect(goOn([a2501Machines[1], a2501Machines[0], studio, .init(id: "air", name: "Air")]) == "Chats on 14, Studio and Air go on")
    #expect(goOn([a2501Machines[0]]) == "Chats go on")
    #expect(goOn([]) == "Chats go on")
}

@MainActor @Test func a2501_restartNowRunsTheBlockOnce() throws {
    let rig = try A2501Rig()
    defer { rig.finish() }
    rig.updates.ready(version: "13", install: rig.runs.block("13"))
    try rig.press("now")
    #expect(rig.runs.count == ["13": 1])
    #expect(rig.bar?.shownMenu == nil)
    // The owner answered "Keep editing": the app stays, and so does the item.
    #expect(rig.shown?.text == "Restart to update" && rig.updates.version == "13")
    try rig.press("now")
    #expect(rig.runs.count == ["13": 2])
    // "Restart now" waits for nothing: an agent at work on this Mac does not hold it.
    rig.work("local", 2)
    try rig.press("now")
    #expect(rig.runs.count == ["13": 3] && !rig.updates.waitsForIdle)
}

@MainActor @Test func a2501_restartWhenIdleWaitsForThisMac() throws {
    let rig = try A2501Rig()
    defer { rig.finish() }
    rig.work("local", 1)
    rig.updates.ready(version: "13", install: rig.runs.block("13"))
    try rig.press("idle")
    #expect(rig.runs.count.isEmpty && rig.updates.waitsForIdle)
    // The row shows as chosen, in the item and in its menu.
    #expect(rig.shown?.menu?.rows.map(\.selected) == [false, true])
    #expect(try rig.openMenu().map(\.spec.selected) == [false, true])
    rig.bar?.shownMenu?.close(animated: false)

    // Another machine's chats run there: their work changes nothing.
    rig.work("14", 3)
    #expect(rig.runs.count.isEmpty && rig.updates.waitsForIdle)
    rig.work("local", 2)
    #expect(rig.runs.count.isEmpty)
    // This Mac at rest, the 14 still at work: the block runs, once.
    rig.work("local", 0)
    #expect(rig.runs.count == ["13": 1])
    #expect(!rig.updates.waitsForIdle && rig.shown?.menu?.rows.map(\.selected) == [false, false])
    // A quit cancelled: the item stays, and work that comes and goes runs nothing more.
    rig.work("local", 1)
    rig.work("local", 0)
    rig.source.refresh()
    #expect(rig.runs.count == ["13": 1] && rig.shown != nil)
}

@MainActor @Test func a2501_restartWhenIdleAtOnceWhenIdle() throws {
    let rig = try A2501Rig()
    defer { rig.finish() }
    rig.work("14", 3)
    rig.updates.ready(version: "13", install: rig.runs.block("13"))
    try rig.press("idle")
    #expect(rig.runs.count == ["13": 1])
    #expect(!rig.updates.waitsForIdle && rig.shown?.menu?.rows.map(\.selected) == [false, false])

    // With no Local engine, nothing works on this Mac.
    let alone = AppUpdates()
    let runs = A2501Runs()
    alone.ready(version: "13", install: runs.block("13"))
    alone.restartWhenIdle()
    #expect(runs.count == ["13": 1])
    #expect(AppStatusState(machines: [a2501Machines[1]]).localWorking == 0)
}

@MainActor @Test func a2501_aNewerUpdateReplacesTheReadyOne() throws {
    let rig = try A2501Rig()
    defer { rig.finish() }
    rig.updates.ready(version: "13", install: rig.runs.block("13"))
    #expect(rig.shown?.detail == "13")
    rig.updates.ready(version: "14", install: rig.runs.block("14"))
    let item = try #require(rig.shown)
    #expect(item.detail == "14" && item.menu?.title == "Bastion 14 is ready" && item.tooltip == "Bastion 14 is ready. Restart now, or when no agent works")
    #expect(rig.updates.version == "14")
    try rig.press("now")
    #expect(rig.runs.count == ["14": 1])

    // A newer one while "Restart when idle" waits: the wait stays, and the newer block runs at rest.
    rig.work("local", 1)
    try rig.press("idle")
    rig.updates.ready(version: "15", install: rig.runs.block("15"))
    #expect(rig.updates.waitsForIdle && rig.shown?.detail == "15" && rig.shown?.menu?.rows.map(\.selected) == [false, true])
    rig.work("local", 0)
    #expect(rig.runs.count == ["14": 1, "15": 1])
}

@Test func a2501_aHandBuildDoesNotLookByItself() {
    #expect(!AppUpdates.looksByItself(bundleVersion: "0"))
    #expect(!AppUpdates.looksByItself(bundleVersion: ""))
    #expect(AppUpdates.looksByItself(bundleVersion: "1"))
    #expect(AppUpdates.looksByItself(bundleVersion: "13"))
}

@Test func a2501_theVersionLine() {
    #expect(AppUpdates.versionLine(bundleVersion: "13", engineBuild: "c4104cf2de7c") == "13 (c4104cf2de7c)")
    #expect(AppUpdates.versionLine(bundleVersion: "13", engineBuild: nil) == "13")
    #expect(AppUpdates.versionLine(bundleVersion: "13", engineBuild: "") == "13")
    #expect(AppUpdates.versionLine(bundleVersion: "0", engineBuild: "c4104cf2de7c") == "0 (c4104cf2de7c)")
}

/// The bottom of the fixture's window in `theme`, with the update's menu
/// open: from a little above the menu down to the bar, the whole width.
@MainActor
private func a2501Strip(_ theme: String, settings: StatusBarSettings, update: StatusBarItem) throws -> CGImage {
    let scene = try A905Scene(theme: theme)
    defer { scene.finish() }
    scene.controller.statusBar = StatusBarSample(items: Fixture.statusBarItems { _ in } + [update], settings: settings)
    scene.root.layoutSubtreeIfNeeded()
    let bar = try #require(scene.controller.root.statusBar)
    #expect(bar.shown.map(\.item.id) == [.host, .branch, .checks, .servers, .needsYou, .cursor, .model, .usage, .update, .notifications], "\(theme)")
    #expect(bar.right.items.first { $0.item.id == .update }?.text.string == "Restart to update", "\(theme)")
    try #require(bar.openMenu(of: .update, animated: false))
    let menu = try #require(bar.shownMenu)
    #expect(menu.panel.rows.map(\.spec.text) == ["Restart now", "Restart when idle"], "\(theme)")
    // The menu sits above the item, inside the window.
    let anchor = try #require(bar.shown.first { $0.item.id == .update })
    #expect(menu.cardFrame.maxY < anchor.convert(anchor.bounds, to: scene.root).minY && menu.cardFrame.maxX <= scene.root.bounds.width, "\(theme)")
    let png = try scene.png()
    let whole = try #require(NSBitmapImageRep(data: png)?.cgImage)
    let scale = CGFloat(whole.height) / scene.root.bounds.height
    let top = max(0, menu.cardFrame.minY - 24) * scale
    return try #require(whole.cropping(to: CGRect(x: 0, y: top, width: CGFloat(whole.width), height: CGFloat(whole.height) - top)))
}

@MainActor @Test func a2501_theFixtureBarShowsTheItem() throws {
    let item = try #require(Fixture.statusBarUpdate)
    // The web's sample (`items.tsx`, `update`), word for word.
    #expect(item.id == .update && item.text == "Restart to update" && item.detail == "0.5.1" && item.tone == .accent)
    #expect(item.tooltip == "Bastion 0.5.1 is ready. Restart now, or when no agent works")
    #expect(item.figure == "0.5.1")
    let menu = try #require(item.menu)
    #expect(menu.title == "Bastion 0.5.1 is ready")
    #expect(menu.rows.map(\.id) == ["now", "idle"])
    #expect(menu.rows.map(\.text) == ["Restart now", "Restart when idle"])
    #expect(menu.rows.map(\.detail) == ["Chats on Home Mac go on", "When no agent works on this Mac"])

    // The pictures: the fixture's bar with the item, and its menu open, in Graphite then Notion.
    let suite = "a2501-\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let settings = StatusBarSettings(defaults: try #require(UserDefaults(suiteName: suite)))
    let strips = try ["graphite", "notion"].map { try a2501Strip($0, settings: settings, update: item) }
    let width = strips.map(\.width).max() ?? 0
    let height = strips.reduce(0) { $0 + $1.height }
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let alpha = CGImageAlphaInfo.premultipliedLast.rawValue
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: alpha))
    var top = height
    for strip in strips {
        top -= strip.height
        context.draw(strip, in: CGRect(x: 0, y: top, width: strip.width, height: strip.height))
    }
    let picture = try #require(context.makeImage())
    let png = try #require(NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]))
    try png.write(to: shotsDir.appendingPathComponent("a2501-update.png"))
}

import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A941: the Appearance page of Settings, and what its values do: "Counts on tabs" on the dock's
// tabs, and "Motion" wherever the app moves. Each test keeps its values in defaults of its own. The app's values
// and the Mac's "Reduce motion" are read by every view, also those of the tests that run at the same time: a test
// puts its own in front and the app's back with no wait in between (`using`).

private let shots = URL(fileURLWithPath: "/tmp/a941-shots", isDirectory: true)

/// Values in defaults of their own, gone at `finish()`.
@MainActor
private final class A941Values {
    let suite = "a941-\(UUID().uuidString)"
    let defaults: UserDefaults
    let settings: AppearanceSettings

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        settings = AppearanceSettings(defaults: defaults)
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
}

/// `body` with `settings` as the app's values and, when given, `reduces` as the Mac's "Reduce motion"; the app's
/// own back after, at once.
@MainActor
private func using<T>(_ settings: AppearanceSettings, reduces: Bool? = nil, _ body: () throws -> T) rethrows -> T {
    let app = AppearanceSettings.current
    let system = Motion.systemReduces
    AppearanceSettings.current = settings
    if let reduces { Motion.systemReduces = { reduces } }
    defer {
        AppearanceSettings.current = app
        Motion.systemReduces = system
    }
    return try body()
}

/// True when a layer under `view` turns (the arc of an agent at work, of a running check or step).
@MainActor
private func turns(_ view: NSView) -> Bool {
    (view.layer.map(turns) ?? false) || view.subviews.contains { turns($0) }
}

@MainActor
private func turns(_ layer: CALayer) -> Bool {
    layer.animation(forKey: "turn") != nil || (layer.sublayers ?? []).contains { turns($0) }
}

private func write(_ png: Data, _ name: String) throws {
    try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
    try png.write(to: shots.appendingPathComponent(name))
    try png.write(to: shotsDir.appendingPathComponent(name))
}

@MainActor @Test func a941_theValuesAreTheWebsUntilChangedAndLiveInTheirOwnKeys() throws {
    let values = try A941Values()
    defer { values.finish() }
    let settings = values.settings
    #expect(settings.tabCounts && settings.motion == .system)
    #expect(values.defaults.object(forKey: "settings.appearance.tabCounts") == nil && values.defaults.object(forKey: "settings.appearance.motion") == nil)
    settings.tabCounts = false
    settings.motion = .less
    #expect(values.defaults.object(forKey: "settings.appearance.tabCounts") as? Bool == false)
    #expect(values.defaults.string(forKey: "settings.appearance.motion") == "less")
    let again = AppearanceSettings(defaults: values.defaults)
    #expect(!again.tabCounts && again.motion == .less)
    // A value the page does not know reads as the web's.
    values.defaults.set("wobbly", forKey: "settings.appearance.motion")
    #expect(again.motion == .system)
}

@MainActor @Test func a941_motionSystemFollowsTheMacLessNeverMovesFullAlwaysDoes() throws {
    // The rule, for each choice and each value of the Mac's "Reduce motion".
    #expect(Motion.moves(.system, systemReduces: false) && !Motion.moves(.system, systemReduces: true))
    #expect(!Motion.moves(.less, systemReduces: false) && !Motion.moves(.less, systemReduces: true))
    #expect(Motion.moves(.full, systemReduces: false) && Motion.moves(.full, systemReduces: true))
    #expect(Motion.Choice.allCases.map(\.rawValue) == ["system", "less", "full"])

    // The helper reads the app's choice and the Mac's setting at the moment it is asked.
    let values = try A941Values()
    defer { values.finish() }
    using(values.settings, reduces: true) {
        #expect(!Motion.moves)
        values.settings.motion = .full
        #expect(Motion.moves)
        values.settings.motion = .less
        #expect(!Motion.moves)
    }
    values.settings.motion = .system
    using(values.settings, reduces: false) {
        #expect(Motion.moves)
        values.settings.motion = .less
        #expect(!Motion.moves)
    }
}

@MainActor @Test func a941_lessMeansNoTravelEverywhereTheHelperIsAsked() throws {
    let values = try A941Values()
    defer { values.finish() }
    let tokens = StyleTokens.of("graphite")
    let style = StyleModel(defaults: values.defaults)
    let pending = ChecksDrawerModel.make(
        pullRequest: PullRequestInfo(
            number: 7, url: "https://github.com/a/b/pull/7", state: .open, checks: [CheckInfo(name: "build", state: .pending)], pending: 1),
        error: "")
    let list = [
        OrganizationSection(
            id: "o", name: "Home",
            projects: [
                ProjectSection(
                    id: "p", name: "fitfight", isGit: true,
                    rows: [WorkspaceRow(id: "w", name: "Standings tie-break", branch: "bern/standings", status: .settingUp, detail: "", portBase: 3000)])
            ])
    ]
    // Less, and System with the Mac's "Reduce motion": nothing travels. System without it, and Full even with it: as before.
    let cases: [(Motion.Choice, Bool, Bool)] = [(.less, false, false), (.system, true, false), (.system, false, true), (.full, true, true)]
    for (choice, reduces, moves) in cases {
        values.settings.motion = choice
        using(values.settings, reduces: reduces) {
            let label = "\(choice) with Reduce motion \(reduces)"
            #expect(Motion.moves == moves, "\(label)")
            // The arc of a chat at work on its tab.
            #expect(turns(DockTabSpinner(tokens: tokens)) == moves, "the tab, \(label)")
            // The arc of a step that runs in a dialog.
            #expect(turns(DialogMark(.run, name: "Engine")) == moves, "a dialog, \(label)")
            // The arc of a check that runs, in the Checks drawer.
            let checks = ChecksDrawerView(model: pending)
            _ = host(checks, size: NSSize(width: 320, height: 200))
            #expect(turns(checks) == moves, "the checks, \(label)")
            // The arc of a workspace that sets up, in the list of workspaces.
            let workspaces = WorkspaceListView(sections: list, selectedWorkspaceID: "w")
            _ = host(workspaces, size: NSSize(width: 260, height: 300))
            #expect(turns(workspaces) == moves, "the list of workspaces, \(label)")
            // The command bar's toast: it leaves at once when nothing moves, else it fades out first.
            let room = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
            _ = host(room, size: room.frame.size)
            let toast = PaletteToastView(text: "Copied", style: style)
            room.addSubview(toast)
            toast.place(in: room.bounds)
            toast.disappear()
            #expect((toast.superview != nil) == moves, "the toast, \(label)")
        }
    }

    // The command bar: it comes in moving only when things move.
    for (choice, reduces, moves) in [(Motion.Choice.less, false, false), (.full, true, true)] {
        values.settings.motion = choice
        try using(values.settings, reduces: reduces) {
            let scene = try A905Scene(theme: "graphite")
            defer { scene.finish() }
            let palette = scene.controller.palette
            palette.open(">", animated: true)
            let card = try #require(palette.card)
            #expect((card.layer?.animation(forKey: "appear") != nil) == moves, "\(choice)")
            palette.close()
        }
    }
}

@MainActor @Test func a941_countsOnTabsOffTakesTheCountsOfChangesAndChecksAway() throws {
    let values = try A941Values()
    defer { values.finish() }
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = scene.dock
    dock.setAside("3", of: "changes")
    dock.setAside("4/5", of: "checks")
    let tools = try #require(dock.model.group(holding: "changes"))
    func widths() throws -> [String: CGFloat] {
        scene.root.layoutSubtreeIfNeeded()
        let group = try #require(dock.model.group(holding: "changes"))
        let rects = dock.tabRects(of: group.id)
        var widths: [String: CGFloat] = [:]
        for (index, id) in group.tabs.enumerated() where rects.indices.contains(index) { widths[id] = rects[index].width }
        let terminals = try #require(dock.model.group(holding: "term:t-tests"))
        let terminalRects = dock.tabRects(of: terminals.id)
        for (index, id) in terminals.tabs.enumerated() where terminalRects.indices.contains(index) { widths[id] = terminalRects[index].width }
        return widths
    }
    let tokens = scene.style.tokens
    let art = DockTabArt(tokens: tokens)
    let changes = try #require(dock.panel("changes"))
    let checks = try #require(dock.panel("checks"))
    func bare(_ panel: DockPanel) -> DockPanel {
        var panel = panel
        panel.aside = nil
        return panel
    }
    let terminal = try #require(dock.panel("term:t-tests"))

    // On, as the web starts: each count beside its tab's name.
    let on = try using(values.settings) { try widths() }
    let onShot = try using(values.settings) { try Snapshotter.png(of: scene.root, size: scene.root.bounds.size) }
    try write(onShot, "a941-tabs-counts-on.png")
    #expect(tools.tabs.contains("changes") && tools.tabs.contains("checks"))

    // Off: the dock lays its tabs out again at once, with no count on Changes and Checks; a terminal keeps its machine.
    let off = try using(values.settings) {
        values.settings.tabCounts = false
        #expect(art.width(of: changes, front: false) == art.width(of: bare(changes), front: false))
        #expect(art.width(of: checks, front: true) == art.width(of: bare(checks), front: true))
        #expect(terminal.aside != nil && art.width(of: terminal, front: false) > art.width(of: bare(terminal), front: false))
        let off = try widths()
        try write(try Snapshotter.png(of: scene.root, size: scene.root.bounds.size), "a941-tabs-counts-off.png")
        return off
    }
    #expect(try #require(off["changes"]) < (try #require(on["changes"])) - 4)
    #expect(try #require(off["checks"]) < (try #require(on["checks"])) - 10)
    #expect(off["files"] == on["files"])
    #expect(off["term:t-tests"] == on["term:t-tests"] && off["term:t-zsh"] == on["term:t-zsh"])
    // The panels keep their counts: back on, they are there again, as before.
    #expect(dock.panel("changes")?.aside == "3" && dock.panel("checks")?.aside == "4/5")
    let back = try using(values.settings) {
        values.settings.tabCounts = true
        return try widths()
    }
    #expect(back == on)
}

// The page.

/// A Settings window that never comes on the screen, on its own defaults, with the Appearance page built on
/// `values`, and the other pages as `built` says.
@MainActor
private final class A941Window {
    let suite = "a941-style-\(UUID().uuidString)"
    let style: StyleModel
    let controller: SettingsWindowController
    var model: SettingsModel { controller.model }

    init(_ values: A941Values, theme: String = "graphite", built: Set<SettingsPageID> = [.theme, .shortcuts]) throws {
        _ = NSApplication.shared
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        let groups = SettingsPage.groups.map { group in
            group.map { page -> SettingsPage in
                if page.id == .appearance { return .appearance(settings: values.settings) }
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

    /// The window as a PNG once SwiftUI took in the changes, kept in `/tmp/a941-shots/` and in `shotsDir`.
    @discardableResult
    func shot(_ name: String) throws -> Data {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
        let png = try controller.picture()
        try write(png, name)
        return png
    }
}

@MainActor @Test func a941_thePageIsInTheSidebarInTheWebsPlaceAndTheSearchFindsItsRows() throws {
    #expect(SettingsPage.appearance.isBuilt)
    #expect(SettingsPage.appearance.label == "Appearance" && SettingsPage.appearance.category == "Appearance")
    #expect(SettingsPage.groups[1].first?.id == .appearance)

    let values = try A941Values()
    defer { values.finish() }
    let window = try A941Window(values)
    defer { window.finish() }
    let model = window.model
    // First in its group, before Theme; and the window opens at it, as the web's.
    #expect(model.sidebar.map { $0.map(\.id) } == [[.appearance, .theme], [.shortcuts]])
    #expect(model.current.id == .appearance)
    let every = try A941Window(values, built: Set(SettingsPageID.allCases))
    defer { every.finish() }
    #expect(every.model.sidebar.joined().map(\.id).prefix(4) == [.account, .usage, .appearance, .theme])

    // Its rows, in the web's order and words.
    let rows = model.pageRows.filter { $0.page.id == .appearance }.map(\.row)
    #expect(rows.map(\.id) == ["appearance.layout", "appearance.chatSize", "appearance.tabCounts", "appearance.motion"])
    #expect(rows.map(\.label) == ["Layout", "Chat text size", "Counts on tabs", "Motion"])
    #expect(rows.map(\.description) == [
        "How pages are built. Notion draws them in Notion's style: clean rows, tags, callouts and toggles, with few boxes.", nil, "The number of changed files and passed checks, beside the name of their tab.", "Menus and folding groups move for a moment when they open.",
    ])
    // The search finds each by its label, and Motion by the web's keywords.
    for row in rows {
        model.query = row.label
        let found = try #require(model.results?.first { $0.page.id == .appearance }, "\(row.label)")
        #expect(found.rows.map(\.id).contains(row.id), "\(row.label)")
    }
    model.query = "reduce"
    #expect(model.results?.map(\.page.id) == [.appearance] && model.results?.first?.rows.map(\.label) == ["Motion"])
    model.query = "animation"
    #expect(model.results?.first?.rows.map(\.label) == ["Motion"])
    try window.shot("a941-search-reduce.png")
    model.query = ""
}

/// The runs of the switch's blue down the column `x` of `png`: one for each switch that is on.
@MainActor
private func blueRuns(_ png: Data, x: CGFloat) -> Int {
    var runs = 0
    var inside = false
    for y in stride(from: SettingsMetrics.header, through: SettingsMetrics.height - 1, by: 1) {
        let blue = close(Snapshotter.color(in: png, at: NSPoint(x: x, y: y)), SettingsMetrics.blue.color(), tolerance: 6)
        if blue, !inside { runs += 1 }
        inside = blue
    }
    return runs
}

@MainActor @Test func a941_thePageDrawsItsRowsAndValuesInEachTheme() throws {
    let values = try A941Values()
    defer { values.finish() }
    // Left of the knob of a switch that is on: its blue.
    let x = SettingsMetrics.side + SettingsMetrics.pageWidth - SettingsMetrics.pageInset - SettingsMetrics.switchWidth + 5
    for theme in ["graphite", "cursor", "clay"] {
        let window = try A941Window(values, theme: theme)
        defer { window.finish() }
        window.model.page = .theme
        try window.shot("a941-theme-\(theme).png")
        window.model.page = .appearance
        let png = try window.shot("a941-appearance-\(theme).png")
        // "Counts on tabs" on, as the web starts.
        #expect(blueRuns(png, x: x) == 1, "\(theme)")
        let tokens = window.style.tokens
        #expect(close(Snapshotter.color(in: png, at: NSPoint(x: SettingsMetrics.side + 8, y: SettingsMetrics.height - 8)), tokens.sheet.color()))
        #expect(inkShare(of: png, background: tokens.sheet.color()) > 0.005, "\(theme)")
    }
    // A change shows at once.
    let window = try A941Window(values)
    defer { window.finish() }
    values.settings.motion = .less
    values.settings.tabCounts = false
    let png = try window.shot("a941-appearance-changed.png")
    #expect(blueRuns(png, x: x) == 0)
}

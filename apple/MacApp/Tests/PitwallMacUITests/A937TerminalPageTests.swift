import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of card A937: the Terminal page of the Settings window, and what its
// settings do to the terminals of the dock. Every test keeps the settings in
// defaults of its own; the pictures go to /tmp/a937-shots.

private let a937Shots: URL = {
    let url = URL(fileURLWithPath: "/tmp/a937-shots")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}()

/// Terminal settings on defaults of their own, the same each time `reopen` is asked.
@MainActor
private final class A937Store {
    let suite = "a937-\(UUID().uuidString)"
    let defaults: UserDefaults
    let settings: TerminalSettings

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        settings = TerminalSettings(defaults: defaults)
    }

    /// The settings as a new run of the app reads them.
    func reopen() -> TerminalSettings { TerminalSettings(defaults: defaults) }

    func finish() { UserDefaults.standard.removePersistentDomain(forName: suite) }
}

/// A terminal tab of the dock in a window that is never shown, fed with some lines, following `settings`.
@MainActor
private func terminalTab(_ settings: TerminalSettings, style: StyleModel, size: NSSize = NSSize(width: 640, height: 300)) -> (DockTerminalView, NSWindow) {
    let view = DockTerminalView(feed: Data("standings-tie-break git:(main) npm test\r\n  ✓ ties share a place\r\n$ ".utf8), style: style)
    view.settings = settings
    let window = host(view, size: size)
    return (view, window)
}

/// The SwiftTerm view under a surface, which takes the mouse.
@MainActor
private func terminalView(_ surface: SwiftTermSurface) throws -> NSView {
    try #require(surface.subviews.first { !($0 is TerminalYieldBanner) })
}

@MainActor
private func mouseUp(on surface: SwiftTermSurface) throws {
    let view = try terminalView(surface)
    let window = try #require(view.window)
    let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    let event = try #require(
        NSEvent.mouseEvent(
            with: .leftMouseUp, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
            clickCount: 1, pressure: 0))
    view.mouseUp(with: event)
}

@MainActor @Test func a937_theStoreHasTheWebsRowsAndFirstValuesAndKeepsAChangeOnItsDefaults() throws {
    let store = try A937Store()
    defer { store.finish() }
    let settings = store.settings
    // The web's rows of the section `terminal` that the Mac has, in its order, with its controls and choices.
    #expect(TerminalSettings.rows.map(\.label) == ["Font size", "Cursor", "Blinking cursor", "Copy on select"])
    #expect(TerminalSettings.rows.map(\.key) == ["settings.terminal.size", "settings.terminal.cursor", "settings.terminal.blink", "settings.terminal.copyOnSelect"])
    #expect(TerminalSettings.size.control == .menu && TerminalSettings.cursor.control == .segmented)
    #expect(TerminalSettings.blink.control == .toggle && TerminalSettings.copyOnSelect.control == .toggle)
    #expect(TerminalSettings.size.choices.map(\.label) == ["12 px", "12.5 px", "13 px", "14 px"])
    #expect(TerminalSettings.size.choices.map(\.note) == [nil, "Default", nil, nil])
    #expect(TerminalSettings.cursor.choices.map(\.label) == ["Block", "Bar", "Underline"])
    // The web's first values; the dock's own size and rows of 20 at 12.5.
    #expect(TerminalSettings.rows.map { settings.value($0) } == ["12.5", "block", "true", "false"])
    #expect(settings.fontSize == Theme.Code.terminalSize && settings.lineHeight == Theme.Code.terminalLineHeight)
    #expect(settings.cursor == .block && settings.blinks && !settings.copiesOnSelect)
    #expect(store.defaults.object(forKey: TerminalSettings.size.key) == nil, "nothing is saved before a change")

    // The rows of each size: the web's `leading`, the size times 1.6, rounded.
    var heights: [CGFloat] = []
    for size in ["12", "12.5", "13", "14"] {
        #expect(settings.set(TerminalSettings.size, to: size))
        heights.append(settings.lineHeight)
    }
    #expect(heights == [19, 20, 21, 22])

    // A value that a row does not take changes nothing.
    var told = 0
    let observer = NotificationCenter.default.addObserver(forName: TerminalSettings.didChange, object: settings, queue: nil) { _ in
        MainActor.assumeIsolated { told += 1 }
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    for (row, value) in [(TerminalSettings.size, "15"), (TerminalSettings.cursor, "beam"), (TerminalSettings.blink, "yes"), (TerminalSettings.copyOnSelect, "")] {
        #expect(!settings.set(row, to: value), "\(row.id) \(value)")
    }
    #expect(told == 0)
    // Each change is told once, at once; the same value again is no change.
    #expect(settings.set(TerminalSettings.cursor, to: "bar"))
    #expect(settings.set(TerminalSettings.blink, to: "false"))
    #expect(settings.set(TerminalSettings.copyOnSelect, to: "true"))
    #expect(settings.set(TerminalSettings.copyOnSelect, to: "true"))
    #expect(told == 3)
    #expect(store.defaults.string(forKey: "settings.terminal.size") == "14")
    #expect(store.defaults.string(forKey: "settings.terminal.cursor") == "bar")
    #expect(store.defaults.object(forKey: "settings.terminal.blink") as? Bool == false)
    #expect(store.defaults.object(forKey: "settings.terminal.copyOnSelect") as? Bool == true)

    // Read again on the same defaults, as after a restart.
    let again = store.reopen()
    #expect(TerminalSettings.rows.map { again.value($0) } == ["14", "bar", "false", "true"])
    #expect(again.fontSize == 14 && again.lineHeight == 22 && again.cursor == .bar && !again.blinks && again.copiesOnSelect)
    // A saved value that the row does not take reads as the first one.
    store.defaults.set("99", forKey: TerminalSettings.size.key)
    store.defaults.set("beam", forKey: TerminalSettings.cursor.key)
    #expect(store.reopen().value(TerminalSettings.size) == "12.5" && store.reopen().cursor == .block)
}

@MainActor @Test func a937_eachSettingShowsOnEveryOpenTerminalAtOnce() throws {
    let store = try A937Store()
    defer { store.finish() }
    let styleSuite = "a937-style-\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: styleSuite) }
    let style = StyleModel(defaults: try #require(UserDefaults(suiteName: styleSuite)))
    let settings = store.settings
    let (first, firstWindow) = terminalTab(settings, style: style)
    let (second, secondWindow) = terminalTab(settings, style: style, size: NSSize(width: 480, height: 260))
    _ = (firstWindow, secondWindow)
    let surface = first.surface
    #expect(surface.rows == Int(surface.frame.height / 20))
    #expect(surface.cursor == (.block, true))
    var told: [TerminalSizeRule.Size] = []
    surface.onResize = { told.append(TerminalSizeRule.Size(cols: $0, rows: $1)) }
    let before = TerminalSizeRule.Size(cols: surface.cols, rows: surface.rows)

    // The font size: rows of 22 and fewer columns, on both terminals, told once as the new grid.
    #expect(settings.set(TerminalSettings.size, to: "14"))
    #expect(surface.rows == Int(surface.frame.height / 22))
    #expect(second.surface.rows == Int(second.surface.frame.height / 22))
    #expect(surface.cols < before.cols)
    #expect(told == [TerminalSizeRule.Size(cols: surface.cols, rows: surface.rows)])
    #expect(trimmed(surface.screenLines()).contains("  ✓ ties share a place"), "the text stays")
    // Another setting is no new grid.
    #expect(settings.set(TerminalSettings.blink, to: "false"))
    #expect(told.count == 1)
    #expect(settings.set(TerminalSettings.size, to: "12"))
    #expect(surface.rows == Int(surface.frame.height / 19))
    #expect(told.count == 2 && told.last == TerminalSizeRule.Size(cols: surface.cols, rows: surface.rows))

    // The cursor: its shape and its blinking, on both terminals.
    #expect(surface.cursor == (.block, false))
    #expect(settings.set(TerminalSettings.cursor, to: "bar"))
    #expect(surface.cursor == (.bar, false) && second.surface.cursor == (.bar, false))
    #expect(settings.set(TerminalSettings.blink, to: "true"))
    #expect(settings.set(TerminalSettings.cursor, to: "underline"))
    #expect(surface.cursor == (.underline, true) && second.surface.cursor == (.underline, true))

    // Copy on select: off, a selection stays where it is; on, the button coming up copies it.
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("a937-\(UUID().uuidString)"))
    defer { pasteboard.releaseGlobally() }
    pasteboard.clearContents()
    surface.selectionPasteboard = pasteboard
    surface.selectAll()
    try mouseUp(on: surface)
    #expect(pasteboard.string(forType: .string) == nil)
    #expect(settings.set(TerminalSettings.copyOnSelect, to: "true"))
    #expect(surface.copiesOnSelect && second.surface.copiesOnSelect)
    surface.selectAll()
    try mouseUp(on: surface)
    #expect(pasteboard.string(forType: .string)?.contains("ties share a place") == true)

    // A terminal made later, on settings read again from the same defaults, starts with them.
    let (later, laterWindow) = terminalTab(store.reopen(), style: style)
    _ = laterWindow
    #expect(later.surface.rows == Int(later.surface.frame.height / 19))
    #expect(later.surface.cursor == (.underline, true) && later.surface.copiesOnSelect)
}

@MainActor @Test func a937_aNewFontSizeGivesANewGridThatReachesTheScriptedHostOnce() async throws {
    let store = try A937Store()
    defer { store.finish() }
    let bench = try await A713Bench(terminals: [("t-1", TerminalSizeRule.Size(cols: 80, rows: 24))])
    try await bench.untilLive(1)
    let surface = try #require(bench.app.surface(of: "t-1"))
    let fitted = try bench.grid("t-1")
    try await a35Until("the host has the size of the view") { await bench.host.size(of: "t-1") == fitted }
    try await bench.settle()
    // The tab follows the test's settings: the same first values, so no new grid.
    var view: NSView? = surface
    while let at = view, !(at is DockSurfaceView) { view = at.superview }
    let tab = try #require(view as? DockSurfaceView)
    tab.settings = store.settings
    try await bench.settle()
    let sent = await bench.host.resizes(of: "t-1")
    #expect(try bench.grid("t-1") == fitted)

    #expect(store.settings.set(TerminalSettings.size, to: "14"))
    let bigger = try bench.grid("t-1")
    #expect(bigger != fitted && bigger.rows < fitted.rows)
    try await a35Until("the host has the new grid") { await bench.host.size(of: "t-1") == bigger }
    try await bench.settle()
    #expect(await bench.host.resizes(of: "t-1") == sent + [bigger], "one resize, the new grid")
    // The cursor and Copy on select send nothing.
    #expect(store.settings.set(TerminalSettings.cursor, to: "bar"))
    #expect(store.settings.set(TerminalSettings.copyOnSelect, to: "true"))
    try await bench.settle()
    #expect(await bench.host.resizes(of: "t-1") == sent + [bigger])

    // At the size of another device, a new font keeps that grid and sends nothing (A918's rule: no stand-in).
    let phone = TerminalSizeRule.Size(cols: 40, rows: 12)
    await bench.host.resizeByOtherDevice("t-1", to: phone)
    try await a35Until("the view yields to the phone") { surface.isYielded }
    try await bench.settle()
    let held = await bench.host.resizes(of: "t-1")
    #expect(store.settings.set(TerminalSettings.size, to: "12"))
    try await bench.settle()
    #expect(try bench.grid("t-1") == phone && surface.isYielded)
    #expect(await bench.host.resizes(of: "t-1") == held)
    await bench.stop()
}

@MainActor @Test func a937_thePageIsInTheWebsPlaceAndTheSearchFindsEachRow() throws {
    let suite = "a937-window-\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
    let controller = SettingsWindowController(style: style, drawsLights: true)
    let model = controller.model
    #expect(SettingsPage.terminal.isBuilt)
    // In the group of Theme, after it, and every built page in the web's order (other cards build theirs too).
    let group = try #require(model.sidebar.first { $0.contains { $0.id == .terminal } })
    #expect(group.contains { $0.id == .theme })
    let order = model.sidebar.joined().compactMap { page in SettingsPageID.allCases.firstIndex(of: page.id) }
    #expect(order == order.sorted())
    model.page = .terminal
    #expect(model.current.id == .terminal)

    // The search finds each row by its label, under the page.
    for row in TerminalSettings.rows {
        model.query = row.label
        let found = try #require(model.results?.first { $0.page.id == .terminal })
        #expect(found.rows.map(\.label).contains(row.label), "\(row.label)")
    }
    model.query = "blinking"
    #expect(model.results?.first { $0.page.id == .terminal }?.rows.map(\.label) == ["Blinking cursor"])
    model.query = "terminal"
    #expect(model.results?.first { $0.page.id == .terminal }?.rows.count == 4)

    // The pictures: the page in the window, in three themes; and the search.
    for theme in ["graphite", "cursor", "clay"] {
        style.select(theme)
        model.query = ""
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
        try controller.picture().write(to: a937Shots.appendingPathComponent("terminal-page-\(theme).png"))
    }
    style.select("graphite")
    model.query = "cursor"
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    try controller.picture().write(to: a937Shots.appendingPathComponent("terminal-search-cursor.png"))
}

@MainActor @Test func a937_thePageShowsTheValuesAndItsControlsChangeThem() throws {
    let store = try A937Store()
    defer { store.finish() }
    let suite = "a937-page-\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
    let model = SettingsModel(style: style)
    #expect(store.settings.set(TerminalSettings.size, to: "14"))
    #expect(store.settings.set(TerminalSettings.cursor, to: "underline"))
    #expect(store.settings.set(TerminalSettings.blink, to: "false"))
    #expect(store.settings.set(TerminalSettings.copyOnSelect, to: "true"))
    let size = NSSize(width: SettingsMetrics.width - SettingsMetrics.side, height: 300)
    let page = NSHostingView(rootView: TerminalPageView(model: model, settings: store.settings).background(Color(style.tokens.sheet)))
    _ = host(page, size: size)
    let png = try Snapshotter.png(of: page, size: size)
    try png.write(to: a937Shots.appendingPathComponent("terminal-page-changed-graphite.png"))
    // The switch of Copy on select is on: the blue of the window's switches, at the right of its row.
    let tokens = style.tokens
    let right = SettingsMetrics.pageWidth - SettingsMetrics.pageInset
    // Two rows as high as a menu (the segmented control is as high), then two as high as a label.
    let controlRow = SettingsMetrics.menuHeight + 2 * SettingsMetrics.rowPadding
    let labelRow = SettingsMetrics.labelLeading + 2 * SettingsMetrics.rowPadding
    let title = SettingsMetrics.pageTitleFont * SettingsMetrics.bodyLeading + SettingsMetrics.titleBottom
    let copyRow = SettingsMetrics.pageTop + title + 2 * controlRow + 1.5 * labelRow
    let blueX = right - SettingsMetrics.switchWidth + SettingsMetrics.switchInset + 2
    let blue = SettingsMetrics.blue.color()
    #expect(stride(from: copyRow - 6, through: copyRow + 6, by: 1).contains { close(Snapshotter.color(in: png, at: NSPoint(x: blueX, y: $0)), blue, tolerance: 6) })
    _ = tokens
}

@MainActor @Test func a937_theFixturesTerminalAtEachSizeForTheEye() throws {
    let store = try A937Store()
    defer { store.finish() }
    for theme in ["graphite", "clay"] {
        let scene = try A905Scene(theme: theme)
        defer { scene.finish() }
        let tab = try #require(scene.dock.panel("term:t-tests")?.view as? DockTerminalView)
        tab.settings = store.settings
        #expect(store.settings.set(TerminalSettings.size, to: "12.5"))
        #expect(store.settings.set(TerminalSettings.cursor, to: "block"))
        scene.root.layoutSubtreeIfNeeded()
        let rows = tab.surface.rows
        try scene.png().write(to: a937Shots.appendingPathComponent("dock-terminal-12.5-\(theme).png"))
        #expect(store.settings.set(TerminalSettings.size, to: "14"))
        #expect(store.settings.set(TerminalSettings.cursor, to: "bar"))
        scene.root.layoutSubtreeIfNeeded()
        #expect(tab.surface.rows < rows)
        // The text stays; a line wider than the new grid is cut until its host draws it again, as when a group narrows.
        #expect(trimmed(tab.surface.screenLines()).last?.hasPrefix("standings-tie-break git:(bern/") == true)
        try scene.png().write(to: a937Shots.appendingPathComponent("dock-terminal-14-\(theme).png"))
    }
}

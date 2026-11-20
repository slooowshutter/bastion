import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of card A928: the Settings window's Usage page, where the usage sheet
// was. The page's top is the web's `UsageSection`; its ledger is the sheet's
// (A32bUsageSheetTests, A32bExtraTests). Pictures in /tmp/a928-shots/.

private let a928Shots = URL(fileURLWithPath: "/tmp/a928-shots")
private let a928Width = SettingsMetrics.width - SettingsMetrics.side

/// A style of its own, in `theme`, whose defaults go when the test ends.
@MainActor
private final class A928Style {
    let suite = "a928-\(UUID().uuidString)"
    let style: StyleModel

    init(_ theme: String = "graphite") throws {
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
}

/// The windows of `a928UsagePage`, kept for the run: a view holds its window weakly.
@MainActor private var a928Windows: [NSWindow] = []

/// The page as the Settings window draws it right of its sidebar, `height` high, in a window that is never on the
/// screen: with `usage`, the app's usage, else the fixture's; `found`: the rows of a search.
@MainActor
func a928UsagePage(
    _ usage: UsageController? = nil, style: StyleModel? = nil, found: Set<String>? = nil, height: CGFloat = 1600
) throws -> NSHostingView<AnyView> {
    _ = NSApplication.shared
    let style = style ?? StyleModel(defaults: UserDefaults(suiteName: "a928-page") ?? .standard)
    let model = SettingsModel(style: style)
    let size = NSSize(width: a928Width, height: height)
    let hosting = NSHostingView(rootView: AnyView(UsagePageView(model: model, found: found, usage: usage).background(Color(style.tokens.sheet))))
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = hosting
    a928Windows.append(window)
    hosting.frame = NSRect(origin: .zero, size: size)
    hosting.layoutSubtreeIfNeeded()
    return hosting
}

/// The picture of a view, once SwiftUI took in its changes, kept in /tmp/a928-shots/ as `name`.
@MainActor
@discardableResult
private func a928Shot(_ view: NSView, _ name: String) throws -> Data {
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    view.layoutSubtreeIfNeeded()
    try FileManager.default.createDirectory(at: a928Shots, withIntermediateDirectories: true)
    let png = try Snapshotter.png(of: view, size: view.bounds.size)
    try png.write(to: a928Shots.appending(path: name))
    return png
}

/// The bars of a picture, top to bottom: for each run of rows (3 points or more) with the settings' blue or the
/// bars' track, the share of the bar that the blue fills (the blue's width over the blue's and the track's) on its middle row.
@MainActor
private func a928Bars(_ png: Data, track: RGB, above bottom: CGFloat) throws -> [Double] {
    let bitmap = try #require(NSBitmapImageRep(data: png))
    let data = try #require(bitmap.bitmapData)
    try #require(bitmap.bitsPerPixel == 32 && !bitmap.isPlanar)
    let scale = CGFloat(bitmap.pixelsWide) / a928Width
    let first = bitmap.bitmapFormat.contains(.alphaFirst) ? 1 : 0
    func near(_ pixel: UnsafeMutablePointer<UInt8>, _ rgb: RGB, _ tolerance: Int) -> Bool {
        abs(Int(pixel[first]) - Int(rgb.red)) <= tolerance && abs(Int(pixel[first + 1]) - Int(rgb.green)) <= tolerance
            && abs(Int(pixel[first + 2]) - Int(rgb.blue)) <= tolerance
    }
    // Each row's run of blue and of track.
    var rows: [(blue: Int, rest: Int)] = []
    for y in 0..<min(bitmap.pixelsHigh, Int(bottom * scale)) {
        let row = data + y * bitmap.bytesPerRow
        var blue = 0
        var rest = 0
        for x in 0..<bitmap.pixelsWide {
            let pixel = row + x * 4
            if near(pixel, SettingsMetrics.blue, 4) { blue += 1 } else if near(pixel, track, 3) { rest += 1 }
        }
        rows.append((blue, rest))
    }
    // A bar: rows in a run whose blue and track are long; its middle row counts.
    var bars: [Double] = []
    var run: [(blue: Int, rest: Int)] = []
    for row in rows + [(0, 0)] {
        if row.blue + row.rest > Int(200 * scale) {
            run.append(row)
        } else if !run.isEmpty {
            // A line (the divider) is one point high; a bar is five.
            if CGFloat(run.count) >= 3 * scale {
                let middle = run[run.count / 2]
                bars.append(Double(middle.blue) / Double(middle.blue + middle.rest))
            }
            run = []
        }
    }
    return bars
}

// MARK: - The top of the page

@Test func a928_eachAccountHasItsHeadingAndItsThreeRowsFromTheReport() {
    let summary = UsageFixture.summary
    let sections = summary.sections(accounts: UsageFixture.accounts, now: UsageFixture.now, timeZone: UsageFixture.timeZone)
    #expect(sections.map(\.title) == ["Claude account b", "Claude account a", "Claude account c"])
    #expect(sections.map(\.account.organization) == ["Personal", "Work", "Spare"] && sections.map(\.account.plan) == ["Max 20x", "Max 20x", "Pro"])
    for section in sections {
        #expect(section.meters.map(\.label) == ["5-hour window", "This week", "Fable this week"], "\(section.title)")
    }
    // The web's words and numbers (v11-settings.ts, `claudeAccounts`).
    #expect(sections[0].meters == [
        UsageMeter(label: "5-hour window", detail: "Resets at 4:10 AM", percent: 21),
        UsageMeter(label: "This week", detail: "Resets Friday 9:00 AM", percent: 38),
        UsageMeter(label: "Fable this week", detail: "Counts toward the week too", percent: 12),
    ])
    #expect(sections[1].meters.map(\.detail) == ["Resets at 5:40 AM", "Resets Thursday 6:00 PM", "Counts toward the week too"])
    #expect(sections[1].meters.map(\.percent) == [4, 17, 3])
    // c's window ended: it has not started again.
    #expect(sections[2].meters.map(\.detail) == ["Not started", "Resets Monday 11:00 AM", "Counts toward the week too"])
    #expect(sections[2].meters.map(\.percent) == [0, 6, 0])
    #expect(sections[0].meters.map(\.valueText) == ["21% used", "38% used", "12% used"])
    #expect(summary.weekLine(accounts: UsageFixture.accounts, now: UsageFixture.now, timeZone: UsageFixture.timeZone)
        == "On track. Account b should reach Friday’s reset with room to spare.")
    #expect(summary.workspaceShares.map(\.title) == ["Conductor IDE rebuild", "Strava TOS workaround", "Voice agent call architecture", "F1 realtime dashboard", "Standings tie-break"])
    #expect(summary.workspaceShares.map(\.share) == [41, 22, 16, 12, 9])
    #expect(UsagePageData.note(3) == "3 accounts" && UsagePageData.note(1) == "1 account" && UsagePageData.note(0) == nil)
}

@Test func a928_theRowsOfAccountsWithNoReadingAnotherWindowAndAnotherKind() {
    let now = UsageFixture.now
    let at = UInt64(now.timeIntervalSince1970 * 1000)
    let zone = UsageFixture.timeZone
    let hour: UInt64 = 3_600_000
    var summary = UsageSummary()
    summary.points = [
        // An account the app knows that has no sample, one known by its samples alone, a codex account, an older host.
        LimitPoint(tsMs: at - hour, account: "d", window: "weekly_opus", usedPercent: 52.6, resetsAtMs: at + 30 * hour, kind: "claude"),
        LimitPoint(tsMs: at - hour, account: "d", window: "weekly_all", usedPercent: 91, resetsAtMs: at + 30 * hour, kind: "claude"),
        LimitPoint(tsMs: at - hour, account: "x", window: "session", usedPercent: 40, resetsAtMs: at + hour, kind: "codex"),
        LimitPoint(tsMs: at - hour, account: "old", window: "session", usedPercent: 12, resetsAtMs: 0),
    ]
    let sections = summary.sections(accounts: [UsageAccount(name: "a", organization: "Work")], now: now, timeZone: zone)
    #expect(sections.map(\.title) == ["Claude account a", "Claude account d", "Claude account old"], "codex's account is not Claude's")
    #expect(sections[0].meters.map(\.detail) == ["No reading yet", "No reading yet", "Counts toward the week too"])
    #expect(sections[0].meters.map(\.percent) == [nil, nil, nil] && sections[0].meters[0].valueText == "Not known")
    #expect(sections[1].meters.map(\.label) == ["5-hour window", "This week", "Fable this week", "Opus this week"])
    #expect(sections[1].meters.map(\.percent) == [nil, 91, nil, 53])
    #expect(sections[2].meters[0] == UsageMeter(label: "5-hour window", detail: "Reset not known", percent: 12))
    #expect(UsageSummary.title(of: "Claude b") == "Claude b")
    // d's week goes faster than the week: it says so; at its limit, it says that.
    #expect(summary.weekLine(accounts: [], now: now, timeZone: zone) == "Account d is ahead of its week: at this pace it reaches its limit before tomorrow’s reset.")
    summary.points[1].usedPercent = 100
    #expect(summary.weekLine(accounts: [], now: now, timeZone: zone) == "Account d is at its weekly limit until tomorrow’s reset.")
    // A 5-hour reading with no weekly one: no weekly limit is known yet.
    #expect(UsageSummary(points: [summary.points[2], summary.points[3]]).weekLine(accounts: [], now: now, timeZone: zone)
        == "No weekly limit is known yet: it comes with the next turn of a Claude chat.")
    // The workspaces by their ID: an empty ID or the engine's "unknown" is not a deleted workspace.
    let rows = ["w1", "", "unknown", "gone"].map { id -> UsageRowValue in
        var row = UsageRowValue(keys: [id])
        row.output = 250
        return row
    }
    let shares = UsageSummary(workspaces: rows, names: ["w1": "Tie-break"]).workspaceShares
    #expect(shares.map(\.workspaceID) == ["w1", "", "unknown", "gone"])
    #expect(shares.map(\.title) == ["Tie-break", "Unknown workspace", "Unknown workspace", "Deleted workspace"])
    #expect(UsageSummary.resetText(at + 9 * 24 * hour, window: "weekly_all", now: now, timeZone: zone) == "Resets 27 Nov 1:00 AM")
}

@MainActor @Test func a928_thePageDrawsEachBarAtItsShareAndTheLedgerUnderIt() throws {
    let scene = try A928Style()
    defer { scene.finish() }
    let page = try a928UsagePage(style: scene.style)
    let png = try a928Shot(page, "page-bars-graphite.png")
    let tokens = scene.style.tokens
    // The bars above the ledger: b's, a's and c's with a value above 0, then the five workspaces.
    let ledger = try #require(find(page, UsageSheetID.chart))
    let ledgerTop = topFrame(ledger, in: page).minY
    let shares = try a928Bars(png, track: RGB.mix(SettingsMetrics.white, tokens.sheet, UsageLedgerMetrics.trackAlpha), above: ledgerTop - 80)
    let want = [21, 38, 12, 4, 17, 3, 0, 6, 0, 41, 22, 16, 12, 9].map { Double($0) / 100 }
    #expect(shares.count == want.count, "\(shares)")
    for (got, expected) in zip(shares, want) {
        #expect(abs(got - max(expected, expected > 0 ? 0.015 : 0)) <= 0.02, "\(got) for \(expected)")
    }
    // The ledger under the history's heading: the chart of the week's tokens in their buckets' colors.
    #expect(isShown(page, UsageSheetID.chart) && isShown(page, UsageSheetID.tab(.tokens)) && isShown(page, UsageSheetID.range))
    #expect(pixelCount(in: png, near: UsageLedger.bucketColors[1], tolerance: 6) > 1_000, "the cache read of the bars")
    // The limit history, from the fixture's tab.
    #expect(press(page, UsageSheetID.tab(.limits)))
    let limits = try a928Shot(page, "page-limits-graphite.png")
    #expect(isShown(page, UsageSheetID.chart) && !isShown(page, UsageSheetID.split))
    #expect(pixelCount(in: limits, near: UsageLedger.seriesColors[0], tolerance: 10) > 200, "b's two lines")
}

// MARK: - The controller and the window

/// What a scripted host answers: a row of tokens for each query (in the workspace "w1"), and one sample of
/// account a's 5-hour window. A refusal of `limit_history` when `refuseLimits`.
private func a928Answer(refuseLimits: Bool = false) -> @Sendable (PWCommand) -> PWCommandResult.OneOf_Result? {
    { command in
        switch command.body {
        case .usageQuery(let query):
            var report = PWUsageReport()
            var row = PWUsageRow()
            row.keys = query.groupBy.map { _ in "w1" }
            row.output.value = 1_000
            row.output.reported = 1
            report.rows = [row]
            return .usageReport(report)
        case .limitHistory:
            if refuseLimits { return a35Error(.internal, "the store is busy") }
            var samples = PWLimitSamples()
            var sample = PWLimitSample()
            sample.tsMs = 1_794_493_000_000
            sample.account = "a"
            sample.agent = "claude"
            sample.standardWindow = "session"
            sample.usedPercent = 44
            sample.resetsAtMs = 1_794_500_000_000
            samples.samples = [sample]
            return .limitSamples(samples)
        default: return nil
        }
    }
}

/// The usage of the bench's host, at a fixed time, with the names of its workspaces.
@MainActor
private func a928Usage(_ bench: A35Bench) -> UsageController {
    let usage = UsageController(shell: bench.window.dock)
    usage.now = { Date(timeIntervalSince1970: 1_794_493_380) }
    usage.host = { ("home", bench.connection) }
    usage.names = { _ in ["w1": "Standings tie-break"] }
    usage.bringForward = { _ in Issue.record("no window comes in front in this test") }
    // Never the app's Settings window: a test that opens a page gives its own.
    usage.openPage = { _ in }
    return usage
}

/// How many `usage_query` and `limit_history` the bench's host got, in that order.
@MainActor
private func a928Asked(_ bench: A35Bench) async -> [Int] {
    [await bench.commands { if case .usageQuery(let query) = $0 { query } else { nil } }.count,
     await bench.commands { if case .limitHistory(let history) = $0 { history } else { nil } }.count]
}

@MainActor @Test func a928_usageOpensSettingsAtUsageOnAWindowOfItsOwnAndAsks() async throws {
    let scene = try A928Style()
    defer { scene.finish() }
    try await withA35(answer: a928Answer()) { bench in
        // A Settings window of the test's own, never on the screen: "Usage" puts it at the Usage page.
        let window = SettingsWindowController(style: scene.style, drawsLights: true)
        let usage = a928Usage(bench)
        var opened: [SettingsPageID] = []
        usage.openPage = { page in
            opened.append(page)
            window.model.page = page
        }
        usage.open()
        #expect(opened == [.usage] && window.model.current.id == .usage && window.window?.isVisible == false)
        // Never a sheet over the app's window; and the usage is asked at once.
        #expect(!usage.hasSheet && find(bench.root, WorkShellID.sheet) == nil)
        #expect(usage.model?.isLoading == true)
        try await a35Until("the usage is in") {
            let asked = await a928Asked(bench)
            return usage.model?.isLoading == false && !usage.summary.points.isEmpty && asked == [2, 1]
        }
        let queries = await bench.commands { if case .usageQuery(let query) = $0 { query } else { nil } }
        #expect(Set(queries.map(\.groupBy)) == [[.day], [.workspace]])
        let sections = usage.summary.sections(accounts: [], now: usage.now(), timeZone: usage.timeZone)
        #expect(sections.map(\.title) == ["Claude account a"] && sections[0].meters[0].percent == 44)
        #expect(usage.summary.workspaceShares == [UsageWorkspaceShare(workspaceID: "w1", title: "Standings tie-break", share: 100)])
        // Opened again, it asks again: the numbers of now.
        usage.open()
        try await a35Until("asked again") { await a928Asked(bench) == [4, 2] && usage.model?.isLoading == false }
        #expect(opened == [.usage, .usage])
    }
}

@MainActor @Test func a928_thePageAsksOnceWhenItShowsAndAgainWhenItsWindowBecomesKey() async throws {
    let scene = try A928Style()
    defer { scene.finish() }
    try await withA35(answer: a928Answer()) { bench in
        let usage = a928Usage(bench)
        // The page shows: one ask, the ledger's tokens and the summary (the week's limits, by workspace).
        let page = try a928UsagePage(usage, style: scene.style)
        #expect(usage.model?.isLoading == true)
        try await a35Until("the page is filled") {
            let asked = await a928Asked(bench)
            return usage.model?.isLoading == false && !usage.summary.workspaces.isEmpty && asked == [2, 1]
        }
        #expect(usage.model?.isLoading == false)
        // Drawn again, and again: nothing more is asked.
        for _ in 0..<3 {
            page.needsLayout = true
            try a928Shot(page, "page-live-graphite.png")
        }
        #expect(await a928Asked(bench) == [2, 1])
        // Another window that becomes key asks nothing; the page's own window, brought back in front, asks again.
        let other = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: other)
        let still = await a928Asked(bench)
        #expect(still == [2, 1] && usage.model?.isLoading == false)
        let window = try #require(page.window)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        #expect(usage.model?.isLoading == true)
        try await a35Until("asked again") { await a928Asked(bench) == [4, 2] && usage.model?.isLoading == false }
        #expect(window.isVisible == false)
        // A tab of the ledger on the page asks for its view.
        #expect(press(page, UsageSheetID.tab(.tools)))
        try await a35Until("the tools are asked") { await a928Asked(bench) == [5, 2] }
        #expect(usage.model?.view == .tools)
    }
}

@MainActor @Test func a928_aSearchOfTheUsageRowsAsksNothing() async throws {
    let scene = try A928Style()
    defer { scene.finish() }
    try await withA35(answer: a928Answer()) { bench in
        let usage = a928Usage(bench)
        let found = try a928UsagePage(usage, style: scene.style, found: [UsagePageRows.week, UsagePageRows.workspaces], height: 600)
        for _ in 0..<3 {
            found.needsLayout = true
            try a928Shot(found, "search-rows-graphite.png")
        }
        let asked = await a928Asked(bench)
        #expect(usage.model == nil && asked == [0, 0])
    }
}

@MainActor @Test func a928_aTurnsChatComesInFrontOfSettings() async throws {
    try await withA35(answer: a928Answer()) { bench in
        let usage = a928Usage(bench)
        var chats: [String] = []
        var fronted: [NSWindow] = []
        usage.openChat = { chats.append($0) }
        // In place of `makeKeyAndOrderFront`: the test's window never comes on the screen.
        usage.bringForward = { fronted.append($0) }
        let app = try #require(bench.window.dock.window)
        usage.show()
        usage.send(.openChat("c1"))
        #expect(chats == ["c1"])
        #expect(fronted.count == 1 && fronted.first === app, "the app's window, in front of Settings")
        #expect(app.isVisible == false)
    }
}

@MainActor @Test func a928_noHostAndARefusalAreSaidInTheLine() async throws {
    // No host: nothing of the host before stays, and the line says so.
    try await withA35(answer: a928Answer()) { bench in
        let usage = a928Usage(bench)
        usage.show()
        try await a35Until("the summary of the host") { !usage.summary.points.isEmpty }
        usage.host = { nil }
        usage.open()
        #expect(usage.summary == UsageSummary(error: "No host is connected.") && usage.model?.error == "No host is connected.")
        #expect(usage.summary.weekLine(accounts: [], now: usage.now(), timeZone: usage.timeZone) == "No host is connected.")
        #expect(usage.summary.sections(accounts: [], now: usage.now(), timeZone: usage.timeZone).isEmpty)
    }
    // A host that refuses the limits: the line says what it refused.
    try await withA35(answer: a928Answer(refuseLimits: true)) { bench in
        let usage = a928Usage(bench)
        usage.show()
        try await a35Until("the refusal") { !usage.summary.error.isEmpty }
        #expect(usage.summary.weekLine(accounts: [], now: usage.now(), timeZone: usage.timeZone) == "The limits could not be read: the store is busy.")
        #expect(usage.summary.points.isEmpty)
    }
}

@MainActor @Test func a928_theSearchFindsThisWeekAndEachRowIsOfTheCategoryUsage() throws {
    let scene = try A928Style()
    defer { scene.finish() }
    let window = SettingsWindowController(style: scene.style, drawsLights: true)
    let model = window.model
    #expect(model.sidebar.joined().map(\.id).contains(.usage) && SettingsPage.usage.isBuilt)
    #expect(SettingsPage.usage.label == "Usage" && SettingsPage.usage.category == "Usage")
    model.query = "This week"
    let found = try #require(model.results?.first { $0.page.id == .usage })
    #expect(found.rows.map(\.label) == ["This week", "Fable this week", "This week by workspace"])
    // The rows of the page, each of the page's category ("Usage"), which the command bar puts before a row's
    // label once it lists every page's rows (card A956; today it lists the Theme page's).
    let rows = model.pageRows.filter { $0.page.id == .usage }
    #expect(rows.allSatisfy { $0.page.category == "Usage" })
    #expect(rows.map(\.row.label) == [
        "5-hour window", "This week", "Fable this week", "This week by workspace", "Tokens", "Limit history", "Hours of the week", "Turns", "Tools",
    ])
    #expect(!rows.contains { $0.row.label == "Switch accounts at the limit" || $0.row.label == "Warn me at" }, "card A949's")
    try window.picture().write(to: a928Shots.appending(path: "search-this-week-graphite.png"))
    #expect(window.window?.isVisible == false)
}

// MARK: - Pictures

@MainActor @Test(arguments: ["graphite", "cursor", "clay"])
func a928_picturesOfThePage(_ theme: String) throws {
    let scene = try A928Style(theme)
    defer { scene.finish() }
    try FileManager.default.createDirectory(at: a928Shots, withIntermediateDirectories: true)
    // The whole page, then the window at the page as it opens.
    try a928Shot(try a928UsagePage(style: scene.style), "page-all-\(theme).png")
    let window = SettingsWindowController(style: scene.style, drawsLights: true)
    window.model.page = .usage
    #expect(window.model.current.id == .usage)
    try window.picture().write(to: a928Shots.appending(path: "window-\(theme).png"))
    // Each view of the ledger.
    let page = try a928UsagePage(style: scene.style)
    for view in UsageView.allCases {
        #expect(press(page, UsageSheetID.tab(view)))
        try a928Shot(page, "page-\(view.rawValue)-\(theme).png")
    }
    // The results of a search.
    window.model.query = "week"
    try window.picture().write(to: a928Shots.appending(path: "search-week-\(theme).png"))
}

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
    #expect(UsageSummary().weekLine(accounts: [], now: now, timeZone: zone) == "No limit is known yet: the limits come with the next turn of a Claude chat.")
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

@MainActor @Test func a928_usageOpensTheSettingsWindowAtUsageAndThePageAsksOnce() async throws {
    let scene = try A928Style()
    defer { scene.finish() }
    // "Usage" (⇧⌘U, the command bar, the status bar): the Settings window at its Usage page, never a sheet.
    let window = SettingsWindowController.shared(style: scene.style)
    let shown = try #require(window.window)
    // On the screen, but seen by no one and never in the way of the person.
    shown.alphaValue = 0
    shown.ignoresMouseEvents = true
    defer { shown.orderOut(nil) }
    try await withA35(answer: { command in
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
    }) { bench in
        let usage = UsageController(shell: bench.window.dock)
        usage.openPage = { SettingsWindowController.open(page: $0, style: scene.style) }
        usage.now = { Date(timeIntervalSince1970: 1_794_493_380) }
        usage.host = { ("home", bench.connection) }
        usage.names = { _ in ["w1": "Standings tie-break"] }
        usage.open()
        #expect(shown.isVisible && window.model.page == .usage && window.model.current.id == .usage)
        #expect(!usage.hasSheet && find(bench.root, WorkShellID.sheet) == nil)
        #expect(usage.model == nil, "the page asks when it shows")

        @MainActor func asked() async -> (queries: Int, histories: Int) {
            (await bench.commands { if case .usageQuery(let query) = $0 { query } else { nil } }.count,
             await bench.commands { if case .limitHistory(let history) = $0 { history } else { nil } }.count)
        }
        // The page shows: one ask, the ledger's tokens and the summary (the week's limits, by workspace).
        let page = try a928UsagePage(usage, style: scene.style)
        try await a35Until("the page is filled") {
            let counts = await asked()
            return usage.model?.isLoading == false && !usage.summary.points.isEmpty && !usage.summary.workspaces.isEmpty && counts == (2, 1)
        }
        let queries = await bench.commands { if case .usageQuery(let query) = $0 { query } else { nil } }
        #expect(Set(queries.map(\.groupBy)) == [[.day], [.workspace]])
        // Drawn again, and again: nothing more is asked.
        for _ in 0..<3 {
            page.needsLayout = true
            try a928Shot(page, "page-live-graphite.png")
        }
        #expect(await asked() == (2, 1))
        let sections = usage.summary.sections(accounts: [], now: usage.now(), timeZone: usage.timeZone)
        #expect(sections.map(\.title) == ["Claude account a"] && sections[0].meters[0].percent == 44)
        #expect(usage.summary.workspaceShares == [UsageWorkspaceShare(title: "Standings tie-break", share: 100)])
        // A tab of the ledger on the page asks for its view.
        #expect(press(page, UsageSheetID.tab(.tools)))
        try await a35Until("the tools are asked") { await asked().queries == 3 }
        #expect(usage.model?.view == .tools)
    }
}

@MainActor @Test func a928_theSearchFindsThisWeekAndTheCommandBarNamesItUsage() throws {
    let scene = try A928Style()
    defer { scene.finish() }
    let window = SettingsWindowController(style: scene.style, drawsLights: true)
    let model = window.model
    #expect(model.sidebar.joined().map(\.id).contains(.usage) && SettingsPage.usage.isBuilt)
    #expect(SettingsPage.usage.label == "Usage" && SettingsPage.usage.category == "Usage")
    model.query = "This week"
    let found = try #require(model.results?.first { $0.page.id == .usage })
    #expect(found.rows.map(\.label) == ["This week", "Fable this week", "This week by workspace"])
    // The command bar's words: "Usage: This week".
    #expect(model.pageRows.filter { $0.page.id == .usage }.map { "\($0.page.category): \($0.row.label)" }.contains("Usage: This week"))
    // The rows of the page: the accounts' rows, the week by workspace, the ledger's views.
    #expect(SettingsPage.usage.rows(model).map(\.label) == [
        "5-hour window", "This week", "Fable this week", "This week by workspace", "Tokens", "Limit history", "Hours of the week", "Turns", "Tools",
    ])
    #expect(!SettingsPage.usage.rows(model).contains { $0.label == "Switch accounts at the limit" || $0.label == "Warn me at" }, "card A949's")
    try window.picture().write(to: a928Shots.appending(path: "search-this-week-graphite.png"))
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

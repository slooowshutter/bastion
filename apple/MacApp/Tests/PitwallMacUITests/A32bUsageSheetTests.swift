import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A32b: the usage sheet. The rules are in the doc
// comments of `Usage/UsageLedger.swift`. The numbers are card A32a.
// Card A928: the sheet is the ledger of the Settings window's Usage page now.
// These tests open the ledger where they opened the sheet; what only the
// sheet's frame and chrome showed (its size, its title, "Done") is retired
// (tasks/A928-tests.md).

private typealias Look = UsageLedgerMetrics

private let hour: UInt64 = 3_600_000
/// Monday 9 Nov 2026 00:00:00 UTC.
private let monday: UInt64 = 1_794_182_400_000

private func row(_ keys: [String], input: UInt64? = nil, cacheRead: UInt64? = nil, output: UInt64? = nil) -> UsageRowValue {
    var row = UsageRowValue(keys: keys)
    row.inputNew = input
    row.cacheRead = cacheRead
    row.output = output
    return row
}

private var base: UsageSheetModel {
    var model = UsageSheetModel()
    model.fromMs = monday
    model.toMs = monday + 7 * 24 * hour
    model.names = ["c1": "Tie-break rule", "w1": "Standings tie-break"]
    return model
}

private var tokens: UsageSheetModel {
    var model = base
    model.rows = (9...15).map { day in row(["2026-11-\(day < 10 ? "0" : "")\(day)"], input: UInt64(day) * 1_000, cacheRead: UInt64(day) * 40_000, output: UInt64(day) * 3_000) }
    return model
}

private let limitPoints: [LimitPoint] = [
    LimitPoint(tsMs: monday + 9 * hour, account: "a", window: "session", usedPercent: 10, resetsAtMs: monday + 12 * hour, trigger: "turn_start", chatID: "c1", turnID: "t1"),
    LimitPoint(tsMs: monday + 10 * hour, account: "a", window: "session", usedPercent: 35, resetsAtMs: monday + 12 * hour, trigger: "turn_end", chatID: "c1", turnID: "t1"),
    LimitPoint(tsMs: monday + 13 * hour, account: "a", window: "session", usedPercent: 4, resetsAtMs: monday + 17 * hour),
    LimitPoint(tsMs: monday + 9 * hour, account: "a", window: "weekly_all", usedPercent: 40, resetsAtMs: monday + 300 * hour),
    LimitPoint(tsMs: monday + 60 * hour, account: "a", window: "weekly_all", usedPercent: 71, resetsAtMs: monday + 300 * hour),
    LimitPoint(tsMs: monday + 30 * hour, account: "b", window: "session", usedPercent: 88, resetsAtMs: monday + 32 * hour),
]

/// The ledger as the page draws it: as wide as the page's content, on the page's color, 24 in.
@MainActor
final class LedgerBench {
    static let width = SettingsMetrics.pageWidth - 2 * SettingsMetrics.pageInset
    static let size = NSSize(width: width + 2 * SettingsMetrics.pageInset, height: UsageLedger.height + 2 * SettingsMetrics.pageInset)
    let sheet: UsageLedger
    let root = TopDownView()
    let seen = Seen<UsageSheetAction>()
    let tokens = Theme.style
    private var window: NSWindow?

    init(_ model: UsageSheetModel) {
        sheet = UsageLedger(model: model)
        sheet.onAction = { [seen] in seen.actions.append($0) }
        root.wantsLayer = true
        root.layer?.backgroundColor = tokens.sheet.color().cgColor
        root.addSubview(sheet)
        sheet.frame = NSRect(x: SettingsMetrics.pageInset, y: SettingsMetrics.pageInset, width: Self.width, height: UsageLedger.height)
        window = host(root, size: Self.size)
    }

    func set(_ change: (inout UsageSheetModel) -> Void) {
        var model = sheet.model
        change(&model)
        sheet.model = model
        sheet.layoutSubtreeIfNeeded()
    }

    func shot(_ name: String) throws -> Data {
        try shoot(root, size: Self.size, as: name)
    }

    /// The color of the tab in front: white at 0.11 over the tabs' wash over the page.
    var tabOn: NSColor {
        RGB.mix(SettingsMetrics.white, tabsWash, SettingsMetrics.segmentOnAlpha).color()
    }

    /// The wash behind the tabs: the text at the hover alpha over the page.
    var tabsWash: RGB { RGB.mix(tokens.text, tokens.sheet, tokens.tintAlpha) }

    /// A cell or a bar with nothing: white at 0.08 over the page.
    var track: NSColor { RGB.mix(SettingsMetrics.white, tokens.sheet, Look.trackAlpha).color() }
}

private typealias Bench = LedgerBench

@Test func a32b_theTextsOfTheModel() {
    var model = base
    #expect(model.gridSources == ["tokens"])
    model.points = limitPoints
    #expect(model.gridSources == ["tokens", "a/session", "a/weekly_all", "b/session"])
    #expect(UsageSheetModel.gridSourceTitle("tokens") == "Tokens" && UsageSheetModel.gridSourceTitle("a/weekly_all") == "a · Week, all models")
    #expect(UsageSheetModel.gridSourceTitle("work/primary/x") == "work · primary/x")
    #expect(UsageSheetModel.timeText(tsMs: monday + hour, utcOffsetMinutes: 0) == "9 Nov 1:00 AM")
    #expect(UsageSheetModel.timeText(tsMs: monday + hour, utcOffsetMinutes: -120) == "8 Nov 11:00 PM")
    #expect(UsageRange.allCases.map(\.title) == ["24 hours", "7 days", "30 days"] && UsageRange.week.milliseconds == 604_800_000)
}

@MainActor @Test func a32b_theTokensOfAWeek() throws {
    let bench = Bench(tokens)
    let sheet = bench.sheet
    for view in UsageView.allCases {
        #expect(shownText(find(sheet, UsageSheetID.tab(view))).contains(view.title) && isOn(sheet, UsageSheetID.tab(view)), "\(view)")
    }
    #expect(isShown(sheet, UsageSheetID.chart) && !isShown(sheet, UsageSheetID.status) && !isShown(sheet, UsageSheetID.note))
    #expect(!isShown(sheet, UsageSheetID.grid) && !isShown(sheet, UsageSheetID.table))
    #expect(isShown(sheet, UsageSheetID.split) && isShown(sheet, UsageSheetID.grain) && isShown(sheet, UsageSheetID.range) && !isShown(sheet, UsageSheetID.gridSource))
    #expect(choiceItems(menuOf(sheet, UsageSheetID.split)).map(\.id) == ["bucket", "agent", "account", "model", "organization", "workspace"])
    #expect(choiceItems(menuOf(sheet, UsageSheetID.grain)).map(\.item.title) == ["By day", "By hour"])
    #expect(choiceItems(menuOf(sheet, UsageSheetID.range)).map(\.id) == ["day", "week", "month"])
    #expect((find(sheet, UsageSheetID.range) as? NSPopUpButton)?.selectedItem?.representedObject as? String == "week")

    // The layout: the tabs at the left, side by side, the range at the right edge, the chart under them.
    let width = LedgerBench.width
    let firstTab = topFrame(try #require(find(sheet, UsageSheetID.tab(.tokens))), in: sheet)
    let secondTab = topFrame(try #require(find(sheet, UsageSheetID.tab(.limits))), in: sheet)
    #expect(abs(firstTab.minX - Look.tabsPadding) <= 0.5 && abs(firstTab.height - SettingsMetrics.segmentHeight) <= 0.5 && abs(secondTab.minX - firstTab.maxX) <= 0.5)
    let range = topFrame(try #require(find(sheet, UsageSheetID.range)), in: sheet)
    #expect(abs(range.maxX - width) <= 0.5 && abs(range.midY - firstTab.midY) <= 2)
    let chart = topFrame(try #require(find(sheet, UsageSheetID.chart)), in: sheet)
    #expect(abs(chart.minY - (Look.rowHeight + Look.rowBottom)) <= 1 && abs(chart.maxY - UsageLedger.height) <= 1 && abs(chart.minX) <= 0.5 && abs(chart.width - width) <= 0.5)
    #expect(strays(sheet).isEmpty, "\(strays(sheet))")

    let png = try bench.shot("a32b-tokens.png")
    // No background of its own: the page's color shows under the ledger.
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: SettingsMetrics.pageInset + width / 2, y: SettingsMetrics.pageInset + 6)), bench.tokens.sheet.color()))
    // The bars: input, cache read and output have their colors, and cache read is the most of it.
    let input = pixelCount(in: png, near: UsageLedger.bucketColors[0])
    let cacheRead = pixelCount(in: png, near: UsageLedger.bucketColors[1])
    let output = pixelCount(in: png, near: UsageLedger.bucketColors[3])
    #expect(input > 200 && output > 500 && cacheRead > 5 * output, "\(input) \(cacheRead) \(output)")
    #expect(pixelCount(in: png, near: bench.tabOn) > 100, "the selected tab")
}

@MainActor @Test func a32b_everyClickSendsAnActionAndChangesNothing() throws {
    let bench = Bench(tokens)
    let sheet = bench.sheet
    #expect(press(sheet, UsageSheetID.tab(.limits)) && press(sheet, UsageSheetID.tab(.tools)))
    #expect(pickItem(menuOf(sheet, UsageSheetID.split), "model") && pickItem(menuOf(sheet, UsageSheetID.grain), "hour") && pickItem(menuOf(sheet, UsageSheetID.range), "month"))
    #expect(bench.seen.actions == [.selectView(.limits), .selectView(.tools), .selectSplit(.model), .selectGrain(.hour), .selectRange(.month)])
    #expect(sheet.model == tokens && isShown(sheet, UsageSheetID.chart))
    #expect((find(sheet, UsageSheetID.split) as? NSPopUpButton)?.selectedItem?.representedObject as? String == "bucket")
}

@MainActor @Test func a32b_tokensByAKey() throws {
    var model = base
    model.split = .workspace
    model.grain = .hour
    model.rows = [row(["2026-11-12 14", "w1"], input: 90_000), row(["2026-11-12 14", "w2"], input: 30_000), row(["2026-11-12 15", "w1"], input: 50_000)]
    let bench = Bench(model)
    #expect((find(bench.sheet, UsageSheetID.split) as? NSPopUpButton)?.selectedItem?.representedObject as? String == "workspace")
    let png = try bench.shot("a32b-by-workspace.png")
    let first = pixelCount(in: png, near: UsageLedger.seriesColors[0])
    let second = pixelCount(in: png, near: UsageLedger.seriesColors[1])
    #expect(first > 3 * second && second > 500, "w1 has 140k and w2 has 30k: \(first) \(second)")
}

@MainActor @Test func a32b_theLinesOfTheLimits() throws {
    var model = base
    model.view = .limits
    model.points = limitPoints
    let bench = Bench(model)
    let sheet = bench.sheet
    #expect(isShown(sheet, UsageSheetID.chart) && isShown(sheet, UsageSheetID.range) && !isShown(sheet, UsageSheetID.split) && !isShown(sheet, UsageSheetID.grain) && !isShown(sheet, UsageSheetID.gridSource))
    let png = try bench.shot("a32b-limits.png")
    for index in 0..<3 {
        #expect(pixelCount(in: png, near: UsageLedger.seriesColors[index], tolerance: 10) > 20, "the line \(index) and its mark in the legend")
    }
    // The selected tab moved.
    let inset = SettingsMetrics.pageInset
    let tab = topFrame(try #require(find(sheet, UsageSheetID.tab(.limits))), in: sheet)
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: inset + tab.minX + 5, y: inset + tab.midY)), bench.tabOn))
    let other = topFrame(try #require(find(sheet, UsageSheetID.tab(.tokens))), in: sheet)
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: inset + other.minX + 5, y: inset + other.midY)), bench.tabsWash.color()))
}

@MainActor @Test func a32b_theGridOfTheHours() throws {
    var model = base
    model.view = .hours
    model.points = limitPoints
    model.rows = [row(["1", "09"], input: 1_000), row(["1", "10"], input: 4_000), row(["7", "23"], input: 2_000)]
    let bench = Bench(model)
    let sheet = bench.sheet
    #expect(isShown(sheet, UsageSheetID.grid) && !isShown(sheet, UsageSheetID.chart) && isShown(sheet, UsageSheetID.gridSource) && isShown(sheet, UsageSheetID.range))
    #expect(choiceItems(menuOf(sheet, UsageSheetID.gridSource)).map(\.id) == ["tokens", "a/session", "a/weekly_all", "b/session"])
    #expect(choiceItems(menuOf(sheet, UsageSheetID.gridSource)).map(\.item.title) == ["Tokens", "a · Session", "a · Week, all models", "b · Session"])
    #expect(findAll(sheet, prefix: "usage.cell.").count == 7 * 24)
    let shown = shownText(find(sheet, UsageSheetID.grid))
    #expect(shown.contains("Mon") && shown.contains("Sun") && shown.contains("12") && shown.contains("18"))
    let full = try #require(find(sheet, UsageSheetID.cell(0, 10)))
    let quarter = try #require(find(sheet, UsageSheetID.cell(0, 9)))
    let empty = try #require(find(sheet, UsageSheetID.cell(3, 3)))
    #expect(full.toolTip == "4k" && quarter.toolTip == "1k" && (empty.toolTip ?? "0") == "0")
    // The cells of a row are the same size, 2 apart; Monday is above Sunday.
    let a = topFrame(full, in: sheet)
    let b = topFrame(try #require(find(sheet, UsageSheetID.cell(0, 11))), in: sheet)
    let sunday = topFrame(try #require(find(sheet, UsageSheetID.cell(6, 10))), in: sheet)
    #expect(abs(b.minX - a.maxX - Look.gridCellGap) <= 0.5 && abs(a.width - b.width) <= 0.5 && sunday.minY > a.maxY && abs(sunday.minX - a.minX) <= 0.5)

    let png = try bench.shot("a32b-hours.png")
    let inset = SettingsMetrics.pageInset
    func middle(_ view: NSView) -> NSPoint {
        let frame = topFrame(view, in: sheet)
        return NSPoint(x: inset + frame.midX, y: inset + frame.midY)
    }
    #expect(close(Snapshotter.color(in: png, at: middle(full)), Look.blue.color(), tolerance: 4), "the largest cell is full blue")
    #expect(close(Snapshotter.color(in: png, at: middle(empty)), bench.track))
    let mid = Snapshotter.color(in: png, at: middle(quarter))
    #expect(!close(mid, bench.track) && !close(mid, Look.blue.color(), tolerance: 30), "a quarter of the blue")

    #expect(pickItem(menuOf(sheet, UsageSheetID.gridSource), "a/session") && bench.seen.actions == [.selectGridSource("a/session")])
    // The rise of a limit: 25 points on Monday at 10.
    bench.set { $0.gridSource = "a/session" }
    #expect(find(sheet, UsageSheetID.cell(0, 10))?.toolTip == "25.0%")
    #expect((find(sheet, UsageSheetID.gridSource) as? NSPopUpButton)?.selectedItem?.representedObject as? String == "a/session")
}

@MainActor @Test func a32b_theRowsOfTheTurns() throws {
    var turn = row(["c1/t1"], input: 1_200, cacheRead: 90_000, output: 3_400)
    turn.tsMs = monday + 10 * hour
    turn.chatID = "c1"
    turn.turnID = "t1"
    turn.costUsd = 0.284
    turn.durationMs = 48_500
    var other = row(["c9/t2"])
    other.tsMs = monday + 11 * hour
    other.chatID = "c9"
    other.turnID = "t2"
    other.sharedTurns = 1
    var model = base
    model.view = .turns
    model.rows = [turn, other]
    model.points = limitPoints
    let bench = Bench(model)
    let sheet = bench.sheet
    let table = try #require(find(sheet, UsageSheetID.table) as? NSTableView)
    #expect(table.numberOfRows == 2 && abs(table.rowHeight - Look.tableRowHeight) <= 0.01 && isShown(sheet, UsageSheetID.table) && !isShown(sheet, UsageSheetID.chart))
    #expect(table.tableColumns.map(\.title) == ["When", "Chat", "Tokens", "Cost", "Time", "Limits"])
    let first = shownText(find(sheet, UsageSheetID.row("c9/t2")))
    #expect(first.contains("9 Nov 11:00 AM") && first.contains("Deleted chat") && first.contains("not reported") && first.contains("shared"), "\(first)")
    let second = shownText(find(sheet, UsageSheetID.row("c1/t1")))
    #expect(second.contains("9 Nov 10:00 AM") && second.contains("Tie-break rule") && second.contains("95k") && second.contains("$0.28") && second.contains("48s") && second.contains("Session +25%"), "\(second)")
    // The newest turn is the first row.
    #expect(topFrame(try #require(find(sheet, UsageSheetID.row("c9/t2"))), in: sheet).minY < topFrame(try #require(find(sheet, UsageSheetID.row("c1/t1"))), in: sheet).minY)
    sheet.activateRow(1)
    sheet.activateRow(7)
    #expect(bench.seen.actions == [.openChat("c1")])
    try bench.shot("a32b-turns.png")
}

@MainActor @Test func a32b_theRowsOfTheTools() throws {
    var bash = UsageRowValue(keys: ["Bash", "builtin"])
    bash.calls = 41
    bash.failures = 3
    bash.durationMs = 190_000
    bash.outputBytes = 1_234_567
    var search = UsageRowValue(keys: ["search", "hub:linear"])
    search.calls = 2
    var model = base
    model.view = .tools
    model.rows = [bash, search]
    model.cut = true
    let bench = Bench(model)
    let sheet = bench.sheet
    let table = try #require(find(sheet, UsageSheetID.table) as? NSTableView)
    #expect(table.numberOfRows == 2 && table.tableColumns.map(\.title) == ["Tool", "Source", "Calls", "Failed", "Time", "Output"])
    let row = shownText(find(sheet, UsageSheetID.row("Bash/builtin")))
    #expect(row.contains("Bash") && row.contains("builtin") && row.contains("41") && row.contains("3m 10s") && row.contains(ByteCountFormatter.string(fromByteCount: 1_234_567, countStyle: .file)), "\(row)")
    #expect(shownText(find(sheet, UsageSheetID.row("search/hub:linear"))).contains("hub:linear"))
    #expect(text(sheet, UsageSheetID.note) == "The host cut the answer: not everything is here." && close(textColor(sheet, UsageSheetID.note), Look.amber.color()))
    sheet.activateRow(0)
    #expect(bench.seen.actions.isEmpty, "a row of tools opens nothing")
    try bench.shot("a32b-tools.png")
}

@MainActor @Test func a32b_loadingNothingAndAnError() throws {
    var model = base
    model.isLoading = true
    let bench = Bench(model)
    let sheet = bench.sheet
    #expect(text(sheet, UsageSheetID.status) == "Loading…" && isShown(sheet, UsageSheetID.status) && !isShown(sheet, UsageSheetID.chart) && close(textColor(sheet, UsageSheetID.status), bench.tokens.soft.color()))
    let status = topFrame(try #require(find(sheet, UsageSheetID.status)), in: sheet)
    #expect(abs(status.midX - LedgerBench.width / 2) <= 1)
    bench.set { $0.isLoading = false }
    #expect(text(sheet, UsageSheetID.status) == "No usage in this span.")
    for view in UsageView.allCases {
        bench.set { $0.view = view }
        #expect(isShown(sheet, UsageSheetID.status) && !isShown(sheet, UsageSheetID.chart) && !isShown(sheet, UsageSheetID.grid) && !isShown(sheet, UsageSheetID.table), "\(view)")
    }
    // New numbers while the old ones show: the old ones stay on the screen.
    bench.set {
        $0 = tokens
        $0.isLoading = true
    }
    #expect(isShown(sheet, UsageSheetID.chart) && !isShown(sheet, UsageSheetID.status))
    bench.set { $0.error = "the host is not connected" }
    #expect(text(sheet, UsageSheetID.status) == "the host is not connected" && close(textColor(sheet, UsageSheetID.status), Look.red.color()) && !isShown(sheet, UsageSheetID.chart))
}

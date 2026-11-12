import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A32b: the usage sheet. The rules are in the doc
// comments of `Usage/UsageSheet.swift`. The numbers are card A32a.

private typealias Look = Theme.Usage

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

@MainActor
private final class Bench {
    let sheet: UsageSheet
    let seen = Seen<UsageSheetAction>()
    private var window: NSWindow?

    init(_ model: UsageSheetModel) {
        sheet = UsageSheet(model: model)
        sheet.onAction = { [seen] in seen.actions.append($0) }
        window = host(sheet, size: Look.size)
    }

    func set(_ change: (inout UsageSheetModel) -> Void) {
        var model = sheet.model
        change(&model)
        sheet.model = model
        sheet.layoutSubtreeIfNeeded()
    }

    func shot(_ name: String) throws -> Data {
        try shoot(sheet, size: Look.size, as: name)
    }
}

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
    #expect(Look.size == NSSize(width: 960, height: 640))
    #expect(text(sheet, UsageSheetID.heading) == "Usage" && isOn(sheet, UsageSheetID.close))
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

    // The layout: 24 around, the tabs at the left, the range at the right edge.
    let pad = Theme.Sheet.padding
    let done = topFrame(try #require(find(sheet, UsageSheetID.close)), in: sheet)
    #expect(abs(done.maxX - (Look.size.width - pad)) <= 0.5 && abs(done.minY - pad) <= 0.5 && shownText(find(sheet, UsageSheetID.close)).contains("Done"))
    let firstTab = topFrame(try #require(find(sheet, UsageSheetID.tab(.tokens))), in: sheet)
    let secondTab = topFrame(try #require(find(sheet, UsageSheetID.tab(.limits))), in: sheet)
    #expect(abs(firstTab.minX - pad) <= 0.5 && abs(firstTab.height - Look.tabHeight) <= 0.5 && abs(secondTab.minX - firstTab.maxX - Look.tabGap) <= 0.5)
    #expect(abs(firstTab.minY - (pad + Theme.Sheet.buttonHeight + Theme.Sheet.gap)) <= 0.5)
    let range = topFrame(try #require(find(sheet, UsageSheetID.range)), in: sheet)
    #expect(abs(range.maxX - (Look.size.width - pad)) <= 3 && abs(range.midY - firstTab.midY) <= 2)
    let chart = topFrame(try #require(find(sheet, UsageSheetID.chart)), in: sheet)
    #expect(abs(chart.minY - (firstTab.maxY + Look.rowBottom)) <= 1 && abs(chart.maxY - (Look.size.height - pad)) <= 1 && abs(chart.minX - pad) <= 0.5 && abs(chart.width - (Look.size.width - 2 * pad)) <= 0.5)
    #expect(strays(sheet).isEmpty, "\(strays(sheet))")

    let png = try bench.shot("a32b-tokens.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: 6, y: 6)), Theme.Color.surface))
    // The bars: input, cache read and output have their colors, and cache read is the most of it.
    let input = pixelCount(in: png, near: Look.bucketColors[0])
    let cacheRead = pixelCount(in: png, near: Look.bucketColors[1])
    let output = pixelCount(in: png, near: Look.bucketColors[3])
    #expect(input > 200 && output > 500 && cacheRead > 5 * output, "\(input) \(cacheRead) \(output)")
    #expect(pixelCount(in: png, near: Theme.Color.raised) > 100, "the selected tab")
}

@MainActor @Test func a32b_everyClickSendsAnActionAndChangesNothing() throws {
    let bench = Bench(tokens)
    let sheet = bench.sheet
    #expect(press(sheet, UsageSheetID.tab(.limits)) && press(sheet, UsageSheetID.tab(.tools)))
    #expect(pickItem(menuOf(sheet, UsageSheetID.split), "model") && pickItem(menuOf(sheet, UsageSheetID.grain), "hour") && pickItem(menuOf(sheet, UsageSheetID.range), "month"))
    #expect(press(sheet, UsageSheetID.close))
    #expect(bench.seen.actions == [.selectView(.limits), .selectView(.tools), .selectSplit(.model), .selectGrain(.hour), .selectRange(.month), .close])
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
    let first = pixelCount(in: png, near: Look.seriesColors[0])
    let second = pixelCount(in: png, near: Look.seriesColors[1])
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
        #expect(pixelCount(in: png, near: Look.seriesColors[index], tolerance: 10) > 20, "the line \(index) and its mark in the legend")
    }
    // The selected tab moved.
    let tab = topFrame(try #require(find(sheet, UsageSheetID.tab(.limits))), in: sheet)
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: tab.minX + 5, y: tab.midY)), Theme.Color.raised))
    let other = topFrame(try #require(find(sheet, UsageSheetID.tab(.tokens))), in: sheet)
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: other.minX + 5, y: other.midY)), Theme.Color.surface))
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
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: a.midX, y: a.midY)), Theme.Color.blue, tolerance: 4), "the largest cell is full blue")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: topFrame(empty, in: sheet).midX, y: topFrame(empty, in: sheet).midY)), Theme.Color.raised))
    let mid = Snapshotter.color(in: png, at: NSPoint(x: topFrame(quarter, in: sheet).midX, y: topFrame(quarter, in: sheet).midY))
    #expect(!close(mid, Theme.Color.raised) && !close(mid, Theme.Color.blue, tolerance: 30), "a quarter of the blue")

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
    #expect(text(sheet, UsageSheetID.note) == "The host cut the answer: not everything is here." && textColor(sheet, UsageSheetID.note) == Theme.Color.amber)
    sheet.activateRow(0)
    #expect(bench.seen.actions.isEmpty, "a row of tools opens nothing")
    try bench.shot("a32b-tools.png")
}

@MainActor @Test func a32b_loadingNothingAndAnError() throws {
    var model = base
    model.isLoading = true
    let bench = Bench(model)
    let sheet = bench.sheet
    #expect(text(sheet, UsageSheetID.status) == "Loading…" && isShown(sheet, UsageSheetID.status) && !isShown(sheet, UsageSheetID.chart) && textColor(sheet, UsageSheetID.status) == Theme.Color.mute)
    let status = topFrame(try #require(find(sheet, UsageSheetID.status)), in: sheet)
    #expect(abs(status.midX - Look.size.width / 2) <= 1)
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
    #expect(text(sheet, UsageSheetID.status) == "the host is not connected" && textColor(sheet, UsageSheetID.status) == Theme.Color.del && !isShown(sheet, UsageSheetID.chart))
}

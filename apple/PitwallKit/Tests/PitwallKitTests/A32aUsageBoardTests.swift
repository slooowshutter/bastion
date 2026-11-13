import Foundation
import Testing

@testable import PitwallKit

// Acceptance tests of card A32a: the numbers of the usage sheet. The rules
// are in the doc comments of `Usage/UsageBoard.swift`.

func a32Row(_ keys: [String], input: UInt64? = nil, cacheRead: UInt64? = nil, cacheWrite: UInt64? = nil, output: UInt64? = nil, reasoning: UInt64? = nil) -> UsageRowValue {
    var row = UsageRowValue(keys: keys)
    row.inputNew = input
    row.cacheRead = cacheRead
    row.cacheWrite = cacheWrite
    row.output = output
    row.reasoning = reasoning
    return row
}

@Test func a32a_theQueryOfEachView() {
    #expect(UsageBoard.groupBy(view: .tokens, split: .bucket, grain: .day) == [.day])
    #expect(UsageBoard.groupBy(view: .tokens, split: .bucket, grain: .hour) == [.dayHour])
    #expect(UsageBoard.groupBy(view: .tokens, split: .model, grain: .day) == [.day, .model])
    #expect(UsageBoard.groupBy(view: .tokens, split: .workspace, grain: .hour) == [.dayHour, .workspace])
    #expect(UsageBoard.groupBy(view: .tokens, split: .agent, grain: .day) == [.day, .agent])
    #expect(UsageBoard.groupBy(view: .tokens, split: .account, grain: .day) == [.day, .account])
    #expect(UsageBoard.groupBy(view: .tokens, split: .organization, grain: .day) == [.day, .organization])
    #expect(UsageBoard.groupBy(view: .limits, split: .model, grain: .hour).isEmpty)
    #expect(UsageBoard.groupBy(view: .hours, split: .model, grain: .day) == [.weekday, .hour])
    #expect(UsageBoard.groupBy(view: .turns, split: .bucket, grain: .day) == [.turn])
    #expect(UsageBoard.groupBy(view: .tools, split: .bucket, grain: .day) == [.tool, .source])
    #expect(UsageView.allCases.map(UsageBoard.needsLimits) == [false, true, true, true, false])
    #expect(UsageView.allCases.map(\.title) == ["Tokens", "Limits", "Hours", "Turns", "Tools"])
}

@Test func a32a_theTokensOfARow() {
    #expect(a32Row(["x"]).tokens == nil)
    #expect(a32Row(["x"], input: 0).tokens == 0)
    #expect(a32Row(["x"], input: 10, cacheRead: 200, output: 30).tokens == 240)
    #expect(a32Row(["x"], input: 1, cacheRead: 2, cacheWrite: 3, output: 4, reasoning: 5).tokens == 15)
}

@Test func a32a_barsByBucket() {
    let rows = [
        a32Row(["2026-11-11"], input: 1_200, cacheRead: 90_000, cacheWrite: 0, output: 3_400),
        a32Row(["2026-11-12"], cacheRead: 500, reasoning: 70),
        a32Row([], input: 5),
        a32Row(["2026-11-13"]),
    ]
    #expect(
        UsageBoard.bars(rows: rows, split: .bucket, names: [:]) == [
            UsageBar(x: "2026-11-11", series: "Input", value: 1_200), UsageBar(x: "2026-11-11", series: "Cache read", value: 90_000),
            UsageBar(x: "2026-11-11", series: "Output", value: 3_400), UsageBar(x: "2026-11-12", series: "Cache read", value: 500),
            UsageBar(x: "2026-11-12", series: "Reasoning", value: 70),
        ])
    #expect(UsageBoard.bucketNames == ["Input", "Cache read", "Cache write", "Output", "Reasoning"])
}

@Test func a32a_barsByAKey() {
    let rows = [
        a32Row(["2026-11-12 14", "w1"], input: 100, output: 50),
        a32Row(["2026-11-12 14", "w2"], input: 7),
        a32Row(["2026-11-12 15", "w1"]),
        a32Row(["2026-11-12 15"], output: 9),
        a32Row(["2026-11-12 16", "w2"], input: 0),
    ]
    #expect(
        UsageBoard.bars(rows: rows, split: .workspace, names: ["w1": "Standings tie-break"]) == [
            UsageBar(x: "2026-11-12 14", series: "Standings tie-break", value: 150), UsageBar(x: "2026-11-12 14", series: "w2", value: 7),
            UsageBar(x: "2026-11-12 15", series: "unknown", value: 9),
        ])
}

@Test func a32a_theNamesOfTheWindows() {
    #expect(UsageBoard.windowTitle("session") == "Session")
    #expect(UsageBoard.windowTitle("weekly_all") == "Week, all models")
    #expect(UsageBoard.windowTitle("weekly_opus") == "Week, opus")
    #expect(UsageBoard.windowTitle("primary") == "primary")
    #expect(UsageBoard.windowTitle("weekly_") == "weekly_")
}

private let hour: UInt64 = 3_600_000
/// Monday 9 Nov 2026 00:00:00 UTC.
private let monday: UInt64 = 1_794_182_400_000

@Test func a32a_theLinesOfTheLimits() {
    let points = [
        LimitPoint(tsMs: monday + 2 * hour, account: "b", window: "session", usedPercent: 10, resetsAtMs: monday + 5 * hour),
        LimitPoint(tsMs: monday + 1 * hour, account: "a", window: "weekly_all", usedPercent: 40, resetsAtMs: monday + 400 * hour),
        LimitPoint(tsMs: monday + 3 * hour, account: "a", window: "session", usedPercent: nil, resetsAtMs: monday + 5 * hour),
        LimitPoint(tsMs: monday + 1 * hour, account: "a", window: "session", usedPercent: 20, resetsAtMs: monday + 5 * hour),
        LimitPoint(tsMs: monday + 6 * hour, account: "a", window: "session", usedPercent: 2, resetsAtMs: monday + 10 * hour),
        LimitPoint(tsMs: monday + 4 * hour, account: "a", window: "session", usedPercent: 55, resetsAtMs: 0),
    ]
    let lines = UsageBoard.limitLines(points: points, fromMs: monday, toMs: monday + 168 * hour)
    #expect(lines.map(\.id) == ["a/session", "a/weekly_all", "b/session"])
    #expect(
        lines.first
            == LimitLine(
                account: "a", window: "session",
                dots: [.init(tsMs: monday + 1 * hour, percent: 20), .init(tsMs: monday + 4 * hour, percent: 55), .init(tsMs: monday + 6 * hour, percent: 2)],
                resets: [monday + 5 * hour, monday + 10 * hour]))
    // The reset of the weekly window is after the range: no mark.
    #expect(lines[1].resets.isEmpty && lines[1].dots.count == 1)
    #expect(UsageBoard.limitLines(points: [], fromMs: 0, toMs: 1).isEmpty)
    // The end of the range is not inside it.
    #expect(UsageBoard.limitLines(points: points, fromMs: monday, toMs: monday + 10 * hour).first?.resets == [monday + 5 * hour])
}

@Test func a32a_theGridOfTokens() {
    let rows = [a32Row(["1", "00"], input: 5), a32Row(["7", "23"], cacheRead: 1_000, output: 24), a32Row(["3", "09"]), a32Row(["8", "01"], input: 9), a32Row(["2"], input: 9), a32Row(["2", "24"], input: 9)]
    let grid = UsageBoard.tokenGrid(rows: rows)
    #expect(grid.cells.count == 7 && grid.cells.allSatisfy { $0.count == 24 })
    #expect(grid.cells[0][0] == 5 && grid.cells[6][23] == 1_024 && grid.cells[2][9] == 0)
    #expect(grid.cells.joined().reduce(0, +) == 1_029 && grid.max == 1_024)
    #expect(UsageBoard.tokenGrid(rows: []).max == 0)
}

@Test func a32a_theGridOfTheRiseOfALimit() {
    let points = [
        LimitPoint(tsMs: monday + 9 * hour, account: "a", window: "session", usedPercent: 10),
        LimitPoint(tsMs: monday + 10 * hour + 60_000, account: "a", window: "session", usedPercent: 25),
        LimitPoint(tsMs: monday + 10 * hour + 120_000, account: "a", window: "session", usedPercent: nil),
        LimitPoint(tsMs: monday + 10 * hour + 180_000, account: "a", window: "session", usedPercent: 30),
        // A reset: a fall adds nothing.
        LimitPoint(tsMs: monday + 14 * hour, account: "a", window: "session", usedPercent: 1),
        // Sunday 23:30 UTC.
        LimitPoint(tsMs: monday + 6 * 24 * hour + 23 * hour + 30 * 60_000, account: "a", window: "session", usedPercent: 9),
        LimitPoint(tsMs: monday + 10 * hour, account: "b", window: "session", usedPercent: 99),
        LimitPoint(tsMs: monday + 10 * hour, account: "a", window: "weekly_all", usedPercent: 99),
    ]
    let utc = UsageBoard.riseGrid(points: points, account: "a", window: "session", utcOffsetMinutes: 0)
    #expect(utc.cells[0][10] == 20 && utc.cells[0][14] == 0 && utc.cells[6][23] == 8)
    #expect(utc.cells.joined().reduce(0, +) == 28)
    // Two hours east: Monday 12, and Sunday 23:30 is Monday 01:30.
    let east = UsageBoard.riseGrid(points: points, account: "a", window: "session", utcOffsetMinutes: 120)
    #expect(east.cells[0][12] == 20 && east.cells[0][1] == 8)
    // West: Monday 10:01 UTC is Monday 00:01 at -600 minutes, and Monday 09:00 would be Sunday.
    let west = UsageBoard.riseGrid(points: points, account: "a", window: "session", utcOffsetMinutes: -600)
    #expect(west.cells[0][0] == 20 && west.cells[6][13] == 8)
}

@Test func a32a_theRowsOfTheTurns() {
    var first = a32Row(["c1/t1"], input: 1_200, cacheRead: 90_000, output: 3_400)
    first.tsMs = monday + hour
    first.chatID = "c1"
    first.turnID = "t1"
    first.costUsd = 0.284
    first.durationMs = 48_500
    var second = a32Row(["c2/t7"])
    second.tsMs = monday + 2 * hour
    second.chatID = "c2"
    second.turnID = "t7"
    second.durationMs = 125_000
    second.sharedTurns = 1
    let points = [
        LimitPoint(tsMs: monday, account: "a", window: "session", usedPercent: 10, trigger: "turn_start", chatID: "c1", turnID: "t1"),
        LimitPoint(tsMs: monday + 1, account: "a", window: "session", usedPercent: 11, trigger: "event", chatID: "c1", turnID: "t1"),
        LimitPoint(tsMs: monday + hour, account: "a", window: "session", usedPercent: 12.6, trigger: "turn_end", chatID: "c1", turnID: "t1"),
        LimitPoint(tsMs: monday, account: "a", window: "weekly_all", usedPercent: 40, trigger: "turn_start", chatID: "c1", turnID: "t1"),
        LimitPoint(tsMs: monday + hour, account: "a", window: "weekly_all", usedPercent: 40, trigger: "turn_end", chatID: "c1", turnID: "t1"),
        LimitPoint(tsMs: monday, account: "a", window: "weekly_opus", usedPercent: 5, trigger: "turn_start", chatID: "c1", turnID: "t1"),
        LimitPoint(tsMs: monday + hour, account: "a", window: "weekly_opus", usedPercent: nil, trigger: "turn_end", chatID: "c1", turnID: "t1"),
        LimitPoint(tsMs: monday + 2 * hour, account: "a", window: "session", usedPercent: 3, trigger: "turn_end", chatID: "c2", turnID: "t7"),
        LimitPoint(tsMs: monday + hour, account: "a", window: "session", usedPercent: 50, trigger: "turn_start", chatID: "c1", turnID: "t9"),
    ]
    let rows = UsageBoard.turnRows(rows: [first, second], points: points)
    #expect(
        rows == [
            UsageTurnRow(id: "c2/t7", tsMs: monday + 2 * hour, chatID: "c2", tokens: "not reported", cost: "$0.00", duration: "2m 5s", changes: [], shared: true),
            UsageTurnRow(
                id: "c1/t1", tsMs: monday + hour, chatID: "c1", tokens: "95k", cost: "$0.28", duration: "48s", changes: ["Session +3%", "Week, all models +0%"], shared: false),
        ])
    // A limit that fell over the turn (a reset in the middle).
    let fall = [
        LimitPoint(tsMs: monday, account: "a", window: "session", usedPercent: 90, trigger: "turn_start", chatID: "c1", turnID: "t1"),
        LimitPoint(tsMs: monday + hour, account: "a", window: "session", usedPercent: 2, trigger: "turn_end", chatID: "c1", turnID: "t1"),
    ]
    #expect(UsageBoard.turnRows(rows: [first], points: fall).first?.changes == ["Session -88%"])
}

@Test func a32a_theRowsOfTheTools() {
    var bash = UsageRowValue(keys: ["Bash", "builtin"])
    bash.calls = 41
    bash.failures = 3
    bash.durationMs = 190_000
    bash.outputBytes = 1_234_567
    var search = UsageRowValue(keys: ["search", "hub:linear"])
    search.calls = 2
    let short = UsageRowValue(keys: ["Read"])
    #expect(
        UsageBoard.toolRows(rows: [bash, short, search]) == [
            UsageToolRow(tool: "Bash", source: "builtin", calls: 41, failures: 3, duration: "3m 10s", output: ByteCountFormatter.string(fromByteCount: 1_234_567, countStyle: .file)),
            UsageToolRow(tool: "search", source: "hub:linear", calls: 2, failures: 0, duration: "0s", output: ByteCountFormatter.string(fromByteCount: 0, countStyle: .file)),
        ])
}

@Test func a32a_theTexts() {
    #expect(UsageBoard.tokensText(nil) == "not reported" && UsageBoard.tokensText(0) == "0" && UsageBoard.tokensText(812) == "812")
    #expect(UsageBoard.tokensText(4_100) == "4.1k" && UsageBoard.tokensText(1_250_000) == "1.3M")
    #expect(UsageBoard.costText(0.284) == "$0.28" && UsageBoard.costText(12) == "$12.00" && UsageBoard.costText(0) == "$0.00")
    #expect(UsageSplit.allCases.map(\.title) == ["Bucket", "Agent", "Account", "Model", "Organization", "Workspace"])
    #expect(UsageGrain.allCases.map(\.title) == ["By day", "By hour"])
}

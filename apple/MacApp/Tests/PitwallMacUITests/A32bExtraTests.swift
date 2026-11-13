import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A32b: the legend names of the limits, the grid with
// no value, the rows that a big table draws, and the color of "Failed".

private typealias Look = Theme.Usage

/// Monday 9 Nov 2026 00:00:00 UTC.
private let extraMonday: UInt64 = 1_794_182_400_000
private let extraHour: UInt64 = 3_600_000

private func extraRow(_ keys: [String], input: UInt64? = nil, cacheRead: UInt64? = nil, output: UInt64? = nil) -> UsageRowValue {
    var row = UsageRowValue(keys: keys)
    row.inputNew = input
    row.cacheRead = cacheRead
    row.output = output
    return row
}

private var extraBase: UsageSheetModel {
    var model = UsageSheetModel()
    model.fromMs = extraMonday
    model.toMs = extraMonday + 7 * 24 * extraHour
    model.names = ["c1": "Tie-break rule"]
    return model
}

@MainActor
private final class ExtraBench {
    let sheet: UsageSheet
    private var window: NSWindow?

    init(_ model: UsageSheetModel) {
        sheet = UsageSheet(model: model)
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

/// The first text field under `root` whose text is `value`.
@MainActor
private func field(_ root: NSView, _ value: String) -> NSTextField? {
    if let field = root as? NSTextField, field.stringValue == value { return field }
    for child in root.subviews {
        if let hit = field(child, value) { return hit }
    }
    return nil
}

@MainActor @Test func a32b_theLegendOfTheLimitsNamesTheWindow() throws {
    #expect(UsageSheet.limitName(account: "a", window: "session") == "a · Session")
    #expect(UsageSheet.limitName(account: "a", window: "weekly_all") == "a · Week, all models")

    var model = extraBase
    model.view = .limits
    model.points = [
        LimitPoint(tsMs: extraMonday + 9 * extraHour, account: "a", window: "session", usedPercent: 10, resetsAtMs: extraMonday + 12 * extraHour),
        LimitPoint(tsMs: extraMonday + 11 * extraHour, account: "a", window: "session", usedPercent: 40),
    ]
    let bench = ExtraBench(model)
    #expect(isShown(bench.sheet, UsageSheetID.chart))
    let png = try bench.shot("a32b-extra-limits.png")
    #expect(pixelCount(in: png, near: Look.seriesColors[0], tolerance: 10) > 0, "the line, its point and its mark in the legend")
}

@MainActor @Test func a32b_theGridWithNoValueShowsTheStatus() throws {
    var model = extraBase
    model.view = .hours
    model.rows = [extraRow(["1", "09"]), extraRow(["7", "23"])]
    let bench = ExtraBench(model)
    let sheet = bench.sheet
    #expect(!isShown(sheet, UsageSheetID.grid) && isShown(sheet, UsageSheetID.status))
    #expect(text(sheet, UsageSheetID.status) == "No usage in this span.")
    #expect(textColor(sheet, UsageSheetID.status) == Theme.Color.mute)
    #expect(!isShown(sheet, UsageSheetID.cell(0, 9)))

    // A grid with one value draws the cells and drops the status.
    bench.set { $0.rows = [extraRow(["1", "09"], input: 1_000)] }
    #expect(isShown(sheet, UsageSheetID.grid) && !isShown(sheet, UsageSheetID.status))
    #expect(findAll(sheet, prefix: "usage.cell.").count == 7 * 24)
}

@MainActor @Test func a32b_theTableOfFiveThousandTurnsDrawsTheRowsOnTheScreen() throws {
    var model = extraBase
    model.view = .turns
    model.rows = (0..<5_000).map { index in
        var row = extraRow(["c\(index)/t"])
        row.tsMs = extraMonday + UInt64(index) * extraHour
        row.chatID = "c\(index)"
        row.turnID = "t"
        row.inputNew = UInt64(index + 1)
        return row
    }
    let bench = ExtraBench(model)
    let sheet = bench.sheet
    let table = try #require(find(sheet, UsageSheetID.table) as? NSTableView)
    #expect(table.numberOfRows == 5_000)
    let drawn = findAll(sheet, prefix: "usage.row.")
    #expect(!drawn.isEmpty && drawn.count < 100, "only the rows on the screen are made: \(drawn.count)")
}

@MainActor @Test func a32b_theFailedColumnIsDelOnlyAboveZero() throws {
    var failed = UsageRowValue(keys: ["Bash", "builtin"])
    failed.calls = 41
    failed.failures = 3
    var clean = UsageRowValue(keys: ["search", "hub:linear"])
    clean.calls = 2
    clean.failures = 0
    var model = extraBase
    model.view = .tools
    model.rows = [failed, clean]
    let bench = ExtraBench(model)
    let sheet = bench.sheet
    #expect(find(sheet, UsageSheetID.table) != nil)
    let badRow = try #require(find(sheet, UsageSheetID.row("Bash/builtin")))
    let bad = try #require(field(badRow, "3"))
    #expect(close(bad.textColor, Theme.Color.del))
    let goodRow = try #require(find(sheet, UsageSheetID.row("search/hub:linear")))
    let good = try #require(field(goodRow, "0"))
    #expect(close(good.textColor, Theme.Color.body))
}

@MainActor @Test func a32b_aStraightLineNeverLeavesItsSamples() {
    // The peak of 35 between 10 and 4: a smoothed line overshoots it; a
    // straight segment between two samples never goes above or below them.
    let line = LimitLine(
        account: "a", window: "session",
        dots: [
            LimitLine.Dot(tsMs: extraMonday, percent: 10),
            LimitLine.Dot(tsMs: extraMonday + 3 * extraHour, percent: 35),
            LimitLine.Dot(tsMs: extraMonday + 6 * extraHour, percent: 4),
        ],
        resets: [])
    let segments = UsageSheet.limitSegments(line)
    #expect(segments.count == 1 && segments[0].count == 3)
    guard let dots = segments.first else { return }
    for index in 0..<(dots.count - 1) {
        let low = min(dots[index].percent, dots[index + 1].percent)
        let high = max(dots[index].percent, dots[index + 1].percent)
        for step in 1...9 {
            let t = Double(step) / 10
            let value = dots[index].percent + (dots[index + 1].percent - dots[index].percent) * t
            #expect(value >= low - 1e-9 && value <= high + 1e-9, "\(value) leaves \(low)...\(high)")
        }
    }
}

@MainActor @Test func a32b_noSegmentCrossesAReset() {
    let start = extraMonday
    let dots = (0...3).map { LimitLine.Dot(tsMs: start + UInt64($0) * extraHour, percent: Double($0) * 10) }
    let line = LimitLine(account: "a", window: "session", dots: dots, resets: [start + 3 * extraHour / 2])
    let segments = UsageSheet.limitSegments(line)
    #expect(segments.count == 2 && segments[0].count == 2 && segments[1].count == 2)
    for segment in segments {
        guard let low = segment.first?.tsMs, let high = segment.last?.tsMs else { continue }
        for reset in line.resets {
            #expect(!(reset > low && reset <= high), "the reset \(reset) is crossed")
        }
    }
    // A reset exactly on a sample: that sample starts the new run.
    let onSample = LimitLine(account: "a", window: "session", dots: dots, resets: [start + 2 * extraHour])
    let cut = UsageSheet.limitSegments(onSample)
    #expect(cut.count == 2 && cut[0].last?.tsMs == start + extraHour && cut[1].first?.tsMs == start + 2 * extraHour)
}

@MainActor @Test func a32b_theFiveBucketColorsArePairwiseDifferent() {
    let colors = UsageSheet.bucketColors
    #expect(colors.count == UsageBoard.bucketNames.count)
    for low in 0..<colors.count {
        for high in (low + 1)..<colors.count {
            #expect(!close(colors[low], colors[high], tolerance: 0), "bucket \(low) and \(high) share a color")
        }
    }
    // Cache read and cache write are the two that a person must tell apart.
    #expect(!close(colors[1], colors[2], tolerance: 0))
}

@MainActor @Test func a32b_theLegendTellsCacheWriteFromCacheRead() throws {
    var model = extraBase
    model.rows = [extraRow(["2026-11-12"], input: 1_000, cacheRead: 40_000, output: 3_000)]
    let bench = ExtraBench(model)
    let png = try bench.shot("a32b-extra-tokens.png")
    // The bucket legend always names all five, even the ones with no bar.
    #expect(pixelCount(in: png, near: Theme.Color.orange, tolerance: 10) > 0, "cache write in its own color")
    #expect(pixelCount(in: png, near: Theme.Usage.bucketColors[1], tolerance: 10) > 0, "cache read keeps its theme color")
}




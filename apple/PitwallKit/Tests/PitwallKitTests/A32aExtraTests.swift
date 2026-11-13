import Foundation
import Testing

@testable import PitwallKit

// Extra tests of card A32a for the pure part of the usage sheet, beyond the
// acceptance tests.

private let hour: UInt64 = 3_600_000
/// Monday 9 Nov 2026 00:00:00 UTC.
private let monday: UInt64 = 1_794_182_400_000

@Test func a32a_riseGridAcrossAWeekEnd() {
    // Sunday 8 Nov 2026 23:00 UTC, then Monday 00:00 UTC.
    let points = [
        LimitPoint(tsMs: monday - hour, account: "a", window: "session", usedPercent: 10),
        LimitPoint(tsMs: monday, account: "a", window: "session", usedPercent: 25),
    ]
    // +14 hours: both move to Monday, 13:00 and 14:00.
    let east = UsageBoard.riseGrid(points: points, account: "a", window: "session", utcOffsetMinutes: 14 * 60)
    #expect(east.cells[0][14] == 15)
    #expect(east.cells[6].allSatisfy { $0 == 0 })
    // -12 hours: both stay on Sunday, 11:00 and 12:00.
    let west = UsageBoard.riseGrid(points: points, account: "a", window: "session", utcOffsetMinutes: -12 * 60)
    #expect(west.cells[6][12] == 15)
    #expect(west.cells[0].allSatisfy { $0 == 0 })
}

@Test func a32a_limitLinesKeepsTheOrderOfEqualTimes() {
    let points = [
        LimitPoint(tsMs: monday, account: "a", window: "session", usedPercent: 10),
        LimitPoint(tsMs: monday, account: "a", window: "session", usedPercent: 20),
    ]
    let line = UsageBoard.limitLines(points: points, fromMs: 0, toMs: monday + hour).first
    #expect(line?.dots.map(\.percent) == [10, 20])
}

@Test func a32a_turnRowsTakesTheFirstStart() {
    var row = a32Row(["c1/t1"])
    row.tsMs = monday + 2 * hour
    row.chatID = "c1"
    row.turnID = "t1"
    let points = [
        LimitPoint(tsMs: monday, account: "a", window: "session", usedPercent: 10, trigger: "turn_start", chatID: "c1", turnID: "t1"),
        LimitPoint(tsMs: monday + hour, account: "a", window: "session", usedPercent: 20, trigger: "turn_start", chatID: "c1", turnID: "t1"),
        LimitPoint(tsMs: monday + 2 * hour, account: "a", window: "session", usedPercent: 35, trigger: "turn_end", chatID: "c1", turnID: "t1"),
    ]
    #expect(UsageBoard.turnRows(rows: [row], points: points).first?.changes == ["Session +25%"])
}

@Test func a32a_costTextHasTwoDigits() {
    #expect(UsageBoard.costText(1234.5) == "$1234.50")
}

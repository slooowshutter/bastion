import BastionKit
import Foundation
import Testing

private struct DateRow73: WorkspaceDatedRow {
    let id: Int
    let createdMs: UInt64?
    let touchedMs: UInt64?
}

private func ms73(_ stamp: String) throws -> UInt64 {
    let date = try #require(ISO8601DateFormatter().date(from: stamp))
    return UInt64(date.timeIntervalSince1970 * 1000)
}

@Test func a3673_aMidnightCrossingIsGroupedOnTheOwnersDay() throws {
    let made = try ms73("2024-02-29T23:30:00Z")
    let row = DateRow73(id: 1, createdMs: made, touchedMs: made)
    for (city, day) in [("Europe/Paris", 1), ("America/Denver", 29)] {
        let dates = WorkspaceDates(timeZone: try #require(TimeZone(identifier: city)), nowMs: made, rows: [row])
        let month = try #require(dates.month(nil))
        let cell = try #require(month.workspaces.keys.first)
        #expect(month.days.contains(cell))
        #expect(dates.calendar.component(.day, from: cell) == day)
        #expect(dates.calendar.component(.weekday, from: try #require(month.days.first)) == 2)
        #expect(month.missing == 0)
    }
}

@Test func a3673_aHalfHourClockChangeDoesNotDropOrDuplicateDays() throws {
    let zone = try #require(TimeZone(identifier: "Australia/Lord_Howe"))
    let made = try ms73("2024-10-06T00:00:00Z")
    let row = DateRow73(id: 1, createdMs: made, touchedMs: made)
    let dates = WorkspaceDates(timeZone: zone, nowMs: made, rows: [row])
    let month = try #require(dates.month(nil))
    let days = month.days.filter { dates.calendar.component(.month, from: $0) == 10 }
    #expect(days.count == 31 && Set(days).count == 31)
    #expect(days.allSatisfy { dates.calendar.startOfDay(for: $0) == $0 })
    let range = try #require(dates.range(for: dates.spans))
    #expect(range.contains(dates.now))
    #expect(dates.calendar.component(.day, from: range.end) == 7)
}

@Test func a3673_undatedRowsStayAvailableAndReversedSpansAreOmitted() throws {
    let now = try ms73("2026-02-01T00:00:00Z")
    let rows = [nil, 0, workspaceDateStartMs - 1, now + 1, .max, now, workspaceDateStartMs] as [UInt64?]
    let dates = WorkspaceDates(timeZone: .gmt, nowMs: now, rows: rows.enumerated().map {
        DateRow73(id: $0.offset, createdMs: $0.element, touchedMs: now - 1)
    })
    let month = try #require(dates.month(nil))
    #expect(month.undated.map(\.id) == [0, 1, 2, 3, 4])
    #expect(dates.spans.map(\.id) == [6])
    #expect(dates.range(for: []) == nil)
    #expect(dates.month(.distantFuture) == nil)
    #expect(WorkspaceDates(timeZone: .gmt, nowMs: .max, rows: dates.rows).month(nil) == nil)
}

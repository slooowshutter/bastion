import BastionKit
import Foundation
import SwiftUI
import Testing
@testable import BastionPhoneUI

#if os(macOS)
import AppKit
#endif

@MainActor @Test func a4370_projectsAndRecentShareLocalMidnightAndKeepTheOriginalRow() throws {
    let zone = try #require(TimeZone(identifier: "Europe/Paris"))
    let midnight = try Date("2026-12-14T23:00:00Z", strategy: .iso8601)
    let now = midnight.addingTimeInterval(120)
    let stamp = Date.FormatStyle(timeZone: zone).day().month(.abbreviated).year()
    let before = midnight.addingTimeInterval(-60)
    let after = midnight.addingTimeInterval(60)
    func ms(_ date: Date) -> UInt64 { UInt64(date.timeIntervalSince1970 * 1000) }
    for offset: TimeInterval in [600, -600] {
        var row = try #require(PhoneDrawerSample.rows.first)
        let clock = PhoneModel.HostClock(recordID: row.recordID, offset: offset)
        let clocks = [row.recordID: clock]
        row.workspace.created = Int(ms(clock.now(at: before)))
        row.chats[0].activeMs = ms(clock.now(at: after))
        let dates = WorkspaceDates(timeZone: zone, nowMs: ms(now), rows: [row])
        let item = PhoneProjectTableRow(row, dates: dates, sources: [], clocks: clocks)
        #expect(item.created == before.formatted(stamp))
        #expect(item.lastChat == after.formatted(stamp))
        #expect(item.created != item.lastChat)
        let home = PhoneHomeValues.of(rows: [row], needsYou: 0, machines: [])
        let recent = try #require(PhoneActivity(home: home, now: now, clocks: clocks).recent.first)
        #expect(recent.localMs == ms(after))
        #expect(recent.row == row)

        #if os(macOS)
        var opened: [PhoneDrawerRow] = []
        let screen = PhoneProjectRows(layout: .table, rows: [row], details: PhoneAgentDetails(), displayedMonth: nil,
                                      now: now, clocks: clocks, open: { opened.append($0) }, inspect: { _ in })
            .environment(\.timeZone, zone)
            .frame(width: 320)
        let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        let target = try #require(a3012Nodes(view).first { $0.id == "project.workspace." + row.id })
        let label = target.object.accessibilityLabel?() ?? ""
        #expect(label.contains("Created \(before.formatted(stamp))"))
        #expect(label.contains("Last chat \(after.formatted(stamp))"))
        #expect(target.press())
        #expect(opened == [row])
        #endif
    }
}

@MainActor @Test func a4370_projectsRejectInvalidTimesAndNeverBorrowAnotherRecordsClock() throws {
    let now = try Date("2026-01-01T00:01:00Z", strategy: .iso8601)
    let ms = UInt64(now.timeIntervalSince1970 * 1000)
    let zone = try #require(TimeZone(secondsFromGMT: 0))
    var row = try #require(PhoneDrawerSample.rows.first)
    row.recordID = "café"
    row.workspace.created = Int(ms)
    row.chats[0].activeMs = ms
    let dates = WorkspaceDates(timeZone: zone, nowMs: ms, rows: [row])
    func item(_ offset: TimeInterval, record: String = "café") -> PhoneProjectTableRow {
        PhoneProjectTableRow(row, dates: dates, sources: [], clocks: [record: .init(recordID: record, offset: offset)])
    }
    let raw = PhoneProjectTableRow(row, dates: dates, sources: [])
    #expect(raw.created != nil && raw.lastChat != nil)
    #expect(item(600, record: "cafe\u{301}").created == raw.created)
    #expect(item(-600, record: "other").lastChat == raw.lastChat)
    for invalid: TimeInterval in [-1, .infinity, .nan] {
        #expect(item(invalid).created == nil)
        #expect(item(invalid).lastChat == nil)
    }
    row.chats = [.init(id: "first", title: "", state: .working, age: "", activeMs: ms - 1)]
    #expect(item(1).lastChat == nil)
    row.chats[0].activeMs = ms
    row.chats[0].createdMs = ms + 1
    #expect(item(1).lastChat == nil)
    row.chats[0].createdMs = ms
    row.chats.append(.init(id: "invalid", title: "", state: .working, age: "", activeMs: .max))
    #expect(item(1).lastChat == raw.lastChat)
    row.workspace.created = -1
    row.chats = []
    #expect(item(-1).created == nil)
    #expect(item(-1).lastChat == nil)
    row.workspace.created = Int(workspaceDateStartMs)
    #expect(item(1).created == nil)
}

import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func date68(_ value: String) throws -> UInt64 {
    let date = try #require(ISO8601DateFormatter().date(from: value))
    return UInt64(date.timeIntervalSince1970 * 1000)
}

private func activity68(_ row: HomeWorkspace, _ touched: UInt64?) -> HomeWorkspace {
    HomeWorkspace(hostID: row.hostID, hostName: row.hostName, workspaceID: row.workspaceID, name: row.name,
                  projectID: row.projectID, project: row.project, touchedMs: touched, progress: row.progress,
                  mark: row.mark, ports: row.ports, branch: row.branch, createdMs: row.createdMs)
}

@MainActor private func sample68() throws -> HomeWorkspaceDates {
    let bench = try A2207Bench(A959States())
    var rows = HomeOverviewData.workspaces(hosts: bench.hosts.hosts, agents: [], ports: { _, _ in [] })
    for index in rows.indices {
        rows[index].createdMs = try date68("2024-02-13T23:59:00Z")
        rows[index] = try activity68(rows[index], date68("2024-02-2\(index)T05:30:00Z"))
    }
    let zone = try #require(TimeZone(identifier: "Europe/Paris"))
    return try HomeWorkspaceDates(timeZone: zone, nowMs: date68("2024-03-31T12:00:00Z"), rows: rows)
}

@MainActor @Test func a3668_monthGridsRespectDaylightSavingMondayAndLeapYears() throws {
    let data = try sample68()
    let calendar = data.calendar
    let march = try #require(data.month(nil))
    let start = try #require(march.days.first)
    #expect(calendar.component(.weekday, from: start) == 2)
    #expect(march.days.count == 35 && march.weekdays.count == 7)
    let february = try #require(calendar.date(byAdding: .month, value: -1, to: march.start))
    let leap = try #require(data.month(february))
    #expect(leap.days.filter { calendar.component(.month, from: $0) == 2 }.count == 29)
    let day = try #require(leap.workspaces.keys.first)
    #expect(calendar.component(.day, from: day) == 14)
    #expect(leap.workspaces[day]?.count == data.rows.count && data.rows.count > 3)
    let april = try #require(calendar.date(byAdding: .month, value: 1, to: march.start))
    let next = try #require(data.month(april))
    #expect(next.start == next.days.first)
    #expect(Set(next.days).isDisjoint(with: march.days))
    let end = try #require(march.days.last)
    #expect(next.start.timeIntervalSince(end) == 23 * 3600)
}

@MainActor @Test func a3668_reversedFutureAndMissingDatesNeverProduceActivity() throws {
    let data = try sample68()
    var row = try #require(data.rows.first)
    row.createdMs = try date68("2020-12-01T04:00:00Z")
    var other = try #require(data.rows.last)
    for value in [UInt64.max, nil, try date68("2020-09-01T04:00:00Z")] {
        other = activity68(other, value)
        let live = try HomeWorkspaceDates(timeZone: data.calendar.timeZone, nowMs: date68("2026-03-31T12:00:00Z"), rows: [row, other])
        #expect(live.spans.map(\.row) == [row])
        let range = try #require(live.range(for: live.spans))
        #expect(range.contains(live.now))
        let span = try #require(live.spans.first)
        #expect(range.start <= span.start)
    }
}

@MainActor @Test func a3668_calendarAndTimelineShowReportedDatesAndMonthNavigation() async throws {
    let data = try sample68()
    let look = try A2207Bench(A959States()).model.look
    let now = try date68("2024-02-29T05:00:00Z")
    let live = HomeWorkspaceDates(timeZone: data.calendar.timeZone, nowMs: now, rows: data.rows)
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }

    for mode in [HomeWorkspaceMode.calendar, .timeline] {
        var opened: [String] = []
        let size = NSSize(width: 1050, height: 900)
        let page = HomeWorkspaceDateView(dates: live, width: size.width, mode: mode, look: look) { opened.append($0.id) }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(Color(look.tokens.work.color()))
        let root = NSHostingView(rootView: page)
        let window = host(root, size: size)
        defer { window.close() }
        @MainActor func item68(_ id: String) -> AnyObject? {
            var pending: [AnyObject] = [root]
            var seen = Set<ObjectIdentifier>()
            while let element = pending.popLast() {
                if !seen.insert(ObjectIdentifier(element)).inserted { continue }
                if element.accessibilityIdentifier?() == id { return element }
                pending += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        let first = try #require(live.rows.first)
        let target = "home.\(mode.rawValue.lowercased())." + first.id
        try await a35Until("the dated workspace") { item68(target) != nil }
        Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3668-\(mode.rawValue).png")
        try #require(item68(target)?.accessibilityPerformPress?() == true)
        #expect(opened == [first.id])
        if mode == .calendar {
            try #require(item68("home.month.next")?.accessibilityPerformPress?() == true)
            try await a35Until("next month without the workspace") { item68(target) == nil }
            try #require(item68("home.month.today")?.accessibilityPerformPress?() == true)
            try await a35Until("return to the current month") { item68(target) != nil }
            #expect(opened == [first.id])
        }
    }
}

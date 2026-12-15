import Foundation
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3672_stageColumnsKeepMatchingProjectsAndEveryRowOnItsMac() throws {
    var first = try #require(PhoneDrawerSample.rows.first)
    first.stage = .readyForPr
    first.workspace.branch = "branch-to-find"
    var second = first
    second.workspace.id = "second"
    second.stage = .UNRECOGNIZED(99)
    var third = first
    third.workspace.id = "third"
    third.stage = nil
    var other = first
    other.recordID = "another"
    other.workspace.branch = "unrelated"
    let rows = [second, first, third, other]
    let filter = PhoneAgentsFilter(query: "branch-to-find")
    let groups = filter.groups(rows: rows, projects: [], page: .projects)
    #expect(groups.count == 1)
    let group = try #require(groups.first)
    let columns = PhoneProjectLayout.columns(group.rows)
    #expect(columns.map(\.stage) == ["Ready for PR", "No stage"])
    #expect(columns.flatMap(\.rows).map(\.id) == [first.id, second.id, third.id])
    #expect(group.rows.count == 3 && group.agentCount == group.rows.flatMap(\.chats).count)
    #expect(PhoneProjectLayout.columns([]).isEmpty)
}

@MainActor @Test func a3672_localDateOverflowAndMissingTimelineActivityAreIndependent() throws {
    let zone = try #require(TimeZone(identifier: "America/New_York"))
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let before = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 1, minute: 30)))
    let after = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 3, minute: 30)))
    var rows = Array(PhoneDrawerSample.rows.prefix(5))
    for index in rows.indices {
        rows[index].workspace.created = Int(before.timeIntervalSince1970 * 1000)
        rows[index].chats[0].activeMs = UInt64(after.timeIntervalSince1970 * 1000)
    }
    rows[1].chats = []
    rows[2].chats[0].activeMs = UInt64(rows[2].workspace.created) - 1
    rows[3].chats[0].activeMs = .max
    rows[4].workspace.created = 0
    let dates = WorkspaceDates(timeZone: zone, nowMs: UInt64(after.timeIntervalSince1970 * 1000), rows: rows)
    let month = try #require(dates.month(nil))
    #expect(month.workspaces[calendar.startOfDay(for: before)]?.count == 4)
    #expect(month.undated.map(\.id) == [rows[4].id])
    let monday = try #require(month.days.first)
    #expect(calendar.component(.weekday, from: monday) == 2)
    #expect(dates.spans.map(\.id) == [rows[0].id])
    let span = try #require(dates.spans.first)
    #expect(span.end.timeIntervalSince(span.start) == 3600)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3672_everyLayoutRendersAndOpensTheExactWorkspaceAtLargeType() throws {
    var row = try #require(PhoneDrawerSample.rows.first)
    let now = PhoneIdeasSample.now
    row.workspace.created = Int(now.timeIntervalSince1970 * 1000)
    row.chats[0].activeMs = UInt64(row.workspace.created)
    for layout in PhoneProjectLayout.allCases {
        var opened = [String]()
        let screen = VStack(alignment: .leading) {
            PhoneProjectRows(layout: layout, rows: [row], details: PhoneAgentDetails(), displayedMonth: nil, now: now,
                             open: { opened.append($0.id) }, inspect: { _ in Issue.record("Unexpected agent selection") })
        }
        .frame(width: 314)
        let picture = try PhoneSnapshot.png(drawing: screen)
        Attachment.record(picture, named: "a3672-\(layout.rawValue).png")
        let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        let target = try #require(a3012Nodes(view).first { $0.id == "project.workspace." + row.id }, "\(layout.rawValue)")
        #expect(opened.isEmpty)
        #expect(target.press())
        #expect(opened == [row.id])
    }
}
#endif

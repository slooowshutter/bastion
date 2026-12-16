import Foundation
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

#if os(macOS)
import AppKit
#endif

@MainActor @Test func a4360_tableUsesReportedLocalDaysWithoutInferringMissingActivity() throws {
    let zone = try #require(TimeZone(identifier: "America/New_York"))
    let before = try Date("2026-03-08T04:30:00Z", strategy: .iso8601)
    let after = try Date("2026-03-08T07:30:00Z", strategy: .iso8601)
    let nowMs = UInt64(after.timeIntervalSince1970 * 1000)
    var row = try #require(PhoneDrawerSample.rows.first)
    row.workspace.created = Int(before.timeIntervalSince1970 * 1000)
    row.chats[0].activeMs = nowMs
    func item() -> PhoneProjectTableRow {
        PhoneProjectTableRow(row, dates: WorkspaceDates(timeZone: zone, nowMs: nowMs, rows: [row]), sources: [])
    }
    let stamp = Date.FormatStyle(timeZone: zone).day().month(.abbreviated).year()
    #expect(item().created == before.formatted(stamp))
    #expect(item().lastChat == after.formatted(stamp))
    #expect(item().created != item().lastChat)
    #expect(item().review == nil)
    for bad in [UInt64(0), UInt64(row.workspace.created) - 1, nowMs + 1, .max] {
        row.chats[0].activeMs = bad
        #expect(item().lastChat == nil)
    }
    row.chats = []
    #expect(item().lastChat == nil)
    for bad in [-1, 0, 1, Int(nowMs) + 1] {
        row.workspace.created = bad
        #expect(item().created == nil)
    }
}

@MainActor @Test func a4360_onlyCurrentUniqueReviewsAreReadWithTheWorkspaceAndOpenIt() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    var host = try #require(setup.model.hosts.first)
    let connection = try #require(setup.model.connection(ofRecord: host.id))
    host.work.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
    host.work.projects[0].kind = .git
    host.work.projects[0].organizationID = "org"
    host.work.projects[0].originURL = "git@github.com:team/board.git"
    host.work.workspaces[0].branch = "feature"
    let id = host.work.workspaces[0].workspaceID
    host.work.progress[id] = .with {
        $0.workspaceID = id
        $0.stage = .inReview
        $0.left = [
            .with { $0.id = "pr_open"; $0.state = .done; $0.url = "https://github.com/team/board/pull/42" },
            .with { $0.id = "merge"; $0.state = .notDone }
        ]
    }
    let now = try Date("2026-03-09T07:00:00Z", strategy: .iso8601)
    let ms = UInt64(now.timeIntervalSince1970 * 1000)
    let zone = try #require(TimeZone(identifier: "America/New_York"))
    host.work.workspaces[0].createdMs = ms
    host.work.chats[0].activeMs = ms
    func source() -> PhoneDrawerGroups { PhoneDrawerGroups(host, machine: "Home", connection: connection) }
    func current() throws -> PhoneDrawerRow {
        try #require(PhoneRoot.drawerRows(hosts: [host], facts: [:], now: now).first { $0.workspace.id == id })
    }
    let row = try current()
    let dates = WorkspaceDates(timeZone: zone, nowMs: ms, rows: [row])
    func number(_ item: PhoneDrawerRow, _ sources: [PhoneDrawerGroups]) -> UInt32? {
        PhoneProjectTableRow(item, dates: dates, sources: sources).review
    }
    let live = source()
    #expect(number(row, [live]) == 42)
    #expect(number(row, [live, live]) == nil)
    #expect(number(row, []) == nil)
    var changed = row
    changed.workspace.branch = "another"
    #expect(number(changed, [live]) == nil)
    host.work.progress[id]?.stage = .readyToMerge
    #expect(try number(current(), [live]) == 42)
    host.work.progress[id]?.left[1].url = "https://github.com/team/other/pull/42"
    #expect(try number(current(), [live]) == nil)
    host.state = .disconnected
    #expect(number(row, [source()]) == nil)
    host.state = .ready
    host.host.epoch = (host.host.epoch ?? 0) &+ 1
    #expect(number(row, [source()]) == nil)

    #if os(macOS)
    var opened: [PhoneDrawerRow] = []
    let screen = PhoneProjectRows(layout: .table, rows: [row], details: PhoneAgentDetails(), displayedMonth: nil,
                                  now: now, reviewSources: [live], open: { opened.append($0) },
                                  inspect: { _ in Issue.record("Unexpected inspection") })
        .environment(\.timeZone, zone)
        .frame(width: 314)
    let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let target = try #require(a3012Nodes(view).first { $0.id == "project.workspace." + row.id })
    let label = target.object.accessibilityLabel?() ?? ""
    let day = now.formatted(Date.FormatStyle(timeZone: zone).day().month(.abbreviated).year())
    #expect(label.contains("Pull request 42") && label.contains("feature"))
    #expect(label.contains("Created \(day)") && label.contains("Last chat \(day)"))
    #expect(opened.isEmpty)
    #expect(target.press())
    #expect(opened == [row])
    #endif
}

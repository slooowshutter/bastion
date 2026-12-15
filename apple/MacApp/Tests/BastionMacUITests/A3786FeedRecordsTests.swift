import AppKit
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionMacUI

@MainActor private struct FeedFixture86 {
    let host = BastionID.make()
    let workspace = BastionID.make()
    let chat = BastionID.make()
    let midnight: UInt64 = 1_767_225_600_000
    var started: UInt64 { midnight - 120_000 }

    func feed() throws -> WorkspaceFeed {
        let project = BNProject.with { $0.projectID = BastionID.make(); $0.name = "Reports" }
        let space = BNWorkspace.with {
            $0.projectID = project.projectID
            $0.workspaceID = workspace
            $0.state = .ready
            $0.createdMs = started
            $0.name = "Daily reports"
        }
        let chip = HostChip(id: "desktop", name: "Desktop", shortName: "Desk", colorHex: "")
        var state = WorkState()
        state.projects = [project]
        state.workspaces = [space]
        state.chats = [.with {
            $0.workspaceID = workspace
            $0.chatID = chat
            $0.title = "Handle a missing price"
            $0.activeMs = midnight + 60_000
            $0.createdMs = midnight - 100_000
        }]
        let source = WorkHost(chip: chip, work: state)
        let selected = WorkSelection(hostID: chip.id, workspace: space, project: project)
        let dots = [ChatDotInfo(id: chat, workspaceID: workspace, workspaceName: space.name,
                                chatTitle: state.chats[0].title, dot: .needsYou)]
        return try #require(WorkspaceFeed(selection: selected, hosts: [source],
                                          agents: DashboardState.make(hosts: [source], dots: dots).all))
    }

    func row(_ end: UInt64, owner: String? = nil) -> BNUsageRow {
        var row = BNUsageRow()
        row.chatID = owner ?? chat
        row.turnID = BastionID.make()
        row.keys = [workspace, row.chatID + "/" + row.turnID]
        row.turns = 1
        row.tsMs = end
        return row
    }

    func report(_ rows: [BNUsageRow], from: UInt64? = nil) throws -> WorkspaceTurnReport {
        var reply = BNUsageReport()
        reply.rows = rows
        return try #require(WorkspaceTurnReport(reply, hostID: host, workspaceID: workspace,
                                                fromMs: from ?? started, toMs: midnight + 90_000))
    }
}

@MainActor @Test func a3786_onlyCurrentChatsHaveTurnEventsAndMatchingActivityBecomesOneEntry() throws {
    let source = FeedFixture86()
    let feed = try source.feed()
    var billed = source.row(source.midnight + 60_000)
    billed.output.reported = 1
    billed.output.value = 52
    billed.durationMs = 5_000
    billed.costReportedUsd = 0.125
    let report = try source.report([billed, source.row(source.midnight - 1), source.row(source.started),
                                    source.row(source.midnight, owner: BastionID.make())])
    let result = feed.recording(report, verifiedHost: source.host)
    let records = result.history.filter { $0.id.hasPrefix("recorded/") }
    #expect(records.count == 2 && result.history.count == feed.history.count + 1)
    #expect(result.waiting == feed.waiting)
    #expect(result.count(.agents) == feed.count(.agents) + 1 && result.count(.code) == feed.count(.code))
    #expect(records.first?.agent?.id == source.chat)
    let words = try #require(records.first?.detail)
    #expect(words.contains("52 tokens (partial)") && words.contains(WorkspaceSpend.dollars(0.125)))
    #expect(!words.contains(billed.turnID) && !words.contains(billed.chatID))
    #expect(records.last?.detail == "Recorded turn · Usage amounts unavailable")
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = .gmt
    #expect(result.days(.agents, calendar: utc).map(\.events.count) == [1, 2])
    let group = try #require(result.groups(.agents, calendar: utc).first)
    #expect(group.id == source.chat && group.days.count == 2)
    let lanes = result.laneDays(calendar: utc)
    #expect(lanes.filter { $0.id != nil }.count == 2)
    #expect(lanes.filter { $0.id == nil }.flatMap(\.events) == feed.waiting)
    #expect(result.recording(report, verifiedHost: source.host) == result)
}

@MainActor @Test func a3786_missingReportsExpiredIdentitiesAndDuplicateChatsLeaveTheSnapshotAlone() throws {
    let source = FeedFixture86()
    let feed = try source.feed()
    let row = source.row(source.midnight)
    let report = try source.report([row])
    #expect(feed.recording(report, verifiedHost: BastionID.make()) == feed)
    let another = try FeedFixture86().feed()
    #expect(another.recording(report, verifiedHost: source.host) == another)
    let changed = try source.report([row], from: source.started + 1)
    #expect(feed.recording(changed, verifiedHost: source.host) == feed)
    let empty = try source.report([])
    #expect(feed.recording(empty, verifiedHost: source.host) == feed)
    var duplicate = feed
    let start = try #require(feed.history.first { $0.id.hasPrefix("start/") })
    duplicate.history.append(start)
    #expect(duplicate.recording(report, verifiedHost: source.host) == duplicate)
}

@MainActor @Test(arguments: WorkspaceFeed.Layout.allCases)
func a3786_measuredTurnInEachPresentation(_ layout: WorkspaceFeed.Layout) throws {
    _ = NSApplication.shared
    let source = FeedFixture86()
    let snapshot = try source.feed()
    var row = source.row(source.midnight + 60_000)
    row.costReportedUsd = 0.125
    row.output.value = 52
    row.output.reported = 1
    row.durationMs = 5_000
    let report = try source.report([row])
    let feed = snapshot.recording(report, verifiedHost: source.host)
    let size = NSSize(width: 460, height: 820)
    let view = WorkspaceTimeline(feed: feed, show: { _ in Issue.record("Opening a layout must not change the chat.") },
                                 openTest: { _ in Issue.record("Unexpected review.") }, live: false, layout: layout,
                                 figures: .init(report: report, check: { Issue.record("Unexpected read.") }))
    let root = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    let owner = host(root, size: size)
    defer { owner.close() }
    root.layoutSubtreeIfNeeded()
    let png = try Snapshotter.png(of: root, size: size, scale: 1)
    #expect(!png.isEmpty)
    Attachment.record(png, named: "a3786-\(layout.preferenceID).png")
}

import AppKit
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionMacUI

@MainActor private struct ReportDay4604 {
    let feed: WorkspaceFeed
    let usage: WorkspaceTurnReport
    let commits: BranchHistory
    let utc: Calendar
    let midnight: UInt64 = 1_767_225_600_000

    init(cut: Bool = false, overflow: Bool = false, duplicate: Bool = false) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        utc = calendar
        let start = midnight
        let project = BNProject.with {
            $0.projectID = BastionID.make()
            $0.kind = .git
            $0.settings.baseBranch = "main"
        }
        let space = BNWorkspace.with {
            $0.projectID = project.projectID
            $0.workspaceID = BastionID.make()
            $0.branch = "reports"
            $0.createdMs = start - 60_000
            $0.state = .ready
        }
        let chip = HostChip(id: "desktop", name: "Desk", shortName: "Desk", colorHex: "")
        let chat = BastionID.make()
        var work = WorkState()
        work.projects = [project]
        work.workspaces = [space]
        work.chats = [.with {
            $0.workspaceID = space.workspaceID
            $0.chatID = chat
            $0.createdMs = start
            $0.activeMs = start + 2_000
            $0.title = "Private chat title"
        }]
        work.progress[space.workspaceID] = .with {
            $0.workspaceID = space.workspaceID
            $0.updatedMs = start + 6_000
            $0.linesAdded = 999
            $0.tests = [
                .with { $0.id = "test"; $0.answer = .works; $0.answeredMs = start + 5_000 },
                .with { $0.id = duplicate ? "test" : "next"; $0.answer = .open }
            ]
        }
        let current = WorkSelection(hostID: chip.id, workspace: space, project: project)
        let source = WorkHost(chip: chip, work: work)
        let original = try #require(WorkspaceFeed(selection: current, hosts: [source], agents: []))
        let request = try #require(original.branch)
        let raw = BNBranchCommits.with {
            $0.target = request.target
            $0.head = String(repeating: "a", count: 40)
            $0.base = String(repeating: "b", count: 40)
            $0.cut = cut
            let head = $0.head
            $0.commits = [head, String(repeating: "c", count: 40)].map { sha in
                .with {
                    $0.sha = sha
                    $0.committedMs = start + 7_000
                    $0.subject = "Private commit message"
                    $0.files = 1
                    $0.linesAdded = overflow ? UInt64.max : 3
                    $0.linesRemoved = 1
                }
            }
        }
        let history = try BranchHistory(raw, request: request, hostID: chip.id)
        let verified = try #require(history)
        commits = verified
        let rows = BNUsageReport.with { response in
            response.rows = [chat, chat, BastionID.make()].map { owner in
                .with {
                    $0.chatID = owner
                    $0.turnID = BastionID.make()
                    $0.keys = [space.workspaceID, owner + "/" + $0.turnID]
                    $0.tsMs = start + 4_000
                    $0.turns = 1
                }
            }
        }
        let report = WorkspaceTurnReport(rows, hostID: chip.id, workspaceID: space.workspaceID,
                                         fromMs: space.createdMs, toMs: start + 10_000)
        let checked = try #require(report)
        usage = checked
        feed = original.recording(checked, verifiedHost: chip.id).including(verified)
    }

    func day(_ filter: WorkspaceFeed.Filter) throws -> WorkspaceFeed.Day {
        try #require(feed.readingDays(filter, layout: .report, calendar: utc).first)
    }

    func report(_ filter: WorkspaceFeed.Filter) throws -> FeedDayReport {
        FeedDayReport(day: try day(filter), calendar: utc, history: commits)
    }
}

@MainActor @Test func a4604_storyFollowsVisibleFactsAndKeepsWorkspaceTotalsSeparate() throws {
    let f = try ReportDay4604()
    let report = try f.report(.all)
    let chats = "1 chat started. 2 recorded turns ended in 1 chat."
    let changes = "2 commits on the checked branch added 6 lines and removed 2."
    let tests = "1 test received an answer."
    #expect(report.story == [chats, changes, tests].joined(separator: " "))
    #expect(report.heading == "What happened · 8 rows shown")
    #expect(f.usage.total.turns == 3)
    #expect(try f.report(.agents).story == chats)
    #expect(try f.report(.code).story == changes)
    #expect(try f.report(.checks).story == tests)
    #expect(try f.report(.checks).heading == "What happened · 1 row shown")
}

@MainActor @Test func a4604_ambiguousIncompleteAndOverflowingDataCannotClaimTotals() throws {
    let partial = try ReportDay4604(cut: true)
    #expect(try partial.report(.code).story == "Only part of the branch history is available.")
    let overflow = try ReportDay4604(overflow: true)
    #expect(try overflow.report(.code).story == "The report shows 2 commits on the checked branch.")
    let duplicate = try ReportDay4604(duplicate: true)
    #expect(try duplicate.report(.checks).story == nil)
    let day = try duplicate.day(.agents)
    func read(_ events: [WorkspaceFeed.Event]) -> FeedDayReport {
        FeedDayReport(day: .init(id: day.id, events: events), calendar: duplicate.utc, history: nil)
    }
    #expect(read(day.events + day.events).story == nil)
    #expect(read([]).story == nil)
    #expect(read([]).heading == "What happened · 0 rows shown")
    let unknown = FeedDayReport(day: .init(id: nil, events: day.events), calendar: duplicate.utc, history: nil)
    #expect(unknown.date == nil && unknown.story == nil)
    let code = try duplicate.day(.code)
    #expect(read(code.events).story == nil)
    let commit = code.events.first(where: \.commit)
    var stale = try #require(commit)
    #expect(stale.checkedCommit(in: duplicate.commits) != nil)
    stale.ms += 1
    #expect(stale.checkedCommit(in: duplicate.commits) == nil)
    stale.ms -= 1
    stale.fact = .commit(index: 0, sha: duplicate.commits.base)
    #expect(stale.checkedCommit(in: duplicate.commits) == nil)
}

@MainActor @Test func a4604_reportDateSharesTheVisibleCalendarAndDayLink() throws {
    let f = try ReportDay4604()
    let now = Date(timeIntervalSince1970: Double(f.midnight) / 1000)
    var calendar = f.utc
    calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
    let days = f.feed.readingDays(.all, layout: .report, calendar: calendar)
    let day = try #require(days.first)
    let link = try #require(FeedDayLink.today.heading(in: f.feed, layout: .report, filter: .all, now: now, calendar: calendar))
    let report = FeedDayReport(day: day, calendar: calendar, history: f.commits)
    #expect(day.id == link.date && days.count == 1)
    #expect(report.date == now.formatted(Date.FormatStyle(date: .complete, time: .omitted, calendar: calendar,
                                                          timeZone: calendar.timeZone)))
    #expect(try f.report(.all).date != report.date)
    #expect(FeedDayLink.yesterday.heading(in: f.feed, layout: .report, filter: .all, now: now, calendar: calendar) == nil)
}

@MainActor @Test func a4604_narrowReportReadsTheSummaryAndOpensOnlyTheChosenCommit() async throws {
    let f = try ReportDay4604()
    let day = try f.day(.all)
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let old = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: old), with: key) }

    var opened = 0
    let content = FeedDay(day: day, layout: .report, look: DashboardLook(Theme.style),
                          show: { _ in Issue.record("Unexpected chat") }, calendar: f.utc,
                          usage: .init(report: f.usage), commits: .init(report: f.commits, changes: { opened += 1 }))
    let root = NSHostingView(rootView: content.frame(width: 320))
    let window = host(root, size: NSSize(width: 320, height: 1_100))
    defer { window.close() }
    @MainActor func node(_ id: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let next = pending.popLast() {
            guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
            if next.accessibilityIdentifier?() == id { return next }
            pending += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    @MainActor func reads(_ id: String, _ text: String) -> Bool {
        guard let row = node(id) else { return false }
        let value: (() -> Any?)? = row.accessibilityValue
        return [row.accessibilityLabel?(), value?() as? String].compactMap { $0 }.contains { $0.contains(text) }
    }
    try await a35Until("day story, workspace figures and the visible event count") {
        reads("feed.report.story", "2 recorded turns") && reads("feed.report.events", "8 rows shown")
            && node("feed.report.date") != nil && node("feed.usage.workspaceDay") != nil
    }
    #expect(opened == 0 && !window.isVisible)
    let change = try #require(node("feed.changes.commit/0"))
    try #require(change.accessibilityPerformPress?() == true)
    try await a35Until("one checked Changes action") { opened == 1 }
}

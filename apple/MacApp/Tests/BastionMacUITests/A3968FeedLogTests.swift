import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func feed68() throws -> WorkspaceFeed {
    var work = WorkState()
    let project = BNProject.with { $0.projectID = "report"; $0.name = "Reports" }
    let space = BNWorkspace.with {
        $0.workspaceID = "charts"; $0.projectID = project.projectID; $0.name = "Daily charts"; $0.state = .ready
    }
    work.projects = [project]
    work.workspaces = [space]
    let chip = HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "")
    let selection = WorkSelection(hostID: chip.id, workspace: space, project: project)
    return try #require(WorkspaceFeed(selection: selection, hosts: [WorkHost(chip: chip, work: work)], agents: []))
}

@MainActor @Test func a3968_relativeDaysFollowLocalMidnightsEvenOverAShortDay() throws {
    var paris = Calendar(identifier: .gregorian)
    paris.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
    let yesterday = try #require(paris.date(from: DateComponents(year: 2026, month: 3, day: 29)))
    let today = try #require(paris.date(byAdding: .day, value: 1, to: yesterday))
    let older = try #require(paris.date(byAdding: .day, value: -1, to: yesterday))
    #expect(today.timeIntervalSince(yesterday) == 23 * 3600)
    #expect(FeedDayHeading.title(today, now: today, calendar: paris) == "Today")
    #expect(FeedDayHeading.title(yesterday, now: today, calendar: paris) == "Yesterday")
    #expect(FeedDayHeading.title(older, now: today, calendar: paris) == "2 days ago")
    #expect(FeedDayHeading.title(nil, now: today, calendar: paris) == "Time unknown")
    let next = FeedDayHeading.title(today, now: yesterday, calendar: paris)
    #expect(!next.contains("ago") && next != "Today" && next != "Yesterday" && !next.isEmpty)
    var utc = paris
    utc.timeZone = .gmt
    let recent = today.addingTimeInterval(-60)
    #expect(FeedDayHeading.title(recent, now: today, calendar: paris) == "Yesterday")
    #expect(FeedDayHeading.title(recent, now: today, calendar: utc) == "Today")
}

@MainActor @Test func a3968_knownSectionsReadForwardWithoutReversingTiesOrChangingSnapshots() throws {
    var feed = try feed68()
    let now = a959NowMs
    func event(_ id: String, _ ms: UInt64, _ kind: WorkspaceFeed.Filter = .agents) -> WorkspaceFeed.Event {
        .init(id: id, ms: ms, filter: kind, symbol: "checkmark", title: id)
    }
    feed.history = [event("now", now), event("z", now - 1), event("a", now - 1, .code),
                    event("previous", now - 86_400_000), event("unknown", 0)]
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let snapshot = feed.days(.all, calendar: calendar)
    let order = snapshot.flatMap(\.events)
    for mode in [WorkspaceFeed.Layout.timeline, .log, .cards] {
        let sections = feed.readingDays(.all, layout: mode, calendar: calendar)
        #expect(sections.flatMap(\.events).map(\.id) == ["previous", "z", "a", "now", "unknown"])
        #expect(sections.last?.id == nil)
        #expect(feed.readingDays(.agents, layout: mode, calendar: calendar).flatMap(\.events).map(\.id)
            == ["previous", "z", "now", "unknown"])
    }
    #expect(feed.readingDays(.all, layout: .report, calendar: calendar).flatMap(\.events) == order)
    #expect(feed.history == order)
}

@MainActor @Test func a3968_scrollLogKeepsTheDayAtTheTopAcrossWidths() async throws {
    var feed = try feed68()
    let now = WorkspaceStages.ms(.now)
    feed.history = (0..<80).map { number in
        WorkspaceFeed.Event(id: "step\(number)", ms: now, filter: .checks,
                            symbol: "checkmark", title: "Test \(number) completed")
    }
    func scroller(_ view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let value = scroller(child) { return value }
        }
        return nil
    }
    for width in [340, 820] {
        let view = NSHostingView(rootView: WorkspaceTimeline(feed: feed,
            show: { _ in Issue.record("Unexpected navigation") },
            openTest: { _ in Issue.record("Unexpected test") }, live: false, layout: .log))
        let size = NSSize(width: width, height: 520)
        let window = host(view, size: size)
        defer { window.close() }
        try await a35Until("the Log can scroll") {
            view.layoutSubtreeIfNeeded()
            guard let scroll = scroller(view), let document = scroll.documentView else { return false }
            return document.bounds.height > size.height * 2
        }
        let scroll = try #require(scroller(view))
        let document = try #require(scroll.documentView)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: document.bounds.height / 2))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await a35Until("the Log has scrolled past the first row") {
            view.layoutSubtreeIfNeeded()
            return scroll.contentView.bounds.minY > size.height
        }
        let shot = try Snapshotter.png(of: view, size: size, scale: 1)
        #expect(!shot.isEmpty)
        Attachment.record(shot, named: "a3968-log-\(width).png")
    }
}

import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func withFeed4252(_ check: @MainActor (AppModel, DockWindowController, String) async throws -> Void) async throws {
    let settings = AppearanceSettings.current
    defer { AppearanceSettings.current = settings }
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.motion = .less
    let source = BastionID.make(), other = BastionID.make()
    let organization = BastionID.make(), project = BastionID.make()
    let now = Date.now
    let today = Calendar.current.startOfDay(for: now)
    let yesterday = try #require(Calendar.current.date(byAdding: .day, value: -1, to: today))
    let snapshot = BNHostSnapshot.with { state in
        state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
        state.projects = [.with {
            $0.projectID = project; $0.organizationID = organization; $0.name = "Library"; $0.kind = .folder
        }]
        state.workspaces = [source, other].map { id in
            .with {
                $0.workspaceID = id; $0.projectID = project; $0.name = id == source ? "Review" : "Next"
                $0.state = .ready; $0.createdMs = WorkspaceStages.ms(yesterday)
            }
        }
        state.chats = (0..<40).map { index in
            .with {
                $0.chatID = BastionID.make(); $0.workspaceID = source; $0.agent = "codex"
                $0.title = "Report \(index)"; $0.createdMs = WorkspaceStages.ms(yesterday); $0.activeMs = WorkspaceStages.ms(now)
            }
        }
    }
    let queries = Shared(0)
    try await withFixApp(snapshot: snapshot, answer: { command in
        if case .usageQuery = command.body { queries.change { $0 += 1 } }
        return nil
    }) { app, host in
        let owner = host.controller
        let window = try #require(owner.window)
        try #require(!window.isVisible && !window.isKeyWindow)
        owner.feed.attach(app, visibility: { _ in true })
        try await a35Until("the in-memory workspace list") { app.hosts["rec-box"]?.work.workspaces.count == 2 }
        app.work.show(workspaceID: source, onHost: "rec-box")
        host.rootView.layoutSubtreeIfNeeded()
        owner.feed.layout = .timeline
        defer { owner.palette.close() }
        try await check(app, owner, other)
        #expect(!window.isVisible && !window.isKeyWindow)
        #expect(queries.value == 0)
    }
}

@MainActor @Test func a4252_theRequestedDayScrollsOnlyOnActivationAndReusesTheCurrentTab() async throws {
    try await withFeed4252 { _, owner, _ in
        let bar = owner.palette, panel = owner.feed
        let id = WorkspaceFeedPanel.id
        bar.open("?show=feed:feed-day-today", animated: false)
        #expect(bar.items.count == 1 && panel.dayRing == nil && owner.dock.panel(id) == nil)
        bar.runSelected()
        let view = try #require(owner.dock.panel(id)?.view)
        let link = try #require(panel.linkedDay)
        #expect(link.day == .today && link.calendar.isDateInToday(link.date))
        #expect(panel.dayRing?.moves == false && panel.headerRing == nil)
        @MainActor func scroll(_ root: NSView) -> NSScrollView? {
            if let value = root as? NSScrollView { return value }
            for child in root.subviews {
                if let value = scroll(child) { return value }
            }
            return nil
        }
        try await a35Until("the Today heading below yesterday's history") {
            view.layoutSubtreeIfNeeded()
            return (scroll(view)?.contentView.bounds.minY ?? 0) > 0
        }
        let clip = try #require(scroll(view)?.contentView)
        let offset = clip.bounds.minY
        bar.open(">?show=feed:feed-day-yesterday", animated: false)
        #expect(panel.linkedDay == link && clip.bounds.minY == offset)
        bar.runSelected()
        let previous = try #require(panel.linkedDay)
        #expect(previous.day == .yesterday && previous.calendar.isDateInYesterday(previous.date))
        try await a35Until("the earlier heading in the same Feed") {
            view.layoutSubtreeIfNeeded()
            return clip.bounds.minY < offset
        }
        #expect(owner.dock.panel(id)?.view === view && panel.layout == .timeline)
        panel.open()
        #expect(panel.dayRing == nil && panel.linkedDay == nil)
    }
}

@MainActor @Test func a4252_dayLinksRecheckTheCurrentGroupingAndWorkspaceWithoutChangingAnySelection() async throws {
    try await withFeed4252 { app, owner, other in
        let bar = owner.palette, panel = owner.feed
        let command = "?show=feed:feed-day-today"
        for layout in [WorkspaceFeed.Layout.lanes, .byChat] {
            panel.layout = layout
            bar.open(command, animated: false)
            #expect(bar.items.isEmpty && bar.note != nil && panel.feed == nil && panel.layout == layout)
        }
        panel.layout = .cards
        bar.open(command, animated: false)
        let old = try #require(bar.items.first)
        panel.layout = .log
        panel.layout = .cards
        old.run()
        #expect(panel.feed == nil && panel.linkedDay == nil)
        bar.open(command, animated: false)
        bar.runSelected()
        let feed = try #require(panel.feed)
        #expect(panel.linkedDay?.day == .today)
        panel.selectActivity(.code, in: feed.key)
        #expect(panel.dayRing == nil)
        bar.open(command, animated: false)
        #expect(bar.items.isEmpty && bar.note != nil)
        bar.open("?show=feed:feed-day-yesterday", animated: false)
        bar.runSelected()
        #expect(panel.linkedDay?.filter == .code && panel.activity == .code)
        panel.layout = .report
        #expect(panel.dayRing == nil)
        panel.selectActivity(.agents, in: feed.key)
        bar.open(command, animated: false)
        let stale = try #require(bar.items.first)
        panel.selectActivity(.checks, in: feed.key)
        panel.selectActivity(.agents, in: feed.key)
        stale.run()
        #expect(panel.dayRing == nil && panel.activity == .agents)
        bar.open(command, animated: false)
        bar.runSelected()
        #expect(panel.linkedDay?.layout == .report)
        app.work.show(workspaceID: other, onHost: "rec-box")
        owner.root.layoutSubtreeIfNeeded()
        panel.follow()
        #expect(panel.dayRing == nil)
        bar.open(command, animated: false)
        #expect(bar.items.isEmpty && app.work.selectedWorkspaceID == other)
    }
}

@MainActor @Test func a4252_yesterdayUsesLocalCalendarDaysAndIgnoresUnknownDates() async throws {
    try await withFeed4252 { _, owner, _ in
        owner.feed.open()
        var feed = try #require(owner.feed.feed)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
        let previous = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 29)))
        let today = try #require(calendar.date(byAdding: .day, value: 1, to: previous))
        feed.history = [
            .init(id: "past", ms: WorkspaceStages.ms(previous), filter: .checks, symbol: "checkmark", title: "Complete"),
            .init(id: "unknown", ms: 0, filter: .checks, symbol: "checkmark", title: "No timestamp")
        ]
        let yesterday = FeedDayLink.yesterday.heading(in: feed, layout: .log, filter: .checks, now: today, calendar: calendar)
        #expect(yesterday?.date == previous)
        #expect(FeedDayLink.today.heading(in: feed, layout: .log, filter: .all, now: today, calendar: calendar) == nil)
        #expect(FeedDayLink.yesterday.heading(in: feed, layout: .log, filter: .agents, now: today, calendar: calendar) == nil)
    }
}

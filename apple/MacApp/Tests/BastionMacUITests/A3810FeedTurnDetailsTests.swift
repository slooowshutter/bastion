import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private struct A3810Usage {
    let workspace = BastionID.make()
    let chat = BastionID.make()
    let other = BastionID.make()
    let deleted = BastionID.make()
    let reads = Shared(0)
    // Local midnight on either side of the spring clock change in New York.
    let start: UInt64 = 1_772_946_000_000
    let next: UInt64 = 1_773_028_800_000

    var snapshot: BNHostSnapshot {
        var source = BNHostSnapshot()
        let organization = BastionID.make()
        let project = BastionID.make()
        source.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
        source.projects = [.with {
            $0.projectID = project
            $0.organizationID = organization
            $0.name = "Invoices"
            $0.kind = .folder
            $0.createdMs = start - 100_000
        }]
        source.workspaces = [.with {
            $0.projectID = project
            $0.workspaceID = workspace
            $0.name = "Reports"
            $0.state = .ready
            $0.createdMs = start - 60_000
        }]
        source.chats = [chat, other].map { id in
            .with {
                $0.workspaceID = workspace
                $0.chatID = id
                $0.title = id == chat ? "Billing" : "Discussion"
                $0.agent = "codex"
                $0.createdMs = start - 10_000
                $0.activeMs = start + 123
            }
        }
        return source
    }

    var report: BNUsageReport {
        func row(_ id: String, _ at: UInt64) -> BNUsageRow {
            var value = BNUsageRow()
            value.chatID = id
            value.turnID = BastionID.make()
            value.keys = [workspace, id + "/" + value.turnID]
            value.tsMs = at
            value.turns = 1
            return value
        }
        var measured = row(chat, start + 123)
        measured.durationMs = 321
        measured.costReportedUsd = 0.00125
        measured.output.reported = 1
        measured.output.value = 52
        var omitted = row(deleted, next - 1)
        omitted.output.reported = 1
        omitted.output.value = 99
        var value = BNUsageReport()
        value.rows = [measured, row(chat, start + 123), row(chat, start - 1), omitted, row(chat, next)]
        return value
    }

    @MainActor func run(_ test: @MainActor (AppModel, DockAppHost, WorkspaceFeedPanel, FeedFigures.Display, WorkspaceFeed) async throws -> Void) async throws {
        let reply = report
        try await withFixApp(snapshot: snapshot, answer: { command in
            guard case .usageQuery(let query) = command.body, query.groupBy == [.workspace, .turn] else { return nil }
            reads.change { $0 += 1 }
            return .usageReport(reply)
        }) { app, host in
            try await a35Until("the live billing workspace") { app.hosts["rec-box"]?.work.chats.count == 2 }
            app.chat.now = { Date(timeIntervalSince1970: Double(next) / 1_000 + 60) }
            let panel = host.controller.feed
            panel.attach(app, visibility: { _ in true })
            // As in DashboardController.openChat, select the chat before
            // the workspace change makes the window follow that selection.
            app.chat.show(other, inWorkspace: workspace)
            app.work.show(workspaceID: workspace, onHost: "rec-box")
            try #require(app.chat.shown?.chatID == other)
            panel.open()
            panel.layout = .log
            host.rootView.layoutSubtreeIfNeeded()
            try await a35Until("the Log is ready") { panel.figures.display?.check != nil }
            #expect(reads.value == 0)
            panel.figures.display?.check?()
            try await a35Until("the checked workspace report") { panel.figures.display?.report != nil }
            let display = try #require(panel.figures.display)
            let current = try #require(panel.feed)
            try await test(app, host, panel, display, panel.figures.includingRecords(in: current))
        }
    }
}

@MainActor @Test func a3810_dailyUsageIncludesDeletedChatsAndHonorsCalendarAndScope() async throws {
    let data = A3810Usage()
    try await data.run { _, _, _, display, feed in
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let day = Date(timeIntervalSince1970: Double(data.start) / 1_000)
        let totals = try #require(display.figures(on: day, calendar: calendar))
        #expect(totals.turns == 3 && totals.chats == 2 && totals.tokens == 151)
        #expect(totals.durationMs == 321 && totals.durationPartial && totals.costPartial)
        #expect(display.figures(on: day.addingTimeInterval(-1), calendar: calendar)?.turns == 1)
        #expect(display.figures(on: Date(timeIntervalSince1970: Double(data.next) / 1_000), calendar: calendar)?.turns == 1)
        #expect(display.figures(on: .distantPast, calendar: calendar) == nil)
        #expect(display.figures(on: nil, calendar: calendar) == nil)
        #expect(!feed.history.contains(where: { $0.chatID == data.deleted }))
        for layout in WorkspaceFeed.Layout.allCases {
            for filter in WorkspaceFeed.Filter.allCases {
                let allowed = layout != .byChat && (filter == .all || filter == .agents)
                #expect((display.daily(in: feed, layout: layout, filter: filter) != nil) == allowed)
            }
        }
        let tied = feed.history.filter { $0.turn?.endMs == data.start + 123 }
        try #require(tied.count == 2)
        #expect(tied.map(\.id) == ["recorded/0", "recorded/1"])
        let measured = try #require(tied.first?.turn)
        let missing = try #require(tied.last?.turn)
        let details = FeedTurnDetail.details(measured, calendar: calendar)
        #expect(details.first?.contains("00:00:00.123") == true)
        #expect(details.contains("Duration 321 ms") && details.contains("Tokens 52 (partial)") && details.contains("Cost 0.00125 USD"))
        #expect(FeedTurnDetail.details(missing, calendar: calendar).dropFirst().allSatisfy { $0.contains("not reported") })
        #expect(data.reads.value == 1)
    }
}

@MainActor private func a3810Node(_ view: NSView, _ id: String) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var nodes = [view as AnyObject]
    var seen = Set<ObjectIdentifier>()
    while let node = nodes.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == id { return node }
        nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a3810_logDisclosuresAreIndependentAndCloseWithTheReport() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = application.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = application.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    let data = A3810Usage()
    try await data.run { app, host, panel, display, feed in
        let view = try #require(host.dockView.panel(WorkspaceFeedPanel.id)?.view)
        view.frame = NSRect(x: 0, y: 0, width: 340, height: 1900)
        let toggle = "feed.turn.toggle.0"
        let detail = "feed.turn.detail.0"
        try await a35Until("visible workspace totals and a named disclosure") {
            a3810Node(view, "feed.usage.workspaceDay") != nil && a3810Node(view, toggle)?.accessibilityLabel?()?.contains("Billing") == true
        }
        let button = try #require(a3810Node(view, toggle))
        try #require(button.accessibilityPerformPress?() == true)
        try await a35Until("one measured turn with a verified chat action") {
            a3810Node(view, detail) != nil && a3810Node(view, "feed.open.recorded/0") != nil
        }
        #expect(a3810Node(view, "feed.turn.detail.1") == nil)
        for width in [340, 740] {
            view.frame.size.width = CGFloat(width)
            Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3810-\(width).png")
        }
        #expect(data.reads.value == 1)
        let event = try #require(feed.history.first { $0.turn?.id == 0 })
        let expired = try #require(display.chatAction(for: event))
        display.check?()
        try await a35Until("a fresh report with no disclosure retained") {
            panel.figures.display?.report != nil && a3810Node(view, toggle) != nil && a3810Node(view, detail) == nil
        }
        try #require(app.chat.shown?.chatID == data.other)
        expired()
        #expect(app.chat.shown?.chatID == data.other)
        let fresh = try #require(panel.figures.display?.chatAction(for: event))
        fresh()
        #expect(app.chat.shown?.chatID == data.chat)
        #expect(data.reads.value == 2)
    }
}

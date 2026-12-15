import AppKit
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionMacUI

private struct A3922Turns: Sendable {
    let owner = BastionID.make()
    let project = BastionID.make()
    let workspace = BastionID.make()
    let chat = BastionID.make()
    let other = BastionID.make()
    let end: UInt64 = 1_792_891_800_000 // 2026-10-25 01:30 UTC, the repeated hour in Paris.
    var first: UInt64 { end - 3_600_000 }
    var start: UInt64 { end - 172_800_000 }
    let checks = Shared(0)
    let details = Shared<[BNUsageQuery]>([])
    let extra = Shared(0)

    var snapshot: BNHostSnapshot {
        .with { state in
            state.organizations = [.with { $0.organizationID = owner; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = owner; $0.kind = .folder
                $0.name = "Reports"; $0.createdMs = start - 10_000
            }]
            state.workspaces = [.with {
                $0.projectID = project; $0.workspaceID = workspace; $0.name = "Schedule"
                $0.state = .ready; $0.createdMs = start
            }]
            state.chats = [chat, other].map { id in
                .with {
                    $0.chatID = id; $0.workspaceID = workspace; $0.agent = "codex"
                    $0.title = id == chat ? "Deadlines" : "Meeting"
                    $0.createdMs = start + 1_000; $0.activeMs = end
                }
            }
        }
    }

    func turn(_ name: String, _ id: String, _ time: UInt64) -> BNUsageRow {
        .with {
            $0.chatID = id; $0.turnID = name; $0.tsMs = time; $0.turns = 1
            $0.keys = [workspace, id + "/" + name]
            if name == "measured" {
                $0.durationMs = 321; $0.costReportedUsd = 0.125
                $0.output.value = 52; $0.output.reported = 1
            }
        }
    }

    var rows: [BNUsageRow] {
        [turn("measured", chat, first), turn("later", chat, end), turn("also", other, end),
         turn("old", chat, start + 5_000), turn("unknown", BastionID.make(), first),
         turn("before", chat, start)]
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .usageQuery(let query) where query.groupBy == [.workspace, .turn]:
            checks.change { $0 += 1 }
            return .usageReport(.with { $0.rows = rows })
        case .usageQuery(let query) where query.groupBy.contains(.turnStatus):
            details.change { $0.append(query) }
            var value = turn("measured", chat, first)
            value.keys += ["completed", "reported", "reported"]
            return .usageReport(.with { $0.rows = [value] })
        case .readTurnPreview, .usageQuery:
            extra.change { $0 += 1 }
            return nil
        default: return nil
        }
    }

    @MainActor func recorded(tie: Bool = false) throws -> WorkspaceFeed {
        let state = snapshot
        var work = WorkState()
        work.projects = state.projects
        work.workspaces = state.workspaces
        work.chats = state.chats
        let box = WorkHost(chip: HostChip(id: "desk", name: "Desktop", shortName: "Desk", colorHex: ""), work: work)
        let selected = WorkSelection(hostID: box.chip.id, workspace: state.workspaces[0], project: state.projects[0])
        let waiting = ChatDotInfo(id: chat, workspaceID: workspace, workspaceName: state.workspaces[0].name,
                                  chatTitle: state.chats[0].title, dot: .needsYou)
        let agents = DashboardState.make(hosts: [box], dots: [waiting]).all
        let feed = try #require(WorkspaceFeed(selection: selected, hosts: [box], agents: agents))
        let reply = BNUsageReport.with { $0.rows = rows + (tie ? [turn("simultaneous", chat, end)] : []) }
        let report = try #require(WorkspaceTurnReport(reply, hostID: owner, workspaceID: workspace, fromMs: start, toMs: end + 1))
        return feed.recording(report, verifiedHost: owner)
    }
}

@MainActor @Test func a3922_turnOnlyDaysRetainDistinctEndsTiesAndOnlyMatchedChats() throws {
    let source = A3922Turns()
    let feed = try source.recorded(tie: true)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
    let days = feed.laneDays(calendar: calendar)
    try #require(days.count == 3)
    let only = days[0]
    #expect(only.lanes.count == 2 && only.events.count == 4 && only.events.allSatisfy { $0.turn != nil })
    #expect(days[1].events.filter { $0.turn != nil }.map(\.ms) == [source.start + 5_000])
    #expect(days[2].id == nil && days[2].events == feed.waiting)
    #expect(days[2].events.first?.laneClock(calendar) == "Time unknown")
    let lane = try #require(only.lanes.first { $0.id == source.chat })
    let marks = lane.marks(from: source.first, to: source.end, columns: 4)
    #expect(marks.map(\.events.count) == [1, 2])
    let measured = try #require(marks.first?.events.first)
    let later = try #require(marks.last?.events.first)
    #expect(measured.laneClock(calendar) == later.laneClock(calendar))
    let words = measured.laneHelp(calendar)
    #expect(words.contains("02:30:00.000") && words.contains("321 ms") && words.contains("0.125 USD"))
    #expect(words.contains("52 (partial)") && !words.contains(source.chat) && !words.contains("measured"))
    let missing = later.laneHelp(calendar)
    #expect(missing.contains("Duration not reported") && missing.contains("Cost not reported") && missing.contains("Tokens not reported"))
    #expect(only.revealing(measured, under: .agents) == .agents && days[1].revealing(measured, under: .checks) == nil)
    var utc = calendar
    utc.timeZone = .gmt
    #expect(measured.laneHelp(utc).contains("00:30:00.000") && later.laneHelp(utc).contains("01:30:00.000"))
}

@MainActor private func a3922Node(_ view: NSView, _ id: String) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var nodes = [view as AnyObject]
    var seen = Set<ObjectIdentifier>()
    while let element = nodes.popLast() {
        guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
        if element.accessibilityIdentifier?() == id { return element }
        nodes += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor private func a3922Accessibility(_ test: @MainActor () async throws -> Void) async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
    try await test()
}

@MainActor @Test func a3922_keyboardMarkRepresentsOneTurnAndRevealsItsFilteredRow() async throws {
    try await a3922Accessibility {
        let source = A3922Turns()
        var feed = try source.recorded()
        feed.history += (0..<80).map { index in
            WorkspaceFeed.Event(id: "code/\(index)", ms: source.end, filter: .code, symbol: "folder", title: "Workspace update")
        }
        let view = NSHostingView(rootView: WorkspaceTimeline(
            feed: feed, show: { _ in Issue.record("Mark opened a chat") }, openTest: { _ in Issue.record("Mark opened a check") },
            live: false, layout: .lanes, filter: .checks))
        let window = host(view, size: NSSize(width: 720, height: 900))
        defer { window.close() }
        let mark = "feed.mark.recorded/0", row = "feed.turn.lane.0"
        try await a35Until("the dimmed measured turn") { a3922Node(view, mark) != nil }
        let button = try #require(a3922Node(view, mark))
        let label = try #require(button.accessibilityLabel?() ?? nil)
        #expect(label.contains("Deadlines") && label.contains("Duration 321 ms") && label.contains("0.125 USD"))
        #expect(a3922Node(view, row) == nil)
        try #require(button.accessibilityPerformPress?() == true)
        @MainActor func scrolled(_ root: NSView) -> Bool {
            if let scroll = root as? NSScrollView, scroll.contentView.bounds.minY > 0 { return true }
            return root.subviews.contains { scrolled($0) }
        }
        try await a35Until("the matching row after a filter reset") { scrolled(view) && a3922Node(view, row) != nil }
        #expect(a3922Node(view, "feed.turn.inspect.0") == nil)
    }
}

@MainActor private func a3922Days(_ view: NSView, title: String) -> NSMenu? {
    if let button = view as? NSPopUpButton, button.itemTitles.contains(title) { return button.menu }
    for child in view.subviews {
        if let menu = a3922Days(child, title: title) { return menu }
    }
    return nil
}

@MainActor @Test func a3922_changingDayDismissesInspectionAndRetiresPendingReads() async throws {
    let source = A3922Turns()
    try await a3922Accessibility {
        try await withFixApp(snapshot: source.snapshot, answer: { source.answer($0) }) { app, host in
            try await a35Until("the live workspace") { app.hosts["rec-box"]?.work.chats.count == 2 }
            app.chat.now = { Date(timeIntervalSince1970: Double(source.end) / 1000 + 60) }
            let panel = host.controller.feed
            panel.attach(app, visibility: { _ in true })
            app.chat.show(source.other, inWorkspace: source.workspace)
            app.work.show(workspaceID: source.workspace, onHost: "rec-box")
            panel.open()
            panel.layout = .lanes
            host.rootView.layoutSubtreeIfNeeded()
            let view = try #require(host.dockView.panel(WorkspaceFeedPanel.id)?.view)
            view.frame = NSRect(x: 0, y: 0, width: 340, height: 1900)
            @MainActor func node(_ id: String) -> AnyObject? { a3922Node(view, id) }
            @MainActor func pick(_ index: Int) throws {
                let feed = try #require(panel.feed)
                let days = panel.figures.includingRecords(in: feed).laneDays()
                let title = days[index].label
                let menu = try #require(a3922Days(view, title: title))
                let item = try #require(menu.items.firstIndex { $0.title == title })
                menu.performActionForItem(at: item)
            }

            try await a35Until("Check usage") { panel.figures.display?.check != nil }
            #expect(source.checks.value == 0 && node("feed.turn.inspect.0") == nil)
            panel.figures.display?.check?()
            let inspect = "feed.turn.inspect.0"
            try await a35Until("the explicit report finishes") { panel.figures.display?.busy == false }
            let display = try #require(panel.figures.display)
            let report = try #require(display.report)
            #expect(report.records.count == source.rows.count)
            let feed = try #require(panel.feed)
            let matching = panel.figures.includingRecords(in: feed)
            let event = try #require(matching.laneDays().first?.events.first { $0.turn?.id == 0 })
            #expect(display.chatAction(for: event) != nil)
            view.layoutSubtreeIfNeeded()
            Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3922-before.png")
            let mark = "feed.mark.recorded/0"
            try await a35Until("the measured mark in the latest day") { node(mark) != nil }
            #expect(source.checks.value == 1 && source.details.value.isEmpty)
            try #require(node(mark)?.accessibilityPerformPress?() == true)
            try await a35Until("a verified lane row in the latest day") { node(inspect) != nil }
            #expect(app.chat.shown?.chatID == source.other && source.details.value.isEmpty)
            try #require(node(inspect)?.accessibilityPerformPress?() == true)
            try await a35Until("the exact turn chart") { node("agent.turns.preview") != nil }
            let request = try #require(source.details.value.first)
            #expect(request.filter.map(\.values) == [[source.workspace], [source.chat], [source.chat + "/measured"]])
            Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3922-narrow.png")
            try pick(1)
            try await a35Until("the earlier day with no private detail") {
                node("feed.turn.inspect.3") != nil && node(inspect) == nil && node("agent.turns.preview") == nil
            }
            try pick(0)
            try await a35Until("the previous mark") { node(mark) != nil }
            try #require(node(mark)?.accessibilityPerformPress?() == true)
            try await a35Until("the latest day without prior disclosures") { node(inspect) != nil && node("agent.turns.preview") == nil }
            try #require(node(inspect)?.accessibilityPerformPress?() == true)
            try pick(1)
            try await a35Until("the old day retires the queued inspection") { node("feed.turn.inspect.3") != nil }
            #expect(source.details.value.count == 1 && source.extra.value == 0 && source.checks.value == 1)
            #expect(app.chat.shown?.chatID == source.other)
            try #require(node("feed.open.recorded/3")?.accessibilityPerformPress?() == true)
            try await a35Until("verified Open chat on the earlier day") { app.chat.shown?.chatID == source.chat }
        }
    }
}

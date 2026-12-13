import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor private func a3220Feed() throws -> WorkspaceFeed {
    let midnight: UInt64 = 1_767_225_600_000
    let project = BNProject.with { $0.projectID = "p"; $0.name = "Bastion" }
    let space = BNWorkspace.with {
        $0.workspaceID = "w"; $0.projectID = "p"; $0.state = .ready
        $0.name = "Weekly sales"; $0.branch = "reports"; $0.createdMs = midnight - 180_000
    }
    var work = WorkState()
    work.projects = [project]
    work.workspaces = [space]
    work.chats = ["a", "b"].map { id in
        .with {
            $0.chatID = id; $0.workspaceID = "w"; $0.agent = "codex"
            $0.title = "Handle a missing price"; $0.createdMs = midnight - 60_000
            $0.activeMs = midnight + 140_000
        }
    }
    work.progress["w"] = .with {
        $0.workspaceID = "w"; $0.stage = .inReview; $0.next = "next: test the chart with no orders"
        $0.waitsOn = .you; $0.linesAdded = 30; $0.linesRemoved = 14; $0.updatedMs = midnight + 160_000
        $0.tests = [
            .with { $0.id = "t"; $0.title = "No orders yet" },
            .with { $0.id = "u"; $0.title = "Day view"; $0.answer = .works; $0.answeredMs = midnight + 42_000 },
        ]
    }
    let host = WorkHost(chip: HostChip(id: "desk", name: "Home Mac", shortName: "Home", colorHex: ""), work: work)
    let selected = WorkSelection(hostID: "desk", workspace: space, project: project)
    let dots = work.chats.map {
        ChatDotInfo(id: $0.chatID, workspaceID: "w", workspaceName: space.name, chatTitle: $0.title, dot: $0.chatID == "a" ? .needsYou : .working)
    }
    let agents = DashboardState.make(hosts: [host], dots: dots).all
    return try #require(WorkspaceFeed(selection: selected, hosts: [host], agents: agents))
}

@MainActor @Test func a3220_localDaysAndUnknownWaitsDoNotDependOnTheActivityFilter() throws {
    let feed = try a3220Feed()
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let days = feed.laneDays(calendar: calendar)
    try #require(days.count == 3)
    #expect(days.map(\.events.count) == [4, 3, 2])
    #expect(days[0].lanes.map(\.id) == [nil, "a", "b"])
    #expect(days[0].lanes.compactMap(\.id).count == 2)
    #expect(days[2].label == "Time unknown")
    let onlyWaits = days[2].events.allSatisfy(\.pending)
    #expect(onlyWaits)
    #expect(WorkspaceFeed.summary(days[0].events) == "2 chats · 4 events")
    for filter in WorkspaceFeed.Filter.allCases {
        let lanes = days.flatMap(\.lanes).flatMap(\.events).filter(filter.includes)
        #expect(lanes.count == feed.count(filter))
        let report = feed.days(filter, calendar: calendar).flatMap(\.lanes).flatMap(\.events) + feed.waiting.filter(filter.includes)
        #expect(lanes.map(\.id).sorted() == report.map(\.id).sorted())
    }
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
    #expect(feed.laneDays(calendar: calendar).map(\.events.count) == [7, 2])
    let mark = try #require(days[0].events.first { $0.chatID == "a" })
    #expect(days[0].revealing(mark, under: .agents) == .agents)
    #expect(days[0].revealing(mark, under: .checks) == .all)
    #expect(days[1].revealing(mark, under: .all) == nil)
    var stale = mark
    stale.detail = "Earlier activity"
    #expect(days[0].revealing(stale, under: .checks) == nil)
}

@MainActor @Test func a3220_denseAndSimultaneousMarksShareSpaceWithoutLosingAnEvent() throws {
    var feed = try a3220Feed()
    feed.history = []
    feed.waiting = []
    #expect(feed.laneDays().isEmpty)
    let start: UInt64 = 1_767_225_600_000
    let events = (0..<2_000).map { index in
        WorkspaceFeed.Event(id: "check/\(index)", ms: start + UInt64(index % 10), filter: .checks, symbol: "checklist", title: "Test")
    }
    let lane = WorkspaceFeed.Lane(id: nil, events: events)
    for count in [0, 1, 7, 30] {
        let marks = lane.marks(from: start, to: start + 9, columns: count)
        #expect(marks.count <= max(1, count))
        #expect(Set(marks.flatMap(\.events).map(\.id)).count == events.count)
        #expect(marks.allSatisfy { $0.column >= 0 && $0.column < max(1, count) })
    }
    #expect(lane.marks(from: start, to: start, columns: 5).map(\.column) == [2])
}

@MainActor private func a3220Find(_ root: NSView, id: String, press: Bool = false) -> Bool {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    root.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [root]
    while let node = stack.popLast() {
        if node.accessibilityIdentifier?() == id, !press || node.accessibilityPerformPress?() == true { return true }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return false
}

@MainActor @Test func a3220_aDimmedMarkRevealsItsRowWithoutOpeningTheChat() async throws {
    var feed = try a3220Feed()
    let ms = try #require(feed.history.first?.ms)
    feed.history.insert(contentsOf: (0..<80).map { index in
        WorkspaceFeed.Event(id: "change/\(index)", ms: ms, filter: .code, symbol: "folder", title: "Workspace update")
    }, at: 0)
    var opened: [String] = []
    let view = NSHostingView(rootView: WorkspaceTimeline(
        feed: feed, show: { opened.append($0.id) }, openTest: { opened.append($0.id) }, live: false, layout: .lanes, filter: .checks))
    let window = host(view, size: NSSize(width: 720, height: 900))
    defer { window.close() }
    let mark = "feed.mark.activity/a", link = "feed.open.activity/a"
    try await waitUntil("the strip exposes the chat mark", seconds: 10) { a3220Find(view, id: mark) }
    #expect(!a3220Find(view, id: link))
    try #require(a3220Find(view, id: mark, press: true))
    func scrolled(_ view: NSView) -> Bool {
        if let scroll = view as? NSScrollView, scroll.contentView.bounds.minY > 0 { return true }
        return view.subviews.contains { scrolled($0) }
    }
    try await waitUntil("the mark scrolls to the chat's row", seconds: 10) { scrolled(view) && a3220Find(view, id: link) }
    #expect(opened.isEmpty)
    try #require(a3220Find(view, id: link, press: true))
    #expect(opened == ["a"])
}

@MainActor @Test func a3220_theReportOpensOnlyTheLiveChatOfItsWorkspace() async throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    owner.feed.open()
    let snapshot = try #require(owner.feed.feed)
    let event = try #require(snapshot.history.first { $0.agent != nil })
    let view = NSHostingView(rootView: WorkspaceTimeline(
        feed: snapshot, show: owner.feed.show, openTest: { _ in }, live: false, layout: .report))
    let window = host(view, size: NSSize(width: 720, height: 900))
    defer { window.close() }
    let link = "feed.open." + event.id
    try await waitUntil("the report offers a chat", seconds: 10) { a3220Find(view, id: link) }
    try #require(a3220Find(view, id: link, press: true))
    #expect(owner.chat?.shown?.chatID == event.chatID && owner.chat?.shown?.hostID == snapshot.key.hostID)
    owner.feed.open()
    owner.work?.hosts = { [] }
    try #require(a3220Find(view, id: link, press: true))
    #expect(owner.feed.feed == nil)
    #expect(owner.dock.model.group(holding: WorkspaceFeedPanel.id)?.active == WorkspaceFeedPanel.id)
}

@MainActor @Test func a3220_reportAndLanesFitNarrowAndWidePanels() throws {
    let feed = try a3220Feed()
    for layout in [WorkspaceFeed.Layout.report, .lanes] {
        for width in [320, 820] {
            let view = NSHostingView(rootView: WorkspaceTimeline(feed: feed, show: { _ in }, openTest: { _ in }, live: false, layout: layout))
            let size = NSSize(width: width, height: 860)
            let window = host(view, size: size)
            defer { window.close() }
            let png = try Snapshotter.png(of: view, size: size, scale: 1)
            Attachment.record(png, named: "a3220-\(layout.rawValue)-\(width).png")
            #expect(inkShare(of: png, background: Theme.style.sheet.color()) > 0.005)
        }
    }
}

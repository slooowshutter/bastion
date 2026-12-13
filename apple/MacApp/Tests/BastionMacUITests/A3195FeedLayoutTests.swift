import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor
private func a3195Feed() throws -> WorkspaceFeed {
    let now = WorkspaceStages.ms(.now)
    let project = BNProject.with { $0.name = "Bastion"; $0.projectID = "p" }
    let space = BNWorkspace.with {
        $0.name = "Chart labels"
        $0.createdMs = now - 7_200_000
        $0.projectID = "p"
        $0.workspaceID = "w"
        $0.state = .ready
        $0.branch = "charts/accessibility"
    }
    var work = WorkState()
    work.projects = [project]
    work.workspaces = [space]
    work.chats = ["a", "b"].map { id in
        .with {
            $0.chatID = id
            $0.workspaceID = "w"
            $0.title = "Handle a missing price in the weekly report"
            $0.createdMs = now - 3_600_000
            $0.activeMs = now - 240_000
            $0.agent = "codex"
        }
    }
    work.progress["w"] = .with {
        $0.workspaceID = "w"
        $0.stage = .inReview
        $0.next = "next: you test the chart with no orders"
        $0.waitsOn = .you
        $0.linesAdded = 30
        $0.linesRemoved = 14
        $0.updatedMs = now - 240_000
        $0.tests = [
            .with { $0.title = "No orders yet"; $0.id = "t" },
            .with { $0.title = "Day view"; $0.id = "u"; $0.answer = .works; $0.answeredMs = now - 240_000 },
        ]
    }
    let host = WorkHost(chip: HostChip(id: "desk", name: "Home Mac", shortName: "Home", colorHex: ""), work: work)
    let selection = WorkSelection(hostID: "desk", workspace: space, project: project)
    let dots = work.chats.map {
        ChatDotInfo(id: $0.chatID, workspaceID: "w", workspaceName: space.name, chatTitle: $0.title, dot: $0.chatID == "a" ? .needsYou : .working)
    }
    let agents = DashboardState.make(hosts: [host], dots: dots).all
    return try #require(WorkspaceFeed(selection: selection, hosts: [host], agents: agents))
}

@MainActor @Test func a3195_allViewsCountTheSameEventsAndKeepSimultaneousChatsDistinct() throws {
    let feed = try a3195Feed()
    #expect(WorkspaceFeed.Filter.allCases.map(feed.count) == [9, 5, 2, 2])
    #expect(feed.groups(.all).map(\.id) == [nil, "a", "b"])
    #expect(feed.groups(.agents).map(\.status) == [.needsYou, .running])
    #expect(feed.groups(.checks).first?.waiting.map(\.title) == ["No orders yet"])
    for filter in WorkspaceFeed.Filter.allCases {
        let groups = feed.groups(filter)
        let outline = groups.flatMap(\.waiting) + groups.flatMap(\.days).flatMap(\.events)
        let rows = feed.waiting.filter(filter.includes) + feed.days(filter).flatMap(\.events)
        #expect(outline.map(\.id).sorted() == rows.map(\.id).sorted())
        #expect(Set(rows.map(\.id)).count == feed.count(filter))
    }
    let now = Date()
    #expect(feed.ageLine(now: now) != feed.ageLine(now: now.addingTimeInterval(3600)))
    var empty = feed
    empty.waiting = []
    empty.history = []
    #expect(empty.groups(.all).isEmpty && empty.count(.all) == 0)
}

@MainActor @Test func a3195_dockOpensTheMatchedChatAndRejectsAnOldTarget() throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    owner.feed.open()
    let snapshot = try #require(owner.feed.feed)
    let agent = try #require(snapshot.history.compactMap(\.agent).first)
    let stale = DashboardAgent(id: agent.id, hostID: "other", workspaceID: agent.workspaceID, name: "Other", model: "", task: "", status: .failed)
    owner.feed.show(stale)
    #expect(owner.dock.model.group(holding: WorkspaceFeedPanel.id)?.active == WorkspaceFeedPanel.id)
    owner.feed.show(agent)
    let tab = DockChatHost.panelID(agent.id)
    #expect(owner.dock.model.group(holding: tab)?.active == tab)
    #expect(owner.chat?.shown?.chatID == agent.id && owner.chat?.shown?.hostID == agent.hostID)
    let work = try #require(owner.work)
    owner.feed.open()
    work.hosts = { [] }
    owner.feed.show(agent)
    #expect(owner.feed.feed == nil)
    #expect(owner.dock.model.group(holding: WorkspaceFeedPanel.id)?.active == WorkspaceFeedPanel.id)
}

@MainActor @Test func a3195_allFourLayoutsDrawAtBothWidths() throws {
    let feed = try a3195Feed()
    for layout in WorkspaceFeed.Layout.allCases {
        for width in [360, 720] {
            let view = NSHostingView(rootView: WorkspaceTimeline(feed: feed, show: { _ in }, openTest: { _ in }, live: false, layout: layout))
            let png = try Snapshotter.png(of: view, size: NSSize(width: width, height: 840), scale: 1)
            #expect(!png.isEmpty)
            if let folder = ProcessInfo.processInfo.environment["A3195_SHOTS"] {
                try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("feed-\(layout.rawValue)-\(width).png"))
            }
        }
    }
}

@MainActor @Test func a3195_needsYouOnlyOpensForTheCurrentPendingTest() throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    owner.attachDashboardSample()
    let work = try #require(owner.work)
    let selection = try #require(work.selected)
    let original = work.hosts()
    let index = try #require(original.firstIndex { $0.chip.id == selection.hostID })
    let id = selection.workspace.workspaceID
    var changed = original
    changed[index].work.progress[id] = .with {
        $0.workspaceID = id
        $0.tests = [.with { $0.id = "preview"; $0.title = "Try the preview" }]
    }
    let pending = changed
    work.hosts = { pending }
    owner.feed.open()
    let snapshot = try #require(owner.feed.feed)
    let event = try #require(snapshot.waiting.first { $0.filter == .checks })
    work.hosts = { original }
    owner.feed.needsYou(event, in: snapshot.key)
    #expect(!owner.home.isOn)
    work.hosts = { pending }
    owner.feed.needsYou(event, in: snapshot.key)
    #expect(owner.home.isOn && owner.dashboard?.model.page == .needsYou)
    #expect(!owner.feed.visible)
}

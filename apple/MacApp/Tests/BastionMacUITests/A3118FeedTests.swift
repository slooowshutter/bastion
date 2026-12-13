import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor
private func a3118Fixture() -> (WorkSelection, WorkHost, [DashboardAgent]) {
    let midnight: UInt64 = 1_767_225_600_000
    let chip = HostChip(id: "desk", name: "Home Mac", shortName: "Home", colorHex: "")
    var work = WorkState()
    let project = BNProject.with { $0.projectID = "p"; $0.name = "Bastion" }
    let space = BNWorkspace.with {
        $0.projectID = "p"; $0.workspaceID = "feed"; $0.state = .ready; $0.name = "Admin charts"
        $0.createdMs = midnight - 180_000; $0.branch = "admin/charts"
    }
    work.projects = [project]
    work.workspaces = [space]
    work.chats = [.with {
        $0.workspaceID = "feed"; $0.chatID = "one"; $0.createdMs = midnight - 60_000
        $0.activeMs = midnight + 140_000; $0.title = "Handle a missing price"
    }]
    work.progress["feed"] = .with {
        $0.workspaceID = "feed"; $0.stage = .inReview; $0.next = "Test the chart"
        $0.updatedMs = midnight + 160_000; $0.linesAdded = 30; $0.linesRemoved = 14
        $0.tests = [
            .with { $0.title = "No orders yet"; $0.id = "t" },
            .with { $0.title = "Day view"; $0.id = "u"; $0.answer = .works; $0.answeredMs = midnight + 42_000 }
        ]
    }
    let host = WorkHost(chip: chip, work: work)
    let dots = [ChatDotInfo(id: "one", workspaceID: "feed", workspaceName: space.name, chatTitle: work.chats[0].title, dot: .needsYou)]
    return (WorkSelection(hostID: chip.id, workspace: space, project: project), host, DashboardState.make(hosts: [host], dots: dots).all)
}

@MainActor @Test func a3118_daysUseLocalMidnightAndRealDatesOnly() throws {
    let (selected, host, agents) = a3118Fixture()
    let feed = try #require(WorkspaceFeed(selection: selected, hosts: [host], agents: agents))
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    #expect(feed.days(.all, calendar: calendar).map(\.events.count) == [3, 2])
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
    #expect(feed.days(.all, calendar: calendar).map(\.events.count) == [5])
    #expect(feed.days(.agents, calendar: calendar).flatMap(\.events).map(\.id) == ["activity/one", "start/one"])
    #expect(feed.days(.code, calendar: calendar).first?.events.first?.detail == "+30  −14")
    #expect(feed.days(.checks, calendar: calendar).first?.events.first?.detail == "Works")
    #expect(feed.waiting.map(\.title) == ["Handle a missing price", "No orders yet"])
    #expect(feed.stage.contains("In review"))
}

@MainActor @Test func a3118_refreshNeverSubstitutesAnotherMachineOrRemovedChat() throws {
    var (selection, host, agents) = a3118Fixture()
    let agent = try #require(agents.first)
    agents[0] = DashboardAgent(id: agent.id, hostID: "other", workspaceID: agent.workspaceID, name: "Other", model: "", task: "", status: .failed)
    let feed = try #require(WorkspaceFeed(selection: selection, hosts: [host], agents: agents))
    #expect(!feed.contains(agent) && !feed.contains(agents[0]))
    host.work.chats = []
    host.work.progress = [:]
    host.work.workspaces[0].createdMs = 0
    let empty = try #require(WorkspaceFeed(selection: selection, hosts: [host], agents: [agent]))
    #expect(!empty.contains(agent) && empty.days(.agents).isEmpty && empty.days(.checks).isEmpty)
    #expect(empty.days(.all).first?.id == nil)
    host.work.workspaces[0].state = .moved
    #expect(WorkspaceFeed(selection: selection, hosts: [host], agents: agents) == nil)
    selection.hostID = "other"
    host.work.workspaces[0].state = .ready
    #expect(WorkspaceFeed(selection: selection, hosts: [host], agents: agents) == nil)
}

@MainActor @Test func a3118_tabReopensWithoutDuplicatingAndDrawsBothWidths() throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    owner.feed.open()
    owner.feed.open()
    let tab = WorkspaceFeedPanel.id
    #expect(owner.dock.model.groups.flatMap(\.tabs).filter { $0 == tab }.count == 1)
    #expect(owner.dock.model.group(holding: tab)?.active == tab)
    let (selection, host, agents) = a3118Fixture()
    let feed = try #require(WorkspaceFeed(selection: selection, hosts: [host], agents: agents))
    for width in [360, 720] {
        let view = NSHostingView(rootView: WorkspaceTimeline(feed: feed, show: { _ in }, needsYou: {}))
        let png = try Snapshotter.png(of: view, size: NSSize(width: width, height: 740), scale: 1)
        #expect(!png.isEmpty)
        if let folder = ProcessInfo.processInfo.environment["A3118_SHOTS"] {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("feed-\(width).png"))
        }
    }
}

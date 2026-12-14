import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A3784Workspace {
    let first = BastionID.make()
    let second = BastionID.make()

    var snapshot: BNHostSnapshot {
        var value = BNHostSnapshot()
        let organization = BastionID.make()
        value.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
        for (id, name) in [(first, "Shipping"), (second, "Billing")] {
            let project = BastionID.make()
            value.projects.append(.with {
                $0.projectID = project
                $0.organizationID = organization
                $0.name = name
                $0.kind = .folder
            })
            value.workspaces.append(.with {
                $0.workspaceID = id
                $0.projectID = project
                $0.name = name
                $0.state = .ready
                $0.createdMs = 1_794_493_380_000
            })
        }
        return value
    }

    @MainActor func select(_ id: String, in app: AppModel, dock: DockAppHost) async throws {
        try await a35Until("The workspace is in the host snapshot") {
            app.hosts["rec-box"]?.work.workspaces.contains(where: { $0.workspaceID == id }) == true
        }
        app.work.show(workspaceID: id, onHost: "rec-box")
        dock.rootView.layoutSubtreeIfNeeded()
        try #require(app.review.key?.workspaceID == id)
    }
}

@MainActor private func a3784Group(_ dock: DockView, _ panel: String) throws -> DockGroupView {
    let group = try #require(dock.model.group(holding: panel))
    return try #require(dock.groupView(group.id))
}

@MainActor private func a3784Choose(_ menu: NSMenu) throws {
    let items = menu.items.filter { $0.identifier == DockPlusID.feed }
    try #require(items.count == 1)
    let item = try #require(items.first)
    #expect(item.title == "Feed" && item.image != nil && item.isEnabled)
    #expect(menu.items.count(where: { $0.title == "Feed" }) == 1)
    #expect(item.keyEquivalent.isEmpty)
    menu.performActionForItem(at: menu.index(of: item))
}

@MainActor @Test func a3784_plusMenuOpensInPlaceRevealsMovedFeedAndReopensWithoutAnAutomaticRead() async throws {
    let spaces = A3784Workspace()
    let checks = Shared(0)
    try await withFixApp(snapshot: spaces.snapshot, answer: { command in
        if case .usageQuery(let query) = command.body, query.groupBy == [.workspace, .turn] {
            checks.change { $0 += 1 }
        }
        return nil
    }) { app, host in
        let owner = host.controller
        let dock = owner.dock
        let id = WorkspaceFeedPanel.id
        owner.feed.attach(app, visibility: { _ in true })
        try await spaces.select(spaces.first, in: app, dock: host)
        let side = try a3784Group(dock, DockWorkShell.panelID)
        let tools = try a3784Group(dock, SearchController.panelID)
        try #require(side !== tools)
        let before = dock.model
        let first = side.plusMenu()
        #expect(dock.model == before && dock.panel(id) == nil && owner.feed.feed == nil)
        #expect(owner.feed.figures.display == nil && app.work.selectedWorkspaceID == spaces.first)
        try a3784Choose(first)
        let original = try #require(dock.panel(id)?.view)
        #expect(original.superview === side && side.group.active == id)
        #expect(owner.feed.feed?.key == app.review.key)
        dock.change { $0.activate(DockWorkShell.panelID) }
        try a3784Choose(tools.plusMenu())
        #expect(side.group.active == id && original.superview === side)
        dock.change { $0.move(id, to: tools.group.id, at: 0) }
        #expect(original.superview === tools)
        try #require(dock.setGroup(holding: id, visible: false))
        try a3784Choose(side.plusMenu())
        let revealed = try a3784Group(dock, id)
        #expect(revealed.group.id == tools.group.id && original.superview === revealed)
        #expect(dock.model.panels.count(where: { $0 == id }) == 1)
        let stale = side.plusMenu()
        dock.change { $0.close(id) }
        #expect(dock.panel(id) == nil && owner.feed.feed == nil)
        try a3784Choose(stale)
        #expect(dock.panel(id) == nil)
        try await spaces.select(spaces.second, in: app, dock: host)
        let next = try a3784Group(dock, SearchController.panelID)
        try a3784Choose(next.plusMenu())
        #expect(next.group.active == id && dock.panel(id)?.view !== original)
        #expect(owner.feed.feed?.key.workspaceID == spaces.second)
        #expect(!owner.home.isOn && !owner.chief.isOn && app.work.selectedWorkspaceID == spaces.second)
        #expect(checks.value == 0 && dock.takeExpectedGroup() == nil)
    }
}

@MainActor @Test func a3784_noLaunchWithWrongOwnerCoveredWorkspaceOrExpiredMenu() async throws {
    let spaces = A3784Workspace()
    try await withFixApp(snapshot: spaces.snapshot) { app, host in
        let owner = host.controller
        let dock = owner.dock
        let id = WorkspaceFeedPanel.id
        try await spaces.select(spaces.first, in: app, dock: host)
        let group = try a3784Group(dock, SearchController.panelID)
        #expect(!group.plusMenu().items.contains { $0.identifier == DockPlusID.feed })
        #expect(owner.root.feed == nil)
        owner.feed.attach(app)
        let menu = group.plusMenu()
        host.workShell.setSheet(NSView())
        try a3784Choose(menu)
        #expect(dock.panel(id) == nil && owner.root.hasSheet)
        host.workShell.setSheet(nil)
        let pin = try #require(app.hosts["rec-box"]?.welcomeHostID)
        app.hosts["rec-box"]?.welcomeHostID = "another-host"
        try a3784Choose(menu)
        #expect(dock.panel(id) == nil && !group.plusMenu().items.contains { $0.identifier == DockPlusID.feed })
        app.hosts["rec-box"]?.welcomeHostID = pin
        let attached = group.plusMenu()
        try #require(dock.setGroup(holding: SearchController.panelID, visible: false))
        try a3784Choose(attached)
        #expect(dock.panel(id) == nil)
        try #require(dock.setGroup(holding: SearchController.panelID, visible: true))
        let previous = try a3784Group(dock, SearchController.panelID).plusMenu()
        try await spaces.select(spaces.second, in: app, dock: host)
        try a3784Choose(previous)
        #expect(dock.panel(id) == nil && app.work.selectedWorkspaceID == spaces.second)
        app.work.showChief(workspaceID: spaces.second, onHost: "rec-box")
        let current = try a3784Group(dock, DockWorkShell.panelID)
        #expect(!current.plusMenu().items.contains { $0.identifier == DockPlusID.feed })
    }
}

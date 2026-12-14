import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private struct A3857Spaces {
    let git = BastionID.make()
    let folder = BastionID.make()

    var snapshot: BNHostSnapshot {
        var host = BNHostSnapshot()
        let organization = BastionID.make()
        host.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
        for id in [git, folder] {
            let project = BastionID.make()
            let name = id == git ? "App" : "Notes"
            host.projects.append(.with {
                $0.projectID = project
                $0.organizationID = organization
                $0.name = name
                $0.kind = id == git ? .git : .folder
            })
            var space = a959Workspace(id, name)
            space.projectID = project
            host.workspaces.append(space)
        }
        return host
    }

    @MainActor func start(_ app: AppModel, _ host: DockAppHost) async throws {
        host.controller.feed.attach(app)
        try await a35Until("the app received the two workspaces") { app.hosts["rec-box"]?.work.workspaces.count == 2 }
        app.work.show(workspaceID: git, onHost: "rec-box")
        host.rootView.layoutSubtreeIfNeeded()
        try #require(app.review.key?.workspaceID == git)
    }
}

@MainActor private func a3857Group(_ dock: DockView, _ panel: String) throws -> DockGroupView {
    let location = try #require(dock.model.group(holding: panel))
    return try #require(dock.groupView(location.id))
}

@MainActor private func a3857Choose(_ panel: String, from menu: NSMenu) throws {
    let item = try #require(menu.items.first { $0.identifier == DockPlusID.tool(panel) })
    try #require(item.isEnabled)
    menu.performActionForItem(at: menu.index(of: item))
}

@MainActor @Test func a3857_sidebarCanBeReopenedBeforePickingTheFirstWorkspace() async throws {
    let spaces = A3857Spaces()
    try await withFixApp(snapshot: spaces.snapshot) { app, host in
        host.controller.feed.attach(app)
        try await a35Until("the workspace picker is ready") { app.hosts["rec-box"]?.work.workspaces.count == 2 }
        host.rootView.layoutSubtreeIfNeeded()
        try #require(app.work.selected == nil)
        let dock = host.controller.dock
        let id = DockWorkShell.panelID
        dock.change { $0.close(id) }
        let group = try a3857Group(dock, "files")
        let menu = group.plusMenu()
        #expect(menu.items.first { $0.identifier == DockPlusID.tool("files") }?.isEnabled == false)
        try a3857Choose(id, from: menu)
        #expect(group.group.active == id && app.work.selected == nil)
    }
}

@MainActor @Test func a3857_attachedMenusHaveNativeToolsAndOnlyCurrentDiscoveryCounts() async throws {
    let spaces = A3857Spaces()
    let commands = Shared(0)
    let source = DataSample.local
    try await withFixApp(snapshot: spaces.snapshot, answer: { command in
        commands.change { $0 += 1 }
        if case .listDataConnections = command.body { return .dataConnections(.with { $0.connections = [source] }) }
        return nil
    }) { app, host in
        try await spaces.start(app, host)
        let dock = host.controller.dock
        let controller = try #require(host.controller.data)
        try await a35Until("the selected workspace has a current discovery") { controller.model.currentDiscovery }
        let data = controller.model
        let side = try a3857Group(dock, DockWorkShell.panelID)
        let before = dock.model
        let count = commands.value
        let menu = side.plusMenu()
        let ids = [DockWorkShell.panelID, "changes", "files", "checks", SearchController.panelID]
        let items = menu.items.filter { item in ids.contains { item.identifier == DockPlusID.tool($0) } }
        #expect(items.map(\.title) == ["Sidebar", "Changes", "Files", "Checks", "Search"])
        for item in items {
            #expect(item.isEnabled && item.image != nil && item.keyEquivalent.isEmpty)
            #expect(item.accessibilityLabel() == item.title)
        }
        #expect(menu.items.prefix(5).compactMap(\.identifier) == [
            DockPlusID.newChat, DockPlusID.newTerminal, DockPlusID.dashboard, DockPlusID.home, DockPlusID.data,
        ])
        #expect(menu.items.contains { $0.identifier == DockPlusID.feed })
        #expect(menu.items.contains { $0.identifier == DockPlusID.projectSettings })
        let item = try #require(menu.items.first { $0.identifier == DockPlusID.data })
        #expect(item.accessibilityLabel() == "Data, 1 connection")
        if #available(macOS 14.4, *) { #expect(item.subtitle == "1 connection") }
        #expect(!data.browsing && !data.isRunning && dock.model == before)
        #expect(app.work.selectedWorkspaceID == spaces.git && dock.takeExpectedGroup() == nil)
        #expect(commands.value == count)

        @MainActor func detail() -> String? { side.plusMenu().items.first { $0.identifier == DockPlusID.data }?.toolTip }
        data.connections = []
        #expect(detail() == "Data, 0 connections")
        data.connections = [source, source]
        #expect(detail() == nil)
        data.connections = [source]
        data.cut = true
        #expect(detail() == nil)
        data.cut = false
        data.request = { _ in
            Issue.record("Opening the menu must never request Data")
            return .done(BNDone())
        }
        #expect(detail() == nil)
    }
}

@MainActor @Test func a3857_revealMovedHiddenAndZoomedToolsThenReopenInTheInvokingGroup() async throws {
    let spaces = A3857Spaces()
    try await withFixApp(snapshot: spaces.snapshot) { app, host in
        try await spaces.start(app, host)
        let dock = host.controller.dock
        let id = SearchController.panelID
        let side = try a3857Group(dock, DockWorkShell.panelID)
        let tools = try a3857Group(dock, "files")
        let view = try #require(dock.panel(id)?.view)
        let stale = tools.plusMenu()
        dock.change { $0.move(id, to: side.group.id, at: 0); $0.activate(DockWorkShell.panelID) }
        try a3857Choose(id, from: stale)
        #expect(side.group.active == DockWorkShell.panelID)
        try a3857Choose(id, from: tools.plusMenu())
        #expect(view.superview === side)
        try #require(dock.setGroup(holding: id, visible: false))
        try a3857Choose(id, from: tools.plusMenu())
        let revealed = try a3857Group(dock, id)
        #expect(view.superview === revealed && revealed.group.id == side.group.id)
        dock.change { $0.maximize(tools.group.id) }
        try a3857Choose(DockWorkShell.panelID, from: tools.plusMenu())
        #expect(dock.model.maximized == nil)
        #expect(dock.model.group(holding: id)?.active == DockWorkShell.panelID)

        dock.change { $0.close(id) }
        let chat = DockPanel(id: "chat:\(BastionID.make())", title: "Conversation", view: NSView())
        let term = DockPanel(id: "term:\(BastionID.make())", title: "Shell", view: NSView())
        dock.register(chat)
        dock.register(term)
        let menu = tools.plusMenu()
        #expect(menu.items.count(where: { $0.title == "Search" }) == 1)
        #expect(!menu.items.contains { $0.identifier == DockPlusID.reopen(id) })
        for panel in [chat, term] {
            let item = try #require(menu.items.first { $0.identifier == DockPlusID.reopen(panel.id) })
            #expect(item.attributedTitle?.string.hasSuffix(panel.id == chat.id ? "Chat" : "Terminal") == true)
        }
        #expect(menu.items.contains { $0.identifier == DockPlusID.reopen(DockReviewHost.panelID(.tools)) })
        try a3857Choose(id, from: menu)
        #expect(tools.group.active == id && view.superview === tools)
        #expect(dock.model.panels.count(where: { $0 == id }) == 1)
        #expect(app.work.selectedWorkspaceID == spaces.git)
    }
}

@MainActor @Test func a3857_expiredVisitConnectionSheetAndUnsupportedActionsDoNothing() async throws {
    let spaces = A3857Spaces()
    try await withFixApp(snapshot: spaces.snapshot) { app, host in
        try await spaces.start(app, host)
        let dock = host.controller.dock
        let id = SearchController.panelID
        let side = try a3857Group(dock, DockWorkShell.panelID)
        let menu = side.plusMenu()
        let before = dock.model
        host.workShell.setSheet(NSView())
        try a3857Choose(id, from: menu)
        #expect(dock.model == before)
        host.workShell.setSheet(nil)
        let link = app.review.connection
        app.review.connection = { _ in nil }
        try a3857Choose(id, from: menu)
        #expect(dock.model == before)
        app.review.connection = link
        let stale = side.plusMenu()
        app.work.show(workspaceID: spaces.folder, onHost: "rec-box")
        let folder = try a3857Group(dock, DockWorkShell.panelID).plusMenu()
        for panel in ["changes", "checks"] {
            let item = try #require(folder.items.first { $0.identifier == DockPlusID.tool(panel) })
            #expect(!item.isEnabled)
        }
        #expect(folder.items.first { $0.identifier == DockPlusID.tool("files") }?.isEnabled == true)
        let folderLayout = dock.model
        try a3857Choose(id, from: stale)
        #expect(dock.model == folderLayout && app.work.selectedWorkspaceID == spaces.folder)
        app.work.show(workspaceID: spaces.git, onHost: "rec-box")
        let restored = dock.model
        try a3857Choose(id, from: stale)
        #expect(dock.model == restored && app.work.selectedWorkspaceID == spaces.git)
    }
}

import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4291Pick(_ id: NSUserInterfaceItemIdentifier, _ menu: NSMenu) throws {
    let index = try #require(menu.items.firstIndex { $0.identifier == id })
    try #require(menu.items[index].isEnabled)
    menu.performActionForItem(at: index)
}

@MainActor private func a4291Reject(_ menu: NSMenu, in owner: DockWindowController) throws {
    let dashboard = try #require(owner.dashboard)
    let before = owner.dock.model
    let selected = owner.work?.selected
    let page = dashboard.model.page
    let forward = dashboard.model.forward
    let parent = dashboard.view.superview
    for id in [DockPlusID.dashboard, DockPlusID.home] {
        try a4291Pick(id, menu)
        #expect(!owner.home.isOn && owner.dock.model == before)
        #expect(owner.work?.selected == selected)
        #expect(dashboard.model.page == page && dashboard.model.forward == forward)
        #expect(dashboard.view.superview === parent)
    }
}

@MainActor @Test func a4291_adoptedDashboardStaysWithItsNewOwnerEvenBeforeItHasAWindow() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let other = try A905Scene(theme: "graphite")
    defer { other.finish() }
    let dashboard = DashboardController(style: scene.style, defaults: MemoryDefaults())
    scene.controller.attach(dashboard)
    let group = try #require(scene.dock.groupView(try scene.groupID(holding: "changes")))
    let menu = group.plusMenu()
    other.controller.attach(dashboard)
    try #require(dashboard.view.window == nil)
    let before = other.dock.model
    try a4291Reject(menu, in: scene.controller)
    #expect(other.dock.model == before && !dashboard.isOpen)
    let target = try #require(other.dock.groupView(try other.groupID(holding: "changes")))
    try a4291Pick(DockPlusID.dashboard, target.plusMenu())
    try #require(dashboard.view.superview === target)
    try a4291Reject(menu, in: scene.controller)
    #expect(dashboard.view.superview === target)
}

@MainActor @Test func a4291_dashboardChecksBothEndsOfASheetAndTheCurrentDestination() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dashboard = DashboardController(style: scene.style, defaults: MemoryDefaults())
    scene.controller.attach(dashboard)
    let group = try #require(scene.dock.groupView(try scene.groupID(holding: "changes")))
    let shell = try #require(scene.controller.workShell)
    let open = group.plusMenu()
    shell.setSheet(NSView())
    try a4291Reject(open, in: scene.controller)
    let covered = group.plusMenu()
    shell.setSheet(nil)
    try a4291Reject(covered, in: scene.controller)

    let beforeMove = group.plusMenu()
    scene.dock.change { $0.maximize(group.group.id) }
    try a4291Reject(beforeMove, in: scene.controller)
    scene.dock.change { $0.restore() }
    let menu = group.plusMenu()
    scene.dock.register(DockPanel(id: DashboardController.panelID, title: "Replacement", view: NSView()))
    try a4291Reject(menu, in: scene.controller)
}

@MainActor @Test func a4291_theCurrentDockCanUseBothActionsButNotAcrossWorkspacesOrConnections() async throws {
    let org = BastionID.make()
    let project = BastionID.make()
    let first = BastionID.make()
    let second = BastionID.make()
    var snapshot = BNHostSnapshot()
    snapshot.organizations = [.with { $0.organizationID = org; $0.name = "Studio" }]
    snapshot.projects = [a927Project(project, "App", organization: org)]
    snapshot.workspaces = [first, second].map { id in
        var workspace = a959Workspace(id, id == first ? "First" : "Second")
        workspace.projectID = project
        return workspace
    }
    try await withFixApp(snapshot: snapshot) { app, host in
        let owner = host.controller
        owner.feed.attach(app)
        try await a35Until("the two workspaces") { app.hosts["rec-box"]?.work.workspaces.count == 2 }
        @MainActor func sidebar() throws -> DockGroupView {
            let group = try #require(owner.dock.model.group(holding: DockWorkShell.panelID))
            return try #require(owner.dock.groupView(group.id))
        }

        host.rootView.layoutSubtreeIfNeeded()
        try #require(app.work.selected == nil)
        let dashboard = try #require(owner.dashboard)
        let side = try sidebar()
        try a4291Pick(DockPlusID.dashboard, side.plusMenu())
        #expect(dashboard.view.superview === side && app.work.selected == nil)
        owner.dock.change { $0.close(DashboardController.panelID) }

        app.work.show(workspaceID: first, onHost: "rec-box")
        host.rootView.layoutSubtreeIfNeeded()
        try #require(app.review.key?.workspaceID == first)
        let menu = try sidebar().plusMenu()
        let connection = app.review.connection
        app.review.connection = { _ in nil }
        try a4291Reject(menu, in: owner)
        app.review.connection = connection
        app.work.show(workspaceID: second, onHost: "rec-box")
        host.rootView.layoutSubtreeIfNeeded()
        try #require(app.review.key?.workspaceID == second)
        try a4291Reject(menu, in: owner)

        let destination = try sidebar()
        try a4291Pick(DockPlusID.dashboard, destination.plusMenu())
        try #require(dashboard.view.superview === destination)
        try a4291Pick(DockPlusID.home, destination.plusMenu())
        #expect(owner.home.isOn && owner.home.stage.content === dashboard.view)
        #expect(app.work.selectedWorkspaceID == second)
        owner.home.leave(restoringKeyboard: false)
        #expect(dashboard.view.superview === destination)
    }
}

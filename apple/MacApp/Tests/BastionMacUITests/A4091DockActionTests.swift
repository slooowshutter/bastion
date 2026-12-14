import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4091Pick(_ id: NSUserInterfaceItemIdentifier, in menu: NSMenu) throws {
    let item = try #require(menu.items.first { $0.identifier == id })
    try #require(item.isEnabled)
    menu.performActionForItem(at: menu.index(of: item))
}

@MainActor private func a4091Menu(_ dock: DockView) throws -> NSMenu {
    let group = try #require(dock.model.group(holding: DockWorkShell.panelID))
    return try #require(dock.groupView(group.id)).plusMenu()
}

@MainActor private final class A4091Actions {
    var chats = 0
    var terminals: [String] = []

    var source: DockPlusSource {
        DockPlusSource(
            agents: { [] },
            newChat: { _ in self.chats += 1 },
            machines: { [.init(id: "rec-box", name: "Box", colorHex: "#5b8def")] },
            newTerminal: { self.terminals.append($0) })
    }

    func reject(_ menu: NSMenu, in dock: DockView, closed: String) throws {
        let before = dock.model
        for id in [DockPlusID.newChat, DockPlusID.newTerminal, DockPlusID.reopen(closed), DockPlusID.reset] {
            try a4091Pick(id, in: menu)
            #expect(dock.takeExpectedGroup() == nil)
            #expect(dock.model == before)
        }
        #expect(chats == 0 && terminals.isEmpty)
    }

    func acceptLaunches(in dock: DockView) throws {
        let group = try #require(dock.model.group(holding: DockWorkShell.panelID))
        try a4091Pick(DockPlusID.newChat, in: a4091Menu(dock))
        #expect(chats == 1 && dock.takeExpectedGroup() == group.id)
        try a4091Pick(DockPlusID.newTerminal, in: a4091Menu(dock))
        #expect(terminals == ["rec-box"] && dock.takeExpectedGroup() == group.id)
    }
}

@MainActor private func a4091Work(
    _ test: @MainActor (AppModel, DockAppHost, A4091Actions, String) throws -> Void
) async throws {
    let organization = BastionID.make()
    let project = BastionID.make()
    let first = BastionID.make()
    let second = BastionID.make()
    var snapshot = BNHostSnapshot()
    snapshot.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
    snapshot.projects = [a927Project(project, "App", organization: organization)]
    snapshot.workspaces = [first, second].map { id in
        var workspace = a959Workspace(id, id == first ? "First" : "Second")
        workspace.projectID = project
        return workspace
    }
    try await withFixApp(snapshot: snapshot) { app, host in
        host.controller.feed.attach(app)
        try await a35Until("the two workspaces") { app.hosts["rec-box"]?.work.workspaces.count == 2 }
        app.work.show(workspaceID: first, onHost: "rec-box")
        host.rootView.layoutSubtreeIfNeeded()
        try #require(app.review.key?.workspaceID == first)
        let actions = A4091Actions()
        host.plusSource = actions.source
        try test(app, host, actions, second)
    }
}

@MainActor @Test func a4091_retainedActionsRejectCoveredMovedReconnectedAndReplacedWorkspaces() async throws {
    try await a4091Work { app, host, actions, second in
        let dock = host.controller.dock
        dock.change { $0.close("files") }
        let closed = DockPanel(id: "chat:\(BastionID.make())", title: "Conversation", view: NSView())
        dock.register(closed)
        let menu = try a4091Menu(dock)
        host.workShell.setSheet(NSView())
        try actions.reject(menu, in: dock, closed: closed.id)
        let covered = try a4091Menu(dock)
        host.workShell.setSheet(nil)
        try actions.reject(covered, in: dock, closed: closed.id)

        let link = app.review.connection
        app.review.connection = { _ in nil }
        try actions.reject(menu, in: dock, closed: closed.id)
        app.review.connection = link

        let group = try #require(dock.model.group(holding: DockWorkShell.panelID))
        dock.change { $0.maximize(group.id) }
        try actions.reject(menu, in: dock, closed: closed.id)
        dock.change { $0.restore() }
        let stale = try a4091Menu(dock)
        app.work.show(workspaceID: second, onHost: "rec-box")
        host.rootView.layoutSubtreeIfNeeded()
        try #require(app.work.selectedWorkspaceID == second)
        dock.change { $0.close("files") }
        try actions.reject(stale, in: dock, closed: closed.id)
        try actions.acceptLaunches(in: dock)
        try #require(dock.model != dock.standard)
        try a4091Pick(DockPlusID.reset, in: a4091Menu(dock))
        #expect(dock.model == dock.standard)
    }
}

@MainActor @Test func a4091_reopenRequiresTheSameRegisteredViewStillClosed() async throws {
    try await a4091Work { _, host, _, _ in
        let dock = host.controller.dock
        let id = "chat:\(BastionID.make())"
        dock.register(DockPanel(id: id, title: "Original", view: NSView()))
        let stale = try a4091Menu(dock)
        let replacement = DockPanel(id: id, title: "Replacement", view: NSView())
        dock.register(replacement)
        try a4091Pick(DockPlusID.reopen(id), in: stale)
        #expect(dock.model.group(holding: id) == nil)
        let removed = try a4091Menu(dock)
        dock.forget(id)
        try a4091Pick(DockPlusID.reopen(id), in: removed)
        #expect(dock.model.group(holding: id) == nil)
        dock.register(replacement)
        let fresh = try a4091Menu(dock)
        try a4091Pick(DockPlusID.reopen(id), in: fresh)
        let side = try #require(dock.model.group(holding: DockWorkShell.panelID))
        #expect(side.active == id && replacement.view.superview === dock.groupView(side.id))
        dock.change { $0.activate(DockWorkShell.panelID) }
        try a4091Pick(DockPlusID.reopen(id), in: fresh)
        #expect(dock.model.group(holding: id)?.active == DockWorkShell.panelID)
    }
}

@MainActor @Test func a4091_beforeWorkspaceSelectionOnlyEligibleMachinesCanOpenTerminals() async throws {
    try await withFixApp { app, host in
        host.controller.feed.attach(app)
        host.rootView.layoutSubtreeIfNeeded()
        try #require(app.work.selected == nil)
        let dock = host.controller.dock
        let actions = A4091Actions()
        var source = actions.source
        source.agents = { nil }
        source.machines = {
            [.init(id: "rec-box", name: "Box", colorHex: "#5b8def"), .init(id: "missing", name: "Missing", colorHex: "#5b8def")]
        }
        host.plusSource = source
        let menu = try a4091Menu(dock)
        #expect(menu.items.first { $0.identifier == DockPlusID.newChat }?.isEnabled == false)
        let machines = try #require(menu.items.first { $0.identifier == DockPlusID.newTerminal }?.submenu)
        try a4091Pick(DockPlusID.machine("missing"), in: machines)
        #expect(actions.terminals.isEmpty && dock.takeExpectedGroup() == nil)
        try a4091Pick(DockPlusID.machine("rec-box"), in: machines)
        #expect(actions.terminals == ["rec-box"])
        #expect(dock.takeExpectedGroup() == dock.model.group(holding: DockWorkShell.panelID)?.id)
    }
}

@MainActor @Test func a4091_bareDockKeepsItsOwnActions() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let actions = A4091Actions()
    scene.dock.plusSource = actions.source
    try actions.acceptLaunches(in: scene.dock)
}

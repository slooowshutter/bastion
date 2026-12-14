import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a3778Sidebar(_ app: AppModel, _ dock: DockAppHost) async throws -> SidebarView {
    try await a35Until("The Sidebar received the fixture") { app.work.hosts().first?.work.projects.count == 2 }
    if !app.work.isListOpen { app.work.toggleList() }
    dock.controller.attachDashboard()
    dock.controller.showHome(nil)
    dock.controller.root.layoutSubtreeIfNeeded()
    let sidebar = try #require((dock.workShell.view.list as? WorkPanelView)?.sidebar)
    sidebar.isHidden = false
    sidebar.frame = NSRect(x: 0, y: 0, width: 280, height: 440)
    sidebar.filterProject("p-o1", on: "rec-box")
    sidebar.layoutSubtreeIfNeeded()
    try #require(sidebar.projectID == "p-o1" && dock.controller.home.isOn)
    return sidebar
}

@MainActor @Test func a3778_confirmedOrdinaryCreationLeavesHomeAndRevealsWithoutChangingSavedFold() async throws {
    let previous = SidebarFolds.current
    defer { SidebarFolds.current = previous }
    SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())
    SidebarFolds.current.toggle(.inProgress)
    let sent = Shared<[BNCreateWorkspace]>([])
    let made = BNWorkspace.with { $0.workspaceID = "made"; $0.projectID = "p-o1"; $0.state = .creating }
    try await withFixApp(snapshot: A949AppBench.snapshot(), answer: { command in
        guard case .createWorkspace(let create) = command.body else { return nil }
        sent.change { $0.append(create) }
        return .workspace(made)
    }) { app, dock in
        let view = try await a3778Sidebar(app, dock)
        let menu = view.newWorkspaceMenu()
        let pick = try #require(menu.items.firstIndex { ($0.representedObject as? String) == "p-o1" })
        menu.performActionForItem(at: pick)
        menu.performActionForItem(at: pick)
        try await a35Until("Created workspace selected") { !view.ownerBusy && app.work.selectedWorkspaceID == "made" }
        #expect(sent.value == [.with { $0.projectID = "p-o1" }])
        #expect(!dock.controller.home.isOn && view.projectID == "p-o1")
        #expect(view.createdWorkspaceID == "made")
        var state = try #require(app.work.hosts().first?.work)
        state.workspaces.append(made)
        view.sections = WorkspaceList.sections(state)
        view.layoutSubtreeIfNeeded()
        #expect(view.block("r:made") != nil && view.createdWorkspaceID == nil)
        #expect(SidebarFolds.current.isFolded(.inProgress))
    }
}

@MainActor @Test func a3778_groupCreationReopensOnlyItsDestinationAndScrollsWhenPublished() async throws {
    var snapshot = try A949AppBench.snapshot()
    let group = BNWorkspaceGroup.with { $0.groupID = "ui"; $0.name = "Design" }
    snapshot.workspaceGroups = [group, .with { $0.groupID = "other"; $0.name = "Other" }]
    snapshot.workspaces[0].groupID = "ui"
    snapshot.workspaces.append(.with { $0.workspaceID = "other-row"; $0.projectID = "p-o1"; $0.state = .ready; $0.groupID = "other" })
    snapshot.workspaces.append(.with { $0.workspaceID = "loose"; $0.projectID = "p-o1"; $0.state = .ready })
    let made = BNWorkspace.with { $0.workspaceID = "made"; $0.projectID = "p-o1"; $0.state = .ready; $0.groupID = "ui" }
    try await withFixApp(snapshot: snapshot, answer: { command in
        guard case .createWorkspace(let create) = command.body, create.groupID == "ui" else { return nil }
        return .workspace(made)
    }) { app, dock in
        let view = try await a3778Sidebar(app, dock)
        view.byOwner = true
        for id in ["ui", "other", ""] { view.foldOwner(id) }
        view.layoutSubtreeIfNeeded()
        #expect(view.block("r:w-o1") == nil)
        let menu = try #require((view.block("owner:ui") as? SidebarOwnerHeading)?.newWorkspaceMenu?())
        let pick = try #require(menu.items.firstIndex { $0.identifier?.rawValue == SidebarID.newWorkspaceItem("p-o1") })
        menu.performActionForItem(at: pick)
        try await a35Until("Grouped workspace selected") { !view.ownerBusy && app.work.selectedWorkspaceID == "made" }
        #expect(!dock.controller.home.isOn && view.projectID == "p-o1")
        var state = try #require(app.work.hosts().first?.work)
        for index in 1...35 {
            var row = made
            row.workspaceID = "existing-\(index)"
            row.createdMs = UInt64(index)
            state.workspaces.append(row)
        }
        state.workspaces.append(made)
        view.owner = SidebarOwnerGroups(hostID: "rec-box", work: state)
        view.sections = WorkspaceList.sections(state)
        view.layoutSubtreeIfNeeded()
        let row = try #require(view.block("r:made"))
        #expect(row.visibleRect.height == row.frame.height && row.frame.height > 0)
        #expect(view.block("r:other-row") == nil && view.block("r:loose") == nil)
        #expect(view.createdWorkspaceID == nil)
    }
}

@MainActor @Test func a3778_menuAndQueuedPickExpireBeforeSending() async throws {
    let calls = Shared(0)
    try await withFixApp(snapshot: A949AppBench.snapshot(), answer: { command in
        if case .createWorkspace = command.body { calls.change { $0 += 1 } }
        return nil
    }) { app, dock in
        let view = try await a3778Sidebar(app, dock)
        let stale = view.newWorkspaceMenu()
        view.filterProject(nil, on: "rec-box")
        view.filterProject("p-o1", on: "rec-box")
        stale.performActionForItem(at: 0)
        #expect(!view.ownerBusy && view.ownerError != nil)
        let offered = view.newWorkspaceMenu()
        let hosts = app.work.hosts
        var changed = hosts()
        let project = try #require(changed[0].work.projects.firstIndex { $0.projectID == "p-o1" })
        changed[0].work.projects[project].createdMs += 1
        app.work.hosts = { [changed] in changed }
        offered.performActionForItem(at: 0)
        #expect(!view.ownerBusy)
        app.work.hosts = hosts
        view.newWorkspaceMenu().performActionForItem(at: 0)
        try #require(view.ownerBusy)
        view.filterProject("p-o2", on: "rec-box")
        try await a35Until("The stale selection was reported") { !view.ownerBusy && view.ownerError != nil }
        #expect(calls.value == 0 && dock.controller.home.isOn && view.projectID == "p-o2")
    }
}

@MainActor @Test func a3778_rejectionInvalidReceiptAndLateSuccessDoNotTakeFocus() async throws {
    let calls = Shared(0)
    try await withFixApp(snapshot: A949AppBench.snapshot(), answer: { command in
        guard case .createWorkspace(let create) = command.body else { return nil }
        calls.change { $0 += 1 }
        switch calls.value {
        case 1: return .error(.with { $0.code = .limitExceeded; $0.message = "Too many workspaces" })
        case 2: return .workspace(.with { $0.workspaceID = "w-o1"; $0.projectID = create.projectID; $0.state = .ready })
        case 3: return .workspace(.with { $0.workspaceID = "wrong"; $0.projectID = "elsewhere"; $0.state = .ready })
        default: return .workspace(.with { $0.workspaceID = "made"; $0.projectID = create.projectID; $0.state = .ready })
        }
    }) { app, dock in
        let view = try await a3778Sidebar(app, dock)
        let hosts = app.work.hosts
        let original = app.work.selectedWorkspaceID
        app.work.hosts = {
            var current = hosts()
            if calls.value == 4 { current[0].chip.id = "different" }
            return current
        }
        defer { app.work.hosts = hosts }
        var notices: [String] = []
        app.work.notice = { notices.append($0) }
        for expected in ["Too many workspaces", "not confirmed", "not confirmed", "Workspace created"] {
            let count = notices.count
            view.newWorkspaceMenu().performActionForItem(at: 0)
            try await a35Until("The request finished") { notices.count > count }
            #expect(notices.last?.contains(expected) == true)
            #expect(dock.controller.home.isOn && app.work.selectedWorkspaceID == original)
            #expect(view.createdWorkspaceID == nil)
        }
        #expect(calls.value == 4)
    }
}

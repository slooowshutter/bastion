import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private let a3891Host = "rec-box"

@MainActor private struct A3891List {
    let app: AppModel
    let dock: DockAppHost
    let panel: WorkPanelView
    let workspace: BNWorkspace
    let other: BNWorkspace
    let sent: Shared<[BNSetWorkspacePin]>

    var notion: Bool { panel.layoutShown == .notion }
    var list: NSView { notion ? panel.sidebar : panel.list }
    var heading: String { notion ? SidebarID.group("pinned") : "work.pinned" }
    var row: String { notion ? SidebarID.row(workspace.workspaceID) : WorkID.row(workspace.workspaceID) }

    func menu() throws -> NSMenu {
        let target = try #require(find(list, row))
        let window = try #require(target.window)
        let event = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: target.convert(CGPoint(x: 8, y: 8), to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        return try #require(target.menu(for: event))
    }

    func publish(_ value: BNWorkspace) throws {
        var state = try #require(app.hosts[a3891Host]?.work)
        let changed = WorkStore.reduce(&state, .with { $0.hostEvent.workspaceUpserted = value })
        try #require(changed)
        app.hosts[a3891Host]?.work = state
        app.work.render()
        dock.rootView.layoutSubtreeIfNeeded()
    }
}

@MainActor private func a3891List(
    _ layout: PageLayout, supported: Bool = true, reject: Bool = false,
    _ test: @MainActor (A3891List) async throws -> Void
) async throws {
    let settings = AppearanceSettings.current
    let folds = SidebarFolds.current
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.layout = layout
    SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())
    defer {
        AppearanceSettings.current = settings
        SidebarFolds.current = folds
    }
    let owner = BNOrganization.with { $0.organizationID = BastionID.make(); $0.name = "Studio" }
    let group = BNWorkspaceGroup.with { $0.groupID = BastionID.make(); $0.name = "Editing" }
    let projects = ["Editor", "Preview"].map { name in
        BNProject.with { $0.projectID = BastionID.make(); $0.organizationID = owner.organizationID; $0.name = name; $0.kind = .git }
    }
    let workspace = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = projects[0].projectID
        $0.groupID = group.groupID
        $0.createdMs = 1
        $0.state = .ready
        $0.title = "Keyboard shortcuts"
        $0.branch = "shortcuts"
        $0.pin = .with { $0.pinned = true; $0.changedMs = 5 }
    }
    let other = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = projects[1].projectID
        $0.createdMs = 2
        $0.state = .ready
        $0.title = "Live view"
    }
    let snapshot = BNHostSnapshot.with {
        $0.supportsWorkspacePins = supported
        $0.organizations = [owner]
        $0.workspaceGroups = [group]
        $0.projects = projects
        $0.workspaces = [workspace, other]
    }
    let sent = Shared<[BNSetWorkspacePin]>([])
    try await withFixApp(snapshot: snapshot, answer: { command in
        guard case .setWorkspacePin(let request) = command.body else { return nil }
        sent.change { $0.append(request) }
        if reject { return .error(.with { $0.code = .invalidArgument }) }
        var response = workspace
        response.pin.pinned = request.pinned
        response.pin.changedMs = request.expectedChangedMs + 1
        return .workspace(response)
    }) { app, dock in
        try await a35Until("two workspace rows") { app.hosts[a3891Host]?.work.workspaces.count == 2 }
        if !app.work.isListOpen { app.work.toggleList() }
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        let panel = try #require(dock.workShell.view.list as? WorkPanelView)
        dock.window?.setContentSize(NSSize(width: 1060, height: 760))
        dock.rootView.layoutSubtreeIfNeeded()
        try #require(panel.layoutShown == layout)
        try await test(A3891List(app: app, dock: dock, panel: panel, workspace: workspace, other: other, sent: sent))
    }
}

@MainActor @Test func a3891_pinMovesOneMountedRowOnlyOnHostEventsInBothLayouts() async throws {
    for layout in [PageLayout.classic, .notion] {
        try await a3891List(layout) { scene in
            let list = scene.list
            let heading = try #require(find(list, scene.heading))
            let row = try #require(find(list, scene.row))
            let organization = try #require(scene.panel.list.sections.first?.id)
            let next = try #require(find(list, scene.notion ? SidebarID.group("inProgress") : WorkID.organization(organization)))
            #expect(topFrame(heading, in: list).maxY <= topFrame(row, in: list).minY)
            #expect(topFrame(row, in: list).maxY <= topFrame(next, in: list).minY)
            #expect(findAll(list, prefix: scene.row).count == 1)
            if !scene.notion {
                let project = try #require(find(list, WorkID.project(scene.workspace.projectID)))
                #expect(next.accessibilityLabel() == "Studio, 1")
                #expect(project.accessibilityLabel() == "Editor, 0")
                #expect(find(list, WorkID.firstWorkspace(scene.workspace.projectID)) == nil)
                #expect(find(list, WorkID.newWorkspace(scene.workspace.projectID)) != nil)
            }
            Attachment.record(try Snapshotter.png(of: list, size: list.bounds.size), named: "a3891-\(layout.rawValue).png")
            let menu = try scene.menu()
            #expect(menu.items.first?.identifier == WorkspaceRenameID.item)
            let index = try #require(menu.items.firstIndex { $0.title == "Unpin" })
            menu.performActionForItem(at: index)
            menu.performActionForItem(at: index)
            try await a35Until("one unpin") { !scene.sent.value.isEmpty }
            #expect(scene.sent.value == [.with {
                $0.workspaceID = scene.workspace.workspaceID
                $0.createdMs = scene.workspace.createdMs
                $0.expectedChangedMs = scene.workspace.pin.changedMs
            }])
            #expect(find(list, scene.heading) != nil)
            var received = scene.workspace
            received.pin.pinned = false
            received.pin.changedMs += 1
            try scene.publish(received)
            #expect(find(list, scene.heading) == nil)
            #expect(findAll(list, prefix: scene.row).count == 1)
            let again = try scene.menu()
            let pin = try #require(again.items.firstIndex { $0.title == "Pin" })
            again.performActionForItem(at: pin)
            try await a35Until("pin after explicit unpin") { scene.sent.value.count == 2 }
            #expect(scene.sent.value.last?.pinned == true && scene.sent.value.last?.expectedChangedMs == received.pin.changedMs)
            #expect(find(list, scene.heading) == nil)
            received.pin.pinned = true
            received.pin.changedMs += 1
            try scene.publish(received)
            #expect(press(list, scene.row))
            #expect(scene.app.work.selectedWorkspaceID == scene.workspace.workspaceID)
        }
    }
}

@MainActor @Test func a3891_ownerMembershipAndProjectFilterSurvivePinAndUnpin() async throws {
    try await a3891List(.notion) { scene in
        let sidebar = scene.panel.sidebar
        sidebar.byOwner = true
        sidebar.layoutSubtreeIfNeeded()
        #expect(findAll(sidebar, prefix: scene.row).count == 1)
        #expect(find(sidebar, scene.row)?.toolTip?.contains("Editing") == true)
        sidebar.filterProject(scene.other.projectID, on: a3891Host)
        sidebar.layoutSubtreeIfNeeded()
        #expect(find(sidebar, scene.heading) == nil && find(sidebar, scene.row) == nil)
        #expect(find(sidebar, SidebarID.row(scene.other.workspaceID)) != nil)
        sidebar.filterProject(scene.workspace.projectID, on: a3891Host)
        sidebar.layoutSubtreeIfNeeded()
        #expect(press(sidebar, scene.heading))
        sidebar.layoutSubtreeIfNeeded()
        #expect(find(sidebar, scene.row) == nil)
        var unpinned = scene.workspace
        unpinned.pin.pinned = false
        unpinned.pin.changedMs += 1
        try scene.publish(unpinned)
        #expect(find(sidebar, scene.heading) == nil)
        #expect(find(sidebar, scene.row)?.toolTip?.contains("Editing") == true)
        #expect(sidebar.owner.members[unpinned.workspaceID]?.groupID == unpinned.groupID)
        #expect(scene.sent.value.isEmpty)
    }
}

@MainActor @Test func a3891_oldMacKeepsItsRowsAndActionsWithoutPinControls() async throws {
    for layout in [PageLayout.classic, .notion] {
        try await a3891List(layout, supported: false) { scene in
            #expect(find(scene.list, scene.heading) == nil)
            #expect(findAll(scene.list, prefix: scene.row).count == 1)
            let menu = try scene.menu()
            #expect(menu.items.first?.identifier == WorkspaceRenameID.item)
            #expect(menu.items.allSatisfy { $0.title != "Pin" && $0.title != "Unpin" })
            #expect(press(scene.list, scene.row))
            #expect(scene.app.work.selectedWorkspaceID == scene.workspace.workspaceID)
            #expect(scene.sent.value.isEmpty)
        }
    }
}

@MainActor @Test func a3891_changedRevisionRecreatedRowAndDisconnectedMacRejectOldMenus() async throws {
    try await a3891List(.notion) { scene in
        let work = scene.app.work
        var notices: [String] = []
        work.notice = { notices.append($0) }
        var current = scene.workspace
        for change in ["revision", "creation", "connection"] {
            let menu = try scene.menu()
            let index = try #require(menu.items.firstIndex { $0.title == "Unpin" })
            if change == "connection" {
                work.isConnected = { _ in false }
                let offline = try scene.menu()
                #expect(offline.items.allSatisfy { $0.title != "Unpin" })
            } else {
                if change == "creation" { current.createdMs += 1 } else { current.pin.changedMs += 1 }
                try scene.publish(current)
            }
            notices.removeAll()
            menu.performActionForItem(at: index)
            try await a35Until("stale pin rejected") { !notices.isEmpty || !scene.sent.value.isEmpty }
            #expect(!notices.isEmpty && scene.sent.value.isEmpty)
        }
    }
}

@MainActor @Test func a3891_hostErrorLeavesTheGroupVisibleAndReportsFailure() async throws {
    try await a3891List(.classic, reject: true) { scene in
        var error: String?
        scene.app.work.notice = { error = $0 }
        let menu = try scene.menu()
        let index = try #require(menu.items.firstIndex { $0.title == "Unpin" })
        menu.performActionForItem(at: index)
        try await a35Until("host refusal visible") { error != nil }
        #expect(error?.isEmpty == false && scene.sent.value.count == 1)
        #expect(find(scene.list, scene.heading) != nil)
    }
}

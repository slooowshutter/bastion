import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private let a3234ID = AgentsProject.ID(hostID: "rec-box", projectID: "p-o1")

@MainActor private func a3234Snapshot() throws -> BNHostSnapshot {
    var snapshot = try A949AppBench.snapshot()
    snapshot.workspaces.removeAll { $0.projectID == a3234ID.projectID }
    snapshot.projects[1].name = snapshot.projects[0].name
    snapshot.projects.append(.with {
        $0.projectID = "folder"
        $0.organizationID = "o1"
        $0.kind = .folder
        $0.name = "Notes"
    })
    return snapshot
}

@MainActor private func a3234Open(_ app: AppModel, _ dock: DockAppHost) async throws -> (DashboardModel, AgentsProject, Int) {
    let owner = dock.controller
    try await a35Until("The repository is listed") { app.work.hosts().first?.work.projects.count == 3 }
    if !app.work.isListOpen { app.work.toggleList() }
    owner.attachDashboard()
    let model = try #require(owner.dashboard?.model)
    model.registeredApp = { [weak app] in app }
    let project = try #require(AgentsProject.byID(app.work.hosts())[a3234ID])
    let generation = await app.work.connection(a3234ID.hostID)?.chatActionGeneration
    owner.showHome(nil)
    model.titleProject = a3234ID
    owner.root.layoutSubtreeIfNeeded()
    try #require(owner.home.isOn && model.page == .overview)
    return (model, project, try #require(generation))
}

@MainActor @Test func a3234_emptyRepositoryUsesOneBoundRequestAndKeepsItsFilter() async throws {
    let sent = Shared<[BNCreateWorkspace]>([])
    let answer: @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? = { command in
        guard case .createWorkspace(let create) = command.body else { return nil }
        sent.change { $0.append(create) }
        return .workspace(.with {
            $0.workspaceID = "new-workspace"
            $0.projectID = create.projectID
            $0.state = .creating
        })
    }
    try await withFixApp(snapshot: a3234Snapshot(), answer: answer) { app, dock in
        let (model, project, generation) = try await a3234Open(app, dock)
        let work = app.work
        #expect(project.name.contains(a3234ID.projectID))
        let sidebar = try #require((dock.workShell.view.list as? WorkPanelView)?.sidebar)
        sidebar.filterProject(a3234ID.projectID, on: a3234ID.hostID)
        try #require(sidebar.projectID == a3234ID.projectID)
        let choice = try #require(work.homeProject(project, in: model))
        #expect(choice.canCreate)
        let accepted = work.createHomeWorkspace(choice, generation: generation, in: model, stillSelected: { true })
        let duplicate = work.createHomeWorkspace(choice, generation: generation, in: model, stillSelected: { true })
        #expect(accepted && !duplicate)
        try await a35Until("Creation finished") { work.creatingFromHome == nil }
        #expect(sent.value == [.with { $0.projectID = a3234ID.projectID }])
        #expect(!dock.controller.home.isOn && work.selectedWorkspaceID == "new-workspace")
        #expect(sidebar.createdWorkspaceID == "new-workspace" && sidebar.projectID == a3234ID.projectID)
    }
}

@MainActor @Test func a3234_rechecksSelectionFilterAvailabilityAndRepositoryBeforeSending() async throws {
    let sent = Shared(0)
    try await withFixApp(snapshot: a3234Snapshot(), answer: { command in
        if case .createWorkspace = command.body { sent.change { $0 += 1 } }
        return nil
    }) { app, dock in
        let (model, project, generation) = try await a3234Open(app, dock)
        let work = app.work
        let choice = try #require(work.homeProject(project, in: model))
        let sidebar = try #require((dock.workShell.view.list as? WorkPanelView)?.sidebar)
        let hosts = work.hosts
        let connected = work.isConnected
        @MainActor func request() -> Bool { work.createHomeWorkspace(choice, generation: generation, in: model, stillSelected: { true }) }
        let stale = work.createHomeWorkspace(choice, generation: generation, in: model, stillSelected: { false })
        #expect(!stale)
        sidebar.filterProject("p-o2", on: a3234ID.hostID)
        #expect(work.homeProject(project, in: model)?.canCreate == false && !request())
        sidebar.filterProject(nil, on: a3234ID.hostID)
        work.isConnected = { _ in false }
        #expect(!request())
        work.isConnected = connected
        var changed = hosts()
        let target = try #require(changed[0].work.projects.firstIndex { $0.projectID == a3234ID.projectID })
        changed[0].work.projects[target].name = "Replacement"
        work.hosts = { [changed] in changed }
        #expect(!request())
        changed[0].chip.id = "different"
        work.hosts = { [changed] in changed }
        #expect(!request())
        work.hosts = hosts
        let folder = try #require(AgentsProject.byID(hosts()).values.first { $0.id.projectID == "folder" })
        model.titleProject = folder.id
        #expect(!request())
        let files = try #require(work.homeProject(folder, in: model))
        let accepted = work.createHomeWorkspace(files, generation: generation, in: model, stillSelected: { true })
        #expect(!files.canCreate && !accepted)
        work.addHomeRepository(files, in: model)
        guard case .addProject(let sheet) = work.sheet else { Issue.record("Add project sheet missing"); return }
        #expect(sheet.machineID == a3234ID.hostID && sent.value == 0)
    }
}

@MainActor @Test func a3234_failureAndLateSuccessLeaveTheCurrentWorkspaceAlone() async throws {
    let sent = Shared(0)
    let selected = Shared(true)
    try await withFixApp(snapshot: a3234Snapshot(), answer: { command in
        guard case .createWorkspace(let create) = command.body else { return nil }
        sent.change { $0 += 1 }
        if sent.value == 1 { return .error(.with { $0.code = .limitExceeded; $0.message = "Too many workspaces" }) }
        if sent.value == 2 { return .workspace(.with { $0.workspaceID = "wrong"; $0.projectID = "other"; $0.state = .ready }) }
        selected.change { $0 = false }
        return .workspace(.with { $0.workspaceID = "made"; $0.projectID = create.projectID; $0.state = .ready })
    }) { app, dock in
        let (model, project, generation) = try await a3234Open(app, dock)
        let work = app.work
        let before = work.selectedWorkspaceID
        var notices: [String] = []
        work.notice = { notices.append($0) }
        for expected in ["Too many workspaces", "not confirmed", "Workspace created"] {
            let choice = try #require(work.homeProject(project, in: model))
            let accepted = work.createHomeWorkspace(choice, generation: generation, in: model, stillSelected: { selected.value })
            #expect(accepted)
            try await a35Until("The reply was handled") { work.creatingFromHome == nil }
            #expect(notices.last?.contains(expected) == true)
            #expect(dock.controller.home.isOn && work.selectedWorkspaceID == before)
        }
        #expect(sent.value == 3 && notices.count == 3)
    }
}

@MainActor @Test func a3234_projectsShowActionsAtBothWidthsInEitherLayout() async throws {
    try await withFixApp(snapshot: a3234Snapshot()) { app, dock in
        let (model, _, _) = try await a3234Open(app, dock)
        let owner = dock.controller
        for layout in [PageLayout.classic, .notion] {
            model.layout = { layout }
            model.objectWillChange.send()
            for width in [820, 1512] {
                let size = NSSize(width: width, height: 800)
                owner.window?.setContentSize(size)
                owner.root.layoutSubtreeIfNeeded()
                let png = try Snapshotter.png(of: owner.root, size: size, scale: 1)
                #expect(!png.isEmpty && owner.home.isOn)
                Attachment.record(png, named: "a3234-\(layout.rawValue)-\(width).png")
            }
        }
    }
}

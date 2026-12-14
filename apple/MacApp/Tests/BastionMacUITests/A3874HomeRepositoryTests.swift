import BastionKit
import Testing

@testable import BastionMacUI

private let a3874ID = AgentsProject.ID(hostID: "rec-box", projectID: "p-o2")

@MainActor private func a3874Snapshot() throws -> BNHostSnapshot {
    var snapshot = try A949AppBench.snapshot()
    snapshot.organizations[0].gitLoginID = "l1"
    snapshot.organizations[1].gitLoginID = "l2"
    snapshot.gitLogins[1] = makeLogin("l2", "work", account: "studio")
    return snapshot
}

@MainActor private func a3874Open(_ app: AppModel, _ dock: DockAppHost) async throws -> (DashboardModel, HomeProjectChoice) {
    try await a35Until("both repositories") { app.work.hosts().first?.work.projects.count == 2 }
    let owner = dock.controller
    owner.attachDashboard()
    let model = try #require(owner.dashboard?.model)
    model.registeredApp = { [weak app] in app }
    owner.showHome(nil)
    model.titleProject = a3874ID
    owner.root.layoutSubtreeIfNeeded()
    let project = try #require(AgentsProject.byID(app.work.hosts())[a3874ID])
    let choice = try #require(app.work.homeProject(project, in: model))
    return (model, choice)
}

@MainActor @Test func a3874_homeListsTheSelectedOrganizationFirstAndHonorsExplicitPicks() async throws {
    let listed = Shared<[String]>([])
    try await withFixApp(snapshot: a3874Snapshot(), answer: { command in
        if case .listRepos(let request) = command.body {
            listed.change { $0.append(request.gitLoginID) }
            return .repos(.init())
        }
        if case .listFolder = command.body { return .folder(.init()) }
        return nil
    }) { app, dock in
        let (model, choice) = try await a3874Open(app, dock)
        let work = app.work
        work.addHomeRepository(choice, in: model)
        guard case .addProject(let adding) = work.sheet else { Issue.record("Missing Home sheet"); return }
        #expect(adding.machineID == a3874ID.hostID && adding.organizationID == "o2" && adding.loginID == "l2")
        #expect(!adding.loginPicked)
        try await a35Until("selected GitHub login") { !listed.value.isEmpty }
        #expect(listed.value == ["l2"])
        work.send(AddProjectAction.setLogin("l1"))
        try await a35Until("chosen GitHub login") { listed.value.count >= 2 }
        #expect(listed.value == ["l2", "l1"])
        guard case .addProject(let changed) = work.sheet else { Issue.record("Missing changed sheet"); return }
        #expect(changed.organizationID == "o2" && changed.loginID == "l1" && changed.loginPicked)
        work.send(AddProjectAction.cancel)
        work.send(WorkspaceListAction.addProject)
        guard case .addProject(let general) = work.sheet else { Issue.record("Missing general sheet"); return }
        #expect(general.organizationID == "o1" && general.loginID == "l1" && general.mode == .open)
        try await a35Until("general GitHub login") { listed.value.count >= 3 }
        #expect(listed.value == ["l2", "l1", "l1"])
    }
}

@MainActor @Test func a3874_loggedOutOwnerKeepsItsOrganizationWithTheFirstWorkingLogin() async throws {
    var snapshot = try a3874Snapshot()
    snapshot.gitLogins[1] = makeLogin("l2", "work")
    let listed = Shared<[String]>([])
    try await withFixApp(snapshot: snapshot, answer: { command in
        if case .listRepos(let request) = command.body {
            listed.change { $0.append(request.gitLoginID) }
            return .repos(.init())
        }
        return nil
    }) { app, dock in
        let (model, choice) = try await a3874Open(app, dock)
        app.work.addHomeRepository(choice, in: model)
        guard case .addProject(let adding) = app.work.sheet else { Issue.record("Missing fallback sheet"); return }
        #expect(adding.organizationID == "o2" && adding.loginID == "l1")
        try await a35Until("first working login") { !listed.value.isEmpty }
        #expect(listed.value == ["l1"])
    }
}

@MainActor @Test func a3874_homeRejectsDisconnectedReassignedMissingOrAmbiguousOwners() async throws {
    let listed = Shared(0)
    try await withFixApp(snapshot: a3874Snapshot(), answer: { command in
        if case .listRepos = command.body { listed.change { $0 += 1 } }
        return nil
    }) { app, dock in
        let (model, choice) = try await a3874Open(app, dock)
        let work = app.work
        let hostID = a3874ID.hostID
        let original = try #require(app.hosts[hostID])
        // WorkStore sorts the snapshot by project name, so Fitfight precedes Personal here.
        let project = try #require(original.work.projects.firstIndex { $0.projectID == a3874ID.projectID })
        let owner = try #require(original.work.organizations.firstIndex { $0.organizationID == "o2" })
        let login = try #require(original.work.gitLogins.first { $0.gitLoginID == "l2" })
        defer { app.hosts[hostID] = original }
        @MainActor func refuse(_ changed: AppModel.Host, fresh: Bool = false) {
            app.hosts[hostID] = changed
            work.addHomeRepository(choice, in: model)
            #expect(work.sheet == nil)
            if fresh, let now = work.homeProject(choice.project, in: model) {
                work.addHomeRepository(now, in: model)
                #expect(work.sheet == nil)
            }
        }
        var host = original
        host.connectionState = .disconnected
        refuse(host)
        host = original
        host.work.projects[project].organizationID = "o1"
        refuse(host)
        host.work.projects[project].organizationID = ""
        refuse(host, fresh: true)
        host = original
        host.work.organizations[owner].gitLoginID = "l1"
        refuse(host)
        host = original
        host.work.organizations.remove(at: owner)
        refuse(host, fresh: true)
        host = original
        host.work.organizations.append(original.work.organizations[owner])
        refuse(host, fresh: true)
        host = original
        host.work.gitLogins.append(login)
        refuse(host, fresh: true)
        #expect(listed.value == 0)
    }
}

@MainActor @Test func a3874_withoutOrganizationsThereIsNoInventedOwner() async throws {
    var snapshot = try a3874Snapshot()
    snapshot.organizations = []
    snapshot.projects[1].organizationID = ""
    try await withFixApp(snapshot: snapshot) { app, dock in
        let (model, choice) = try await a3874Open(app, dock)
        app.work.addHomeRepository(choice, in: model)
        guard case .addProject(let adding) = app.work.sheet else { Issue.record("Missing unassigned sheet"); return }
        #expect(adding.organizationID.isEmpty && adding.loginID == "l1")
        app.work.send(AddProjectAction.cancel)
    }
}

@MainActor @Test func a3874_disconnectBeforeTheInitialReadsSendsNeitherListing() async throws {
    let reads = Shared(0)
    try await withFixApp(snapshot: a3874Snapshot(), answer: { command in
        switch command.body {
        case .listFolder, .listRepos: reads.change { $0 += 1 }
        default: break
        }
        return nil
    }) { app, dock in
        let (model, choice) = try await a3874Open(app, dock)
        let work = app.work
        let connected = work.isConnected
        defer { work.isConnected = connected }
        work.addHomeRepository(choice, in: model)
        #expect(work.sheet != nil)
        work.isConnected = { _ in false }
        try await a35Until("the unavailable sheet was dismissed") { work.sheet == nil }
        #expect(reads.value == 0)
    }
}

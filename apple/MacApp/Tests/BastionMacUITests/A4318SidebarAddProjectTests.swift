import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4318Snapshot() throws -> BNHostSnapshot {
    var snapshot = try A949AppBench.snapshot()
    snapshot.organizations[0].gitLoginID = "l1"
    snapshot.organizations[1].gitLoginID = "l2"
    snapshot.gitLogins[1] = makeLogin("l2", "work", account: "studio")
    snapshot.chats = []
    return snapshot
}

@MainActor private func a4318Sidebar(_ app: AppModel, _ dock: DockAppHost, selected: String? = nil,
                                      filter: String? = "p-o2") async throws -> SidebarView {
    let work = app.work
    try await a35Until("the fixture logins") { work.hosts().first?.work.gitLogins.count == 2 }
    let dashboard = try #require(dock.controller.dashboard?.model)
    dashboard.registeredApp = { [weak app] in app }
    if let selected { work.show(workspaceID: selected, onHost: "rec-box") }
    if !work.isListOpen { work.toggleList() }
    let sidebar = try #require((dock.workShell.view.list as? WorkPanelView)?.sidebar)
    // Keep the controller and menu live without presenting a sheet or requesting focus.
    work.changed = {}
    work.focusTerminal = {}
    work.notice = { _ in }
    sidebar.isHidden = false
    sidebar.filterProject(filter, on: "rec-box")
    try #require(sidebar.projectID == filter)
    return sidebar
}

@MainActor private func a4318Pick(_ menu: NSMenu) throws {
    let index = try #require(menu.items.firstIndex { $0.identifier?.rawValue == SidebarID.addProjectItem })
    menu.performActionForItem(at: index)
}

private func a4318Answer(_ command: BNCommand, calls: Shared<[String]>) -> BNCommandResult.OneOf_Result? {
    switch command.body {
    case .listFolder:
        calls.change { $0.append("folder") }
        return .folder(.init())
    case .listRepos(let request):
        calls.change { $0.append(request.gitLoginID) }
        return .repos(.with { $0.repos = [.with { $0.nameWithOwner = "studio/calendar" }] })
    default:
        return nil
    }
}

@MainActor @Test func a4318_filterOverridesSelectionAndGeneralAddRetainsItsDefault() async throws {
    let calls = Shared<[String]>([])
    try await withFixApp(snapshot: a4318Snapshot(), answer: { a4318Answer($0, calls: calls) }) { app, dock in
        let sidebar = try await a4318Sidebar(app, dock, selected: "w-o1")
        let work = app.work
        try a4318Pick(sidebar.newWorkspaceMenu())
        guard case .addProject(let adding) = work.sheet else { Issue.record("Missing Sidebar form"); return }
        #expect(adding.mode == .open && adding.machineID == "rec-box")
        #expect(adding.organizationID == "o2" && adding.loginID == "l2" && !adding.loginPicked)
        try await a35Until("the second organization's first listings") {
            guard case .addProject(let form) = work.sheet else { return false }
            return !form.picker.loading && form.repos.first?.nameWithOwner == "studio/calendar"
        }
        #expect(calls.value.sorted() == ["folder", "l2"])
        #expect(work.selectedWorkspaceID == "w-o1" && sidebar.projectID == "p-o2")
        work.send(AddProjectAction.cancel)
        work.send(WorkspaceListAction.addProject)
        guard case .addProject(let general) = work.sheet else { Issue.record("Missing general form"); return }
        #expect(general.mode == .open && general.organizationID == "o1" && general.loginID == "l1")
        try await a35Until("the general listings") { calls.value.count >= 4 }
        #expect(calls.value.sorted() == ["folder", "folder", "l1", "l2"])
    }
}

@MainActor @Test func a4318_allProjectsFollowsSelectedWorkspaceAndPreservesLoginFallback() async throws {
    var snapshot = try a4318Snapshot()
    snapshot.gitLogins[1] = makeLogin("l2", "work")
    let calls = Shared<[String]>([])
    try await withFixApp(snapshot: snapshot, answer: { a4318Answer($0, calls: calls) }) { app, dock in
        let sidebar = try await a4318Sidebar(app, dock, selected: "w-o2", filter: nil)
        try a4318Pick(sidebar.newWorkspaceMenu())
        guard case .addProject(let form) = app.work.sheet else { Issue.record("Missing selected form"); return }
        #expect(form.organizationID == "o2" && form.loginID == "l1")
        try await a35Until("fallback login") { calls.value.count >= 2 }
        #expect(calls.value.sorted() == ["folder", "l1"])
    }
}

@MainActor @Test func a4318_firstUseWithNoProjectsOrOrganizationsDoesNotInventOne() async throws {
    var snapshot = try a4318Snapshot()
    snapshot.workspaces = []
    snapshot.projects = []
    snapshot.organizations = []
    let calls = Shared<[String]>([])
    try await withFixApp(snapshot: snapshot, answer: { a4318Answer($0, calls: calls) }) { app, dock in
        let sidebar = try await a4318Sidebar(app, dock, filter: nil)
        try a4318Pick(sidebar.newWorkspaceMenu())
        guard case .addProject(let form) = app.work.sheet else { Issue.record("Missing first use form"); return }
        #expect(form.organizationID.isEmpty && form.mode == .open && form.loginID == "l1")
        try await a35Until("first use listings") { calls.value.count >= 2 }
        #expect(calls.value.sorted() == ["folder", "l1"])
    }
}

@MainActor @Test func a4318_replacementAmbiguityDisconnectAndRetiredVisitSendNoReads() async throws {
    let calls = Shared<[String]>([])
    try await withFixApp(snapshot: a4318Snapshot(), answer: { a4318Answer($0, calls: calls) }) { app, dock in
        let sidebar = try await a4318Sidebar(app, dock, selected: "w-o1")
        let work = app.work
        let original = try #require(app.hosts["rec-box"])
        defer { app.hosts["rec-box"] = original }
        let index = try #require(original.work.organizations.firstIndex { $0.organizationID == "o2" })
        let menu = sidebar.newWorkspaceMenu()
        var host = original
        host.work.organizations[index].createdMs += 1
        app.hosts["rec-box"] = host
        try a4318Pick(menu)
        #expect(work.sheet == nil)
        host = original
        host.work.organizations.append(original.work.organizations[index])
        app.hosts["rec-box"] = host
        try a4318Pick(sidebar.newWorkspaceMenu())
        #expect(work.sheet == nil)
        host = original
        host.work.gitLogins.append(original.work.gitLogins[1])
        app.hosts["rec-box"] = host
        try a4318Pick(sidebar.newWorkspaceMenu())
        #expect(work.sheet == nil)
        host = original
        host.connectionState = .disconnected
        app.hosts["rec-box"] = host
        try a4318Pick(sidebar.newWorkspaceMenu())
        #expect(work.sheet == nil)
        app.hosts["rec-box"] = original
        try a4318Pick(sidebar.newWorkspaceMenu())
        try #require(work.sheet != nil)
        sidebar.filterProject("p-o1", on: "rec-box")
        sidebar.filterProject("p-o2", on: "rec-box")
        try await a35Until("retired before the first read") { work.sheet == nil }
        #expect(calls.value.isEmpty)
        #expect(work.selectedWorkspaceID == "w-o1")
    }
}

@MainActor @Test func a4318_lateListingCannotPopulateAReplacementOrganization() async throws {
    let calls = Shared<[String]>([])
    try await withFixApp(snapshot: a4318Snapshot(), answer: { a4318Answer($0, calls: calls) }) { app, dock in
        let sidebar = try await a4318Sidebar(app, dock, selected: "w-o1")
        let work = app.work
        let hosts = work.hosts
        defer { work.hosts = hosts }
        work.hosts = {
            var current = hosts()
            if calls.value.contains("l2") { current[0].work.organizations[1].createdMs += 1 }
            return current
        }
        try a4318Pick(sidebar.newWorkspaceMenu())
        try await a35Until("the second login's response was rejected") {
            guard calls.value.contains("l2") else { return false }
            guard case .addProject(let form) = work.sheet else { return true }
            return !form.reposLoading
        }
        if case .addProject(let form) = work.sheet {
            #expect(form.repos.isEmpty && form.selectedRepo == nil && form.reposError != nil)
        }
        #expect(work.selectedWorkspaceID == "w-o1" && sidebar.projectID == "p-o2")
    }
}

@MainActor @Test func a4318_anAutomaticRefreshCannotStartTheOtherAccountsListing() async throws {
    let calls = Shared<[String]>([])
    try await withFixApp(snapshot: a4318Snapshot(), answer: { a4318Answer($0, calls: calls) }) { app, dock in
        let sidebar = try await a4318Sidebar(app, dock, selected: "w-o1")
        let work = app.work
        let original = try #require(app.hosts["rec-box"])
        defer { app.hosts["rec-box"] = original }
        try a4318Pick(sidebar.newWorkspaceMenu())
        try await a35Until("the original listings") { calls.value.count >= 2 }
        var host = original
        host.work.gitLogins.removeAll { $0.gitLoginID == "l2" }
        app.hosts["rec-box"] = host
        work.render()
        try await a35Until("the refresh retired the form") { work.sheet == nil }
        #expect(calls.value.sorted() == ["folder", "l2"])
        #expect(dock.controller.window?.isVisible == false && dock.controller.window?.attachedSheet == nil)
    }
}

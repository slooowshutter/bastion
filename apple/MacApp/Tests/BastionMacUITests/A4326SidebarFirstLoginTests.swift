import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4326SignedOut(
    _ test: @MainActor (AppModel, WorkController, Shared<[String]>) async throws -> Void
) async throws {
    var snapshot = try A949AppBench.snapshot()
    snapshot.organizations[0].gitLoginID = "l1"
    snapshot.organizations[1].gitLoginID = "l2"
    snapshot.gitLogins = [makeLogin("l1", "personal"), makeLogin("l2", "work")]
    snapshot.chats = []
    let reads = Shared<[String]>([])
    try await withFixApp(snapshot: snapshot, answer: { command in
        switch command.body {
        case .listFolder:
            return .folder(.init())
        case .listRepos(let request):
            reads.change { $0.append(request.gitLoginID) }
            return .repos(.with { $0.repos = [.with { $0.nameWithOwner = request.gitLoginID + "/calendar" }] })
        default:
            return nil
        }
    }) { app, dock in
        let work = app.work
        try await a35Until("the signed-out Mac") { app.hosts["rec-box"]?.work.gitLogins.count == 2 }
        let host = try #require(app.hosts["rec-box"])
        defer { app.hosts["rec-box"] = host }
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        work.show(workspaceID: "w-o1", onHost: "rec-box")
        if !work.isListOpen { work.toggleList() }
        let sidebar = try #require((dock.workShell.view.list as? WorkPanelView)?.sidebar)
        // Refresh the hidden form only when the test supplies a new host report.
        work.changed = {}
        work.focusTerminal = {}
        work.notice = { _ in }
        sidebar.isHidden = false
        sidebar.filterProject("p-o2", on: "rec-box")
        let menu = sidebar.newWorkspaceMenu()
        let index = try #require(menu.items.firstIndex { $0.identifier?.rawValue == SidebarID.addProjectItem })
        menu.performActionForItem(at: index)
        try await a35Until("the signed-out folder listing") {
            guard case .addProject(let form) = work.sheet else { return false }
            return !form.picker.loading && form.organizationID == "o2" && !form.anyLoginWorks && form.loginID.isEmpty
        }
        try #require(reads.value.isEmpty)
        try await test(app, work, reads)
        #expect(work.selectedWorkspaceID == "w-o1" && sidebar.projectID == "p-o2")
        #expect(dock.controller.window?.isVisible == false && dock.controller.window?.attachedSheet == nil)
    }
}

@MainActor @Test func a4326_theFirstWorkingLoginIsPinnedAndExplicitChangesStillWork() async throws {
    try await a4326SignedOut { app, work, reads in
        app.hosts["rec-box"]?.work.gitLogins = [makeLogin("l1", "personal", account: "one"), makeLogin("l2", "work", account: "two")]
        work.render()
        work.render()
        try await a35Until("the selected organization's own listing") {
            guard case .addProject(let form) = work.sheet else { return false }
            return form.repos.first?.nameWithOwner == "l2/calendar" && !form.loginPicked && form.mode == .open
        }
        #expect(reads.value == ["l2"])
        work.send(AddProjectAction.setLogin("l1"))
        try await a35Until("the explicit login") {
            guard case .addProject(let form) = work.sheet else { return false }
            return form.repos.first?.nameWithOwner == "l1/calendar" && form.loginPicked && form.organizationID == "o2"
        }
        work.send(AddProjectAction.setOrganization("o1"))
        guard case .addProject(let changed) = work.sheet else { Issue.record("Lost the explicit choice"); return }
        #expect(changed.organizationID == "o1" && changed.loginID == "l1")
        #expect(reads.value == ["l2", "l1"])
    }
}

@MainActor @Test func a4326_aNewLoginCannotListForAReplacementOrganization() async throws {
    try await a4326SignedOut { app, work, reads in
        app.hosts["rec-box"]?.work.organizations[1].createdMs += 1
        app.hosts["rec-box"]?.work.gitLogins[0] = makeLogin("l1", "personal", account: "one")
        work.render()
        try await a35Until("the replaced organization retired its form") { work.sheet == nil }
        #expect(reads.value.isEmpty)
    }
}

@MainActor @Test func a4326_twoRefreshesBeforeTheReadCannotSwitchLogins() async throws {
    try await a4326SignedOut { app, work, reads in
        app.hosts["rec-box"]?.work.gitLogins[1] = makeLogin("l2", "work", account: "two")
        work.render()
        // The first task has not had a turn yet.
        app.hosts["rec-box"]?.work.gitLogins = [makeLogin("l1", "personal", account: "one"), makeLogin("l2", "work")]
        work.render()
        try await a35Until("the old listing retired") { work.sheet == nil }
        #expect(reads.value.isEmpty)
    }
}

@MainActor @Test func a4326_aLateListingCannotFillAReplacedForm() async throws {
    try await a4326SignedOut { app, work, reads in
        let original = work.hosts
        defer { work.hosts = original }
        work.hosts = {
            var hosts = original()
            if !reads.value.isEmpty { hosts[0].work.organizations[1].createdMs += 1 }
            return hosts
        }
        app.hosts["rec-box"]?.work.gitLogins[0] = makeLogin("l1", "personal", account: "one")
        work.render()
        try await a35Until("the stale fallback reply was refused") {
            guard case .addProject(let form) = work.sheet else { return false }
            return form.reposError != nil && !form.reposLoading && form.repos.isEmpty && form.selectedRepo == nil
        }
        #expect(reads.value == ["l1"])
    }
}

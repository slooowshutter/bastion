import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4637HomeRepositoryScopeTests {
    private let id = AgentsProject.ID(hostID: "rec-box", projectID: "p-o2")
    private let calls = Shared<[String]>([])
    private let terminals = Shared<[String]>([])

    private func form(_ work: WorkController) -> AddProjectModel? {
        if case .addProject(let model) = work.sheet { return model }
        return nil
    }

    private func visit(
        signedIn: Bool = false, terminal: Bool = false, retryIDs: Shared<[String]>? = nil,
        _ test: @MainActor (AppModel, DashboardModel, WorkController) async throws -> Void
    ) async throws {
        var snapshot = try A949AppBench.snapshot()
        snapshot.chats = []
        snapshot.organizations[0].gitLoginID = "l1"
        snapshot.organizations[1].gitLoginID = "l2"
        snapshot.gitLogins = [
            makeLogin("l1", "personal", account: signedIn ? "one" : ""),
            makeLogin("l2", "work", account: signedIn ? "two" : "")
        ]
        if terminal { snapshot.gitLogins[0].terminalID = "existing" }
        let calls = self.calls, terminals = self.terminals
        try await withFixApp(snapshot: snapshot, answer: { command in
            switch command.body {
            case .listFolder(let request):
                calls.change { $0.append("folder" + request.folderToken) }
                return .folder(.with { $0.folderToken = request.folderToken.isEmpty ? "home" : request.folderToken })
            case .openProject:
                calls.change { $0.append("open") }
                return .done(.init())
            case .listRepos(let request):
                let name = request.gitLoginID + "/" + request.owner
                calls.change { $0.append(name) }
                return .repos(.with { $0.repos = [.with { $0.nameWithOwner = name + "calendar" }] })
            case .cloneProject(let request):
                calls.change { $0.append("clone " + request.organizationID + " " + request.repo) }
                if let retryIDs {
                    retryIDs.change { $0.append(command.commandID) }
                    if retryIDs.value.count == 1 { return a35Error(.failedPrecondition, "Clone refused") }
                }
                return .project(.with {
                    $0.projectID = "calendar"
                    $0.name = "calendar"
                    $0.kind = .git
                    $0.organizationID = request.organizationID
                })
            case .updateOrganization(let update):
                calls.change { $0.append("assign " + update.organization.organizationID + " " + update.organization.gitLoginID) }
                return .organization(update.organization)
            case .createGitLogin(let create):
                calls.change { $0.append("login") }
                var login = makeLogin("fresh", create.name)
                login.terminalID = "new"
                return .gitLogin(login)
            default:
                return nil
            }
        }) { app, dock in
            let work = app.work
            try await a35Until("both project records and the paired Mac") {
                app.hosts[id.hostID]?.work.projects.count == 2 && LiveMachineTarget.resolve(id.hostID, in: app) != nil
            }
            let saved = try #require(app.hosts[id.hostID])
            defer { app.hosts[id.hostID] = saved }
            work.showTerminal = { name in terminals.change { $0.append(name) } }
            work.focusTerminal = {}
            work.notice = { _ in }
            let owner = dock.controller
            owner.attachDashboard()
            let model = try #require(owner.dashboard?.model)
            model.registeredApp = { [weak app] in app }
            owner.showHome(nil)
            model.titleProject = id
            owner.root.layoutSubtreeIfNeeded()
            let project = try #require(AgentsProject.byID(work.hosts())[id])
            let choice = try #require(work.homeProject(project, in: model))
            work.addHomeRepository(choice, in: model)
            try await a35Until("the selected project’s initial reads") {
                guard let current = form(work) else { return false }
                return current.organizationID == "o2" && !current.picker.loading && !current.reposLoading
            }
            try #require(calls.value.sorted() == (signedIn ? ["folder", "l2/"] : ["folder"]))
            try await test(app, model, work)
            #expect(owner.window?.isVisible == false && owner.window?.attachedSheet == nil)
        }
    }

    @Test func a4637_firstWorkingLoginStaysPinnedThroughEditsAndConfirmation() async throws {
        try await visit { app, _, work in
            app.hosts[id.hostID]?.work.gitLogins = [makeLogin("l1", "personal", account: "one"), makeLogin("l2", "work", account: "two")]
            work.render()
            work.render()
            try await a35Until("the selected organization’s first working login") {
                form(work)?.repos.first?.nameWithOwner == "l2/calendar"
            }
            work.send(AddProjectAction.setRepoOwner("team"))
            try await a35Until("the explicit owner's repository") {
                form(work)?.repos.first?.nameWithOwner == "l2/teamcalendar"
            }
            work.send(AddProjectAction.selectRepo("l2/teamcalendar"))
            let request = try #require(form(work)?.request)
            work.send(AddProjectAction.confirm(request))
            work.send(AddProjectAction.confirm(request))
            try await a35Until("one confirmed clone") { form(work)?.added?.projectID == "calendar" }
            #expect(calls.value == ["folder", "l2/", "l2/team", "clone o2 l2/teamcalendar"])
        }
    }

    @Test(arguments: ["project", "origin", "owner", "epoch", "visit", "source", "account", "disconnect", "assignment"])
    func a4637_oldSelectionCannotRequestAnotherListingOrClone(_ change: String) async throws {
        try await visit(signedIn: true) { app, model, work in
            work.send(AddProjectAction.selectRepo("l2/calendar"))
            let request = try #require(form(work)?.request)
            let original = calls.value
            let host = try #require(app.hosts[id.hostID])
            let project = try #require(host.work.projects.firstIndex { $0.projectID == id.projectID })
            let owner = try #require(host.work.organizations.firstIndex { $0.organizationID == "o2" })
            let login = try #require(host.work.gitLogins.firstIndex { $0.gitLoginID == "l2" })
            switch change {
            case "project": app.hosts[id.hostID]?.work.projects[project].createdMs += 1
            case "origin": app.hosts[id.hostID]?.work.projects[project].originURL = "https://example.com/other.git"
            case "owner": app.hosts[id.hostID]?.work.organizations[owner].createdMs += 1
            case "epoch": app.hosts[id.hostID]?.state.epoch = 2
            case "visit": model.titleProject = nil; model.titleProject = id
            case "source": model.appRegistered()
            case "account": app.hosts[id.hostID]?.work.gitLogins[login].account = "different"
            case "disconnect": app.hosts[id.hostID]?.connectionState = .disconnected
            default: app.hosts[id.hostID]?.work.organizations[owner].gitLoginID = "l1"
            }
            work.send(AddProjectAction.confirm(request))
            work.send(AddProjectAction.setRepoOwner("elsewhere"))
            #expect(work.sheet == nil && calls.value == original)
        }
    }

    @Test func a4637_twoAutomaticRefreshesCannotRedirectTheFirstRequest() async throws {
        try await visit { app, _, work in
            app.hosts[id.hostID]?.work.gitLogins = [makeLogin("l2", "work", account: "two")]
            work.render()
            app.hosts[id.hostID]?.work.gitLogins = [makeLogin("l1", "personal", account: "one")]
            work.render()
            try await a35Until("stale automatic login dismissed") { work.sheet == nil }
            #expect(calls.value == ["folder"])
        }
    }

    @Test func a4637_lateOwnerListingDoesNotReplaceTheReviewedRows() async throws {
        try await visit(signedIn: true) { _, _, work in
            let original = work.hosts, calls = self.calls
            defer { work.hosts = original }
            work.hosts = {
                var hosts = original()
                if calls.value.contains("l2/external") {
                    hosts[0].work.organizations.removeAll { $0.organizationID == "o2" }
                }
                return hosts
            }
            work.send(AddProjectAction.setRepoOwner("external"))
            try await a35Until("the reply was refused") {
                guard let current = form(work) else { return false }
                return !current.reposLoading && current.repos.isEmpty && current.reposError != nil
            }
            #expect(calls.value.last == "l2/external")
        }
    }

    @Test func a4637_manualLoginAndOrganizationAreExplicitAndThenChecked() async throws {
        try await visit(signedIn: true) { app, _, work in
            work.send(AddProjectAction.setLogin("l1"))
            try await a35Until("the owner's manual choice") { form(work)?.repos.first?.nameWithOwner == "l1/calendar" }
            work.send(AddProjectAction.setOrganization("o1"))
            try #require(form(work)?.organizationID == "o1")
            let original = calls.value
            let host = try #require(app.hosts[id.hostID])
            let login = try #require(host.work.gitLogins.firstIndex { $0.gitLoginID == "l1" })
            app.hosts[id.hostID]?.work.gitLogins[login].account = "replaced"
            work.send(AddProjectAction.setRepoOwner("other"))
            #expect(work.sheet == nil && calls.value == original)
        }
    }

    @Test func a4637_createdLoginBelongsToOneTerminalAndOneForm() async throws {
        try await visit { app, _, work in
            work.send(AddProjectAction.logIn)
            work.send(AddProjectAction.logIn)
            try await a35Until("the fixture opened the new login") { terminals.value == ["new"] }
            try #require(work.sheet == nil && calls.value == ["folder", "login"])
            app.hosts[id.hostID]?.work.gitLogins.append(makeLogin("fresh", "GitHub", account: "studio"))
            work.render()
            try await a35Until("the new login was assigned and listed") {
                form(work)?.repos.first?.nameWithOwner == "fresh/calendar"
            }
            #expect(calls.value == ["folder", "login", "assign o2 fresh", "fresh/"])
        }
    }

    @Test func a4637_tryAgainRequiresTheSameFailedCloneAndUsesANewProgressID() async throws {
        let ids = Shared<[String]>([])
        try await visit(signedIn: true, retryIDs: ids) { _, _, work in
            work.send(AddProjectAction.selectRepo("l2/calendar"))
            let request = try #require(form(work)?.request)
            work.send(AddProjectAction.confirm(request))
            try await a35Until("the rejected clone shows Try again") {
                guard let clone = form(work)?.clone else { return false }
                return clone.ended && clone.failure == "Clone refused"
            }
            let failed = try #require(form(work)?.clone)
            let originalID = try #require(failed.commandID)
            #expect(ids.value == [originalID])
            #expect(form(work)?.request == nil)
            work.send(AddProjectAction.confirm(.clone(gitLoginID: "l2", repo: "l2/other", organizationID: "o2")))
            work.send(AddProjectAction.selectRepo(nil))
            work.send(AddProjectAction.confirm(failed.request))
            try #require(form(work)?.clone == failed)
            work.send(AddProjectAction.selectRepo("l2/calendar"))
            work.send(AddProjectAction.confirm(failed.request))
            let retryID = try #require(form(work)?.clone?.commandID)
            try #require(retryID != originalID && form(work)?.busy == true)
            work.send(AddProjectAction.confirm(failed.request))
            try await a35Until("the one retry succeeds") { form(work)?.added?.projectID == "calendar" }
            #expect(ids.value == [originalID, retryID])
            #expect(form(work)?.clone?.commandID == retryID)
        }
    }

    @Test func a4637_retiredConfirmationCannotLaunchAClone() async throws {
        try await visit(signedIn: true) { app, _, work in
            work.send(AddProjectAction.selectRepo("l2/calendar"))
            let request = try #require(form(work)?.request)
            let previous = calls.value
            work.send(AddProjectAction.confirm(request))
            app.hosts[id.hostID]?.state.epoch = nil
            try await a35Until("the confirmation retired before dispatch") { work.sheet == nil }
            #expect(calls.value == previous)
        }
    }

    @Test func a4637_folderChangesRetireTheEarlierRequestAndPreventOpeningOldContents() async throws {
        try await visit(signedIn: true) { _, _, work in
            let original = calls.value
            work.send(AddProjectAction.setMode(.open))
            let request = try #require(form(work)?.request)
            work.send(AddProjectAction.listFolder(token: "-old"))
            work.send(AddProjectAction.listFolder(token: "-current"))
            work.send(AddProjectAction.confirm(request))
            try #require(form(work)?.busy == false)
            try await a35Until("the latest folder only") {
                form(work)?.picker.folderToken == "-current" && form(work)?.picker.loading == false
            }
            #expect(calls.value == original + ["folder-current"])
        }
    }

    @Test func a4637_oldCallbacksCannotChangeOrDismissAReusedSheet() async throws {
        try await visit(signedIn: true) { _, model, work in
            let owner = try #require(model.owner)
            let opened = owner.root.subviews.compactMap { $0 as? SheetOverlay }.first
            let overlay = try #require(opened)
            let view = try #require(overlay.content as? AddProjectSheet)
            let oldAction = try #require(view.onAction)
            let oldCancel = try #require(overlay.onCancel)
            let hosts = work.hosts, connected = work.isConnected
            defer { work.hosts = hosts; work.isConnected = connected }
            let other = HostChip(id: "second", name: "Second", shortName: "two", colorHex: "#5b8def")
            work.hosts = { hosts() + [WorkHost(chip: other, work: WorkState())] }
            work.isConnected = { $0 == other.id || connected($0) }
            work.send(AddProjectAction.cancel)
            work.send(WorkspaceListAction.addProject)
            let replacement = owner.root.subviews.compactMap { $0 as? SheetOverlay }.first
            let fresh = try #require(replacement)
            let reused = try #require(fresh.content as? AddProjectSheet)
            let beforeSwitch = try #require(reused.onAction)
            let cancelBeforeSwitch = try #require(fresh.onCancel)
            work.send(AddProjectAction.setMachine(other.id))
            try #require(form(work)?.machineID == other.id)
            oldAction(.setRepoOwner("old"))
            oldCancel()
            beforeSwitch(.setRepoOwner("previous"))
            cancelBeforeSwitch()
            #expect(form(work)?.repoOwner == "" && form(work)?.machineID == other.id)
            reused.onAction?(.setRepoFilter("current"))
            #expect(form(work)?.repoFilter == "current")
        }
    }

    @Test(arguments: ["covered", "replaced"])
    func a4637_resumedFormMustStillBeVisible(_ change: String) async throws {
        try await visit(terminal: true) { app, model, work in
            work.send(AddProjectAction.logIn)
            let host = try #require(app.hosts[id.hostID])
            let login = try #require(host.work.gitLogins.firstIndex { $0.gitLoginID == "l1" })
            app.hosts[id.hostID]?.work.gitLogins[login] = makeLogin("l1", "personal", account: "one")
            work.render()
            try await a35Until("the resumed login's repository") {
                form(work)?.repos.first?.nameWithOwner == "l1/calendar"
            }
            work.send(AddProjectAction.selectRepo("l1/calendar"))
            let request = try #require(form(work)?.request)
            let owner = try #require(model.owner)
            let resumed = owner.root.subviews.compactMap { $0 as? SheetOverlay }.first
            let overlay = try #require(resumed)
            let cover = NSView(frame: owner.root.bounds)
            if change == "replaced" { overlay.removeFromSuperview() }
            owner.root.addSubview(cover)
            defer { cover.removeFromSuperview() }
            work.send(AddProjectAction.confirm(request))
            #expect(work.sheet == nil)
            #expect(calls.value == ["folder", "assign o2 l1", "l1/"])
        }
    }

    @Test(arguments: ["success", "owner", "assignment", "unpaired", "login", "machine"])
    func a4637_terminalHandoffOnlyAssignsAndListsForTheReviewedOwner(_ condition: String) async throws {
        try await visit(terminal: true) { app, _, work in
            work.send(AddProjectAction.logIn)
            try #require(terminals.value == ["existing"] && work.sheet == nil)
            let host = try #require(app.hosts[id.hostID])
            let owner = try #require(host.work.organizations.firstIndex { $0.organizationID == "o2" })
            let login = try #require(host.work.gitLogins.firstIndex { $0.gitLoginID == "l1" })
            var changed = host
            changed.work.gitLogins[login] = makeLogin("l1", "personal", account: "one")
            switch condition {
            case "owner": changed.work.organizations[owner].createdMs += 1
            case "assignment": changed.work.organizations[owner].gitLoginID = "other"
            case "unpaired": changed.welcomeHostID = "replacement"
            case "login": changed.work.gitLogins[login].name = "different"
            default: break
            }
            let refused = Shared(false)
            work.notice = { _ in refused.change { $0 = true } }
            let hosts = work.hosts
            defer { work.hosts = hosts }
            if condition == "machine" {
                let other = HostChip(id: "second", name: "Second", shortName: "two", colorHex: "#5b8def")
                work.hosts = { hosts() + [WorkHost(chip: other, work: WorkState())] }
                work.selectHost(other.id)
                try #require(work.currentHostID == other.id)
            }
            app.hosts[id.hostID] = changed
            work.render()
            work.render()
            if condition == "success" {
                try await a35Until("the terminal login was assigned and listed") {
                    form(work)?.repos.first?.nameWithOwner == "l1/calendar"
                }
                #expect(calls.value == ["folder", "assign o2 l1", "l1/"])
                app.hosts[id.hostID]?.work.organizations[owner].gitLoginID = "l1"
                work.send(AddProjectAction.selectRepo("l1/calendar"))
                #expect(form(work)?.request != nil)
            } else {
                try await a35Until("the retired terminal reported its changed destination") { refused.value }
                #expect(work.sheet == nil && calls.value == ["folder"])
            }
        }
    }
}

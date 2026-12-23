import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4583HomeProjectOrganizationTests {
    private func withProject(
        _ layout: PageLayout, alternate: Bool,
        _ test: @MainActor (AppModel, DashboardModel, ProjectSettingsRef, HomeProjectOrganization) async throws -> Void
    ) async throws {
        let owner = BastionID.make()
        let id = BastionID.make()
        let snapshot = BNHostSnapshot.with {
            $0.organizations = [
                .with { $0.organizationID = owner; $0.createdMs = 1; $0.name = "Alpine" },
                .with { $0.organizationID = BastionID.make(); $0.createdMs = 2; $0.name = "Valley" }
            ]
            $0.projects = [.with {
                $0.projectID = id; $0.organizationID = owner; $0.kind = .git; $0.createdMs = 3
                $0.name = "Trails"; $0.settings.baseBranch = "main"
            }]
        }
        let commands = Shared<[BNCommand]>([])
        let record: @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? = { request in
            commands.change { $0.append(request) }
            return nil
        }
        try await withFixApp(snapshot: snapshot, answer: record) { app, dock in
            let mac = A3997Fixture(kind: "studio")
            await mac.wire.set(answer: record)
            app.dialer = { _ in mac }
            var other = try #require(app.hosts["rec-box"]?.record)
            other.id = "studio"; other.name = "Studio"; other.firstHostID = mac.hostID
            try await app.addHost(other)
            try await a35Until("two paired Macs") {
                app.hosts["studio"]?.state.epoch != nil && LiveMachineTarget.resolve("studio", in: app) != nil &&
                    app.hosts["rec-box"]?.work.projects.first?.projectID == id
            }
            // Same project and organization IDs on both Macs. The current sidebar stays on Box.
            app.hosts["studio"]?.work.organizations = snapshot.organizations
            app.hosts["studio"]?.work.projects = snapshot.projects
            app.work.selectHost("rec-box")
            let ref = ProjectSettingsRef(hostID: alternate ? "studio" : "rec-box", projectID: id)
            let prior = ProjectSettingsRef(hostID: alternate ? "rec-box" : "studio", projectID: id)
            ProjectsSource.of(app).choose(prior)
            let board = try #require(dock.controller.dashboard)
            let model = board.model
            model.registeredApp = { [weak app] in app }
            model.layout = { layout }
            NeedsYouWork.register(NeedsYouWork(model: model, source: .app(app)), for: model)
            dock.controller.window?.setContentSize(NSSize(width: layout == .classic ? 1100 : 900, height: 1300))
            board.open(page: .overview)
            model.titleProject = AgentsProject.ID(hostID: ref.hostID, projectID: id)
            model.noteNeedsYouWindow(visible: true)
            model.refresh()
            try await a35Until("the project visit") {
                board.view.layoutSubtreeIfNeeded()
                return DashboardPageKeys(model).canPress
            }
            let action = try #require(self.action(app, model, ref))
            #expect(app.work.settingsProject == prior)
            try await test(app, model, ref, action)
            #expect(app.work.currentHostID == "rec-box" && app.work.sheet == nil)
            #expect(dock.controller.window?.isVisible == false)
            for command in commands.value {
                switch command.body {
                case .listFolder, .listRepos, .openProject, .updateProject, .updateOrganization, .cloneProject,
                     .removeProject, .createWorkspace, .createProject, .createOrganization, .readProjectPrompt, .setProjectPrompt:
                    Issue.record("Changing the Settings selection must not send any project command")
                default: break
                }
            }
        }
    }

    private func action(_ app: AppModel, _ model: DashboardModel, _ ref: ProjectSettingsRef) -> HomeProjectOrganization? {
        let items = HomeProjectSummary.make(hosts: app.work.hosts(), machines: [], rows: [])
        guard let item = items.first(where: { $0.id.hostID == ref.hostID && $0.id.projectID == ref.projectID }),
              let choice = app.work.homeProject(item.project, in: model) else { return nil }
        return HomeProjectOrganization(item, choice: choice, in: model)
    }

    private func offersOrganization(_ view: NSView) -> Bool {
        view.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [view]
        var seen = [ObjectIdentifier: AnyObject]()
        while let node = stack.popLast() {
            guard seen.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { continue }
            if node.accessibilityIdentifier?() == "home.projects.organization" ||
                node.accessibilityLabel?() == "Change organization…" { return node.isAccessibilityEnabled?() == true }
            stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return false
    }

    @Test(arguments: [PageLayout.classic, .notion])
    func a4583_revealTheExactOrganizationRow(_ layout: PageLayout) async throws {
        let application: NSObject = NSApplication.shared
        let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let prior = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = application.perform(set, with: NSNumber(value: true), with: field)
        defer { _ = application.perform(set, with: NSNumber(value: prior), with: field) }
        for alternate in [false, true] {
            try await withProject(layout, alternate: alternate) { app, model, ref, action in
                let view = try #require(model.owner?.dashboard?.view)
                try await a35Until("Home offers Change organization") { self.offersOrganization(view) }
                let settings = try A927Window(source: nil, app: app)
                defer { settings.finish() }
                action.open(show: { page, row in
                    #expect(page == .projects && app.work.settingsProject == ref)
                    settings.model.show(page: page, row: row)
                }, selected: { true })
                #expect(settings.model.flash == ProjectSettingsID.organization)
                settings.layout()
                let menu = try a927Menu(settings.root, ProjectSettingsID.organization)
                #expect(menu.items.map(\.title) == ["Alpine", "Valley"])
                #expect(menu.items.map(\.state) == [.on, .off])
                #expect(settings.controller.window?.isVisible == false)
            }
        }
    }

    @Test func a4583_onlyCurrentPairingAndUnambiguousGitAlternatives() async throws {
        try await withProject(.notion, alternate: true) { app, model, ref, action in
            let original = try #require(app.hosts[ref.hostID])
            let prior = app.work.settingsProject
            @MainActor func reject(_ change: (inout AppModel.Host) -> Void, fresh: Bool = false) {
                var edited = original
                change(&edited)
                app.hosts[ref.hostID] = edited
                action.open(show: { _, _ in Issue.record("Obsolete organization choice") }, selected: { true })
                if fresh { #expect(self.action(app, model, ref) == nil) }
                app.hosts[ref.hostID] = original
            }
            reject({ $0.connectionState = .disconnected }, fresh: true)
            reject({ $0.record.deviceID = BastionID.make() })
            reject({ $0.work.projects[0].createdMs += 1 })
            reject({ $0.work.projects[0].kind = .folder }, fresh: true)
            reject({ $0.work.projects[0].chief = true }, fresh: true)
            reject({ $0.work.organizations[1].createdMs += 1 })
            reject({ $0.work.organizations.removeLast() }, fresh: true)
            reject({ $0.work.organizations.append(original.work.organizations[1]) }, fresh: true)
            reject({ $0.work.organizations[1].name = "Alpine" }, fresh: true)
            action.open(show: { _, _ in Issue.record("Hidden selection") }, selected: { false })
            model.leaveProjects()
            model.titleProject = AgentsProject.ID(hostID: ref.hostID, projectID: ref.projectID)
            action.open(show: { _, _ in Issue.record("Retired visit") }, selected: { true })
            #expect(app.work.settingsProject == prior)
        }
    }

    @Test func a4583_preserveAnUnfinishedSettingsEdit() async throws {
        try await withProject(.classic, alternate: true) { app, _, _, action in
            let prior = app.work.settingsProject
            let settings = try A927Window(source: nil, app: app)
            defer { settings.finish() }
            var warned = false
            app.work.notice = { _ in warned = true }
            try a927Typing(settings, .baseBranch, "develop")
            try await a35Until("unfinished base branch") { ProjectsSource.of(app).hasPendingEdits }
            action.open(show: { _, _ in Issue.record("Discarded a draft") }, selected: { true })
            #expect(warned && app.work.settingsProject == prior && ProjectsSource.of(app).hasPendingEdits)
            try a927Typing(settings, .baseBranch, "main")
            try await a35Until("restored draft") { !ProjectsSource.of(app).hasPendingEdits }
        }
    }
}

import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4508PaletteProjectTests {
    private let host = "rec-box"
    private let project = BastionID.make()
    private let other = BastionID.make()
    private let workspace = BastionID.make()
    private var selected: ProjectSettingsRef { .init(hostID: host, projectID: project) }
    private var remembered: ProjectSettingsRef { .init(hostID: host, projectID: other) }

    private func visit(_ check: @MainActor (AppModel, PaletteController, A927Window) async throws -> Void) async throws {
        let organization = BastionID.make()
        let snapshot = BNHostSnapshot.with { state in
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio"; $0.createdMs = 1 }]
            state.projects = [project, other].map { id in
                .with {
                    $0.projectID = id; $0.organizationID = organization; $0.name = "Alpine"; $0.kind = .git; $0.createdMs = 2
                    $0.settings.baseBranch = id == project ? "main" : "develop"
                    $0.settings.setupCommand = "sample setup"
                }
            }
            state.workspaces = [.with {
                $0.workspaceID = workspace; $0.projectID = project; $0.state = .ready; $0.createdMs = 3
                $0.name = "Summit"; $0.branch = "feature"
            }]
        }
        try await withFixApp(snapshot: snapshot, answer: { command in
            switch command.body {
            case .updateProject, .readProjectPrompt, .setProjectPrompt, .runWorkspaceCommand, .openTerminal:
                Issue.record("Opening project settings must not edit the project, load instructions or run anything.")
            default: break
            }
            return nil
        }) { app, dock in
            try await a35Until("paired project") { ProjectPreferenceScope(selected, app: app) != nil }
            let owner = dock.controller
            let board = try #require(owner.dashboard)
            board.model.registeredApp = { [weak app] in app }
            app.work.show(workspaceID: workspace, onHost: host)
            owner.home.leave()
            dock.rootView.layoutSubtreeIfNeeded()
            ProjectsSource.of(app).choose(remembered)
            let window = try A927Window(source: nil, app: app)
            let bar = owner.palette
            defer { bar.close(); window.finish() }
            bar.pageModel = SettingsModel(style: bar.style, groups: [[.projects]])
            bar.pageModel?.app = app
            bar.openSettingsPage = { page, row in window.model.show(page: page, row: row) }
            try #require(app.work.settingsProject == remembered)
            try checkNoVisibleWindows(owner, window)
            try await check(app, bar, window)
            try checkNoVisibleWindows(owner, window)
        }
    }

    private func checkNoVisibleWindows(_ owner: DockWindowController, _ window: A927Window) throws {
        try #require(owner.window?.isVisible == false && window.controller.window?.isVisible == false)
    }

    private func baseBranch(_ bar: PaletteController) throws -> PaletteItem {
        bar.open(">Project: Base branch", animated: false)
        let row = try #require(bar.items.first)
        try #require(row.key == "set:\(ProjectsRow.baseBranch.id)")
        return row
    }

    @Test func a4508_returnAndGearFlashTheSelectedProjectDespiteIdenticalNames() async throws {
        try await visit { app, bar, window in
            let previous = bar.recentCommands
            let row = try baseBranch(bar)
            #expect(row.detail == "Alpine · Box" && row.aside == nil)
            #expect(app.work.settingsProject == remembered && window.model.flash == nil)
            bar.runSelected()
            #expect(!bar.isOpen && app.work.settingsProject == selected)
            #expect(window.model.page == .projects && window.model.flash == ProjectsRow.baseBranch.id)
            window.layout()
            #expect(try a927Field(window.root, .baseBranch).stringValue == "main")

            ProjectsSource.of(app).choose(remembered)
            window.layout()
            bar.open(">Project: Setup command", animated: false)
            let setup = try #require(bar.items.first)
            #expect(setup.detail == "Alpine · Box" && setup.aside == nil)
            let gear = try #require(bar.card?.list.accessibilityChildren()?.first as? NSAccessibilityElement)
            try #require(gear.accessibilityRole() == .button && gear.accessibilityPerformPress())
            #expect(!bar.isOpen && window.model.flash == ProjectsRow.setupCommand.id && app.work.settingsProject == selected)
            #expect(!gear.accessibilityPerformPress() && bar.recentCommands == previous)
        }
    }

    @Test func a4508_retainedRowsCannotFollowChangedIdentitiesOrAnotherVisit() async throws {
        try await visit { app, bar, window in
            let original = try #require(app.hosts[host])
            let index = try #require(original.work.projects.firstIndex { $0.projectID == project })
            let row = try baseBranch(bar)
            let gear = try #require(bar.card?.list.accessibilityChildren()?.first as? NSAccessibilityElement)
            try #require(row.contentAvailable?() == true)
            for change: (inout AppModel.Host) -> Void in [
                { $0.work.workspaces[0].moveID = BastionID.make() },
                { $0.work.workspaces[0].movedToHostID = BastionID.make() },
                { $0.work.workspaces[0].createdMs += 1 },
                { $0.work.workspaces.append(original.work.workspaces[0]) },
                { $0.work.projects[index].createdMs += 1 },
                { $0.work.projects[index].chief = true },
                { $0.work.projects.append(original.work.projects[index]) },
                { $0.record.deviceID = BastionID.make() }, { $0.record.firstHostID = BastionID.make() },
                { $0.state.epoch = 2 }, { $0.connectionState = .disconnected }
            ] {
                var changed = original
                change(&changed)
                app.hosts[host] = changed
                #expect(row.contentAvailable?() == false && !gear.accessibilityPerformPress())
                row.run()
                row.gear?()
                #expect(bar.isOpen && window.model.flash == nil && app.work.settingsProject == remembered)
                app.hosts[host] = original
            }
            let panel = try #require(bar.owner?.workShell?.view.list as? WorkPanelView)
            let previous = panel.sidebar.selectedWorkspaceID
            panel.sidebar.selectedWorkspaceID = BastionID.make()
            panel.sidebar.selectedWorkspaceID = previous
            row.run()
            #expect(bar.isOpen && !gear.accessibilityPerformPress())
            bar.close()
            _ = try baseBranch(bar)
            row.gear?()
            #expect(bar.isOpen && window.model.flash == nil && app.work.settingsProject == remembered)
        }
    }

    @Test func a4508_dirtyFieldsAndRunDraftStayWithTheirOriginalProject() async throws {
        try await visit { app, bar, window in
            let source = ProjectsSource.of(app)
            try a927Typing(window, .baseBranch, "release")
            try await a35Until("edited project field") { source.hasPendingEdits }
            let row = try baseBranch(bar)
            row.run()
            #expect(bar.isOpen && app.work.settingsProject == remembered && window.model.flash == nil)
            try a927Typing(window, .baseBranch, "develop")
            try await a35Until("restored project field") { !source.hasPendingEdits }

            let root = try window.root
            let field = try #require(find(root, "project.run.command") as? NSTextField)
            try #require(field.window?.makeFirstResponder(field) == true)
            let editor = try #require(field.currentEditor() as? NSTextView)
            editor.string = "sample run"
            editor.didChangeText()
            try await a35Until("unfinished Run draft") { source.hasPendingEdits }
            row.gear?()
            #expect(bar.isOpen && app.work.settingsProject == remembered && window.model.flash == nil)
            #expect(editor.string == "sample run")
            editor.string = ""
            editor.didChangeText()
            try await a35Until("restored Run draft") { !source.hasPendingEdits }
            bar.runSelected()
            #expect(!bar.isOpen && app.work.settingsProject == selected)
        }
    }

    @Test func a4508_ordinarySettingsKeepThePickerAndSensitiveLabelsStayOutOfTheBar() async throws {
        try await visit { app, bar, window in
            app.hosts[host]?.record.name = "/private/machine"
            let row = try baseBranch(bar)
            #expect(row.detail == nil && row.aside == nil)
            bar.setText(">Theme: Line under tabs")
            row.run()
            #expect(bar.isOpen && window.model.flash == nil)
            let theme = try #require(bar.items.first)
            theme.gear?()
            #expect(!bar.isOpen && window.model.page == .theme && app.work.settingsProject == remembered)
        }
    }
}

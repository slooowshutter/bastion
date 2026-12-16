import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4655PalettePreviewPathTests {
    private let host = "rec-box"
    private let project = BastionID.make()
    private let other = BastionID.make()
    private let workspace = BastionID.make()
    private var selected: ProjectSettingsRef { .init(hostID: host, projectID: project) }
    private var remembered: ProjectSettingsRef { .init(hostID: host, projectID: other) }
    private let key = "set:project.preview"

    private func visit(_ check: @MainActor (AppModel, PaletteController, A927Window, ProjectPreferenceScope, UserDefaults) async throws -> Void) async throws {
        let org = BastionID.make()
        let snapshot = BNHostSnapshot.with { state in
            state.organizations = [.with { $0.organizationID = org; $0.name = "Studio"; $0.createdMs = 1 }]
            state.projects = [project, other].map { id in
                .with {
                    $0.projectID = id; $0.name = "Summit"; $0.kind = .git; $0.createdMs = 2
                    $0.organizationID = org; $0.settings.baseBranch = "main"
                }
            }
            state.workspaces = [.with {
                $0.workspaceID = workspace; $0.projectID = project; $0.createdMs = 3
                $0.name = "Peak"; $0.branch = "feature"; $0.state = .ready
            }]
        }
        try await withFixApp(snapshot: snapshot, answer: { command in
            switch command.body {
            case .updateProject, .openTerminal, .runWorkspaceCommand, .listModels:
                Issue.record("A local preview path must not change the host, run a command or load models")
            default: break
            }
            return nil
        }) { app, dock in
            try await a35Until("paired project") { ProjectPreferenceScope(selected, app: app) != nil }
            let owner = dock.controller
            let board = try #require(owner.dashboard)
            board.model.registeredApp = { [weak app] in app }
            app.review.openURL = { _ in Issue.record("Editing the path must not open it") }
            app.work.show(workspaceID: workspace, onHost: host)
            owner.home.leave()
            dock.rootView.layoutSubtreeIfNeeded()
            ProjectsSource.of(app).choose(remembered)
            let window = try A927Window(source: nil, app: app)
            let bar = owner.palette
            defer { bar.close(); window.finish() }
            bar.pageModel = SettingsModel(style: bar.style, groups: [[.projects]])
            bar.pageModel?.app = app
            bar.announceConfirmation = { _, _ in }
            bar.openSettingsPage = { page, row in window.model.show(page: page, row: row) }
            let defaults = try #require(app.chat.defaults)
            let scope = try #require(ProjectPreferenceScope(selected, app: app))
            scope.savePreview("/start", in: defaults)
            try await check(app, bar, window, scope, defaults)
            #expect(owner.window?.isVisible == false && window.controller.window?.isVisible == false)
        }
    }

    private func command(_ bar: PaletteController) throws -> PaletteItem {
        bar.open(">project change preview path", animated: false)
        let row = try #require(bar.items.first)
        try #require(row.key == key && row.label == "Project: Change preview path…")
        return row
    }

    private func edit(_ bar: PaletteController) throws -> NSTextView {
        let row = try command(bar)
        #expect(row.detail == "Summit · Box" && row.aside == nil)
        bar.runSelected()
        let field = try #require(bar.card?.field)
        try #require(!bar.step.isRoot && bar.items.isEmpty)
        #expect(field.accessibilityLabel() == "Project: Preview path")
        #expect(field.accessibilityHelp()?.contains("Escape cancels") == true)
        return try #require(field.currentEditor() as? NSTextView)
    }

    private func type(_ value: String, in editor: NSTextView) {
        editor.string = value
        editor.didChangeText()
    }

    @Test func a4655_escapeSaveAndClearUseOnlyTheProjectInFront() async throws {
        try await visit { app, bar, _, scope, defaults in
            let previous = bar.recentCommands
            let old = try edit(bar)
            let field = try #require(bar.card?.field)
            #expect(old.string == "/start")
            type("/draft", in: old)
            #expect(bar.text == "/draft" && scope.previewPath(in: defaults) == "/start")
            old.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
            #expect(!bar.isOpen && bar.recentCommands == previous && scope.previewPath(in: defaults) == "/start")

            let editor = try edit(bar)
            let value = "/café/next page"
            type(value, in: editor)
            let save = #selector(NSResponder.insertNewline(_:))
            #expect(!bar.control(field, textView: old, doCommandBy: save))
            #expect(bar.isOpen && scope.previewPath(in: defaults) == "/start")
            var confirmations = [String]()
            bar.announceConfirmation = { message, _ in confirmations.append(message) }
            editor.doCommand(by: save)
            bar.runSelected()
            #expect(!bar.isOpen && confirmations.count == 1 && confirmations.first?.contains(value) == false)
            #expect(bar.recentCommands.first == key && app.work.settingsProject == remembered)
            #expect(ProjectPreferenceScope(selected, app: app)?.previewPath(in: defaults) == value)
            #expect(ProjectPreferenceScope(remembered, app: app)?.previewPath(in: defaults) == "/")
            let clear = try edit(bar)
            #expect(clear.string == value)
            type("", in: clear)
            clear.doCommand(by: save)
            #expect(!bar.isOpen && confirmations.count == 2 && scope.previewPath(in: defaults) == "/")
        }
    }

    @Test func a4655_invalidTextStaysEditableAndBackspaceLeavesWithoutSaving() async throws {
        try await visit { _, bar, _, scope, defaults in
            let previous = bar.recentCommands
            let editor = try edit(bar)
            for invalid in ["relative", "https://example.org", "//host", "/a/..", "/a?x", "/a#b", "/a/%2e", "/.env"] {
                type(invalid, in: editor)
                editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
                #expect(bar.isOpen && !bar.step.isRoot && bar.text == invalid)
                #expect(bar.shownToast?.contains(invalid) == false && bar.ideaQuery == nil)
                #expect(scope.previewPath(in: defaults) == "/start")
            }
            type("", in: editor)
            editor.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
            #expect(bar.step.isRoot && bar.text == ">" && bar.recentCommands == previous)
            #expect(scope.previewPath(in: defaults) == "/start")
        }
    }

    @Test func a4655_replacementsAndAnOldWorkspaceVisitCannotSave() async throws {
        try await visit { app, bar, _, scope, defaults in
            let original = try #require(app.hosts[host])
            let index = try #require(original.work.projects.firstIndex { $0.projectID == project })
            for change: (inout AppModel.Host) -> Void in [
                { $0.record.deviceID = BastionID.make() }, { $0.state.epoch = nil },
                { $0.work.workspaces[0].createdMs += 1 }, { $0.work.projects[index].createdMs += 1 },
                { $0.work.organizations[0].createdMs += 1 }, { $0.connectionState = .disconnected }
            ] {
                let editor = try edit(bar)
                type("/changed", in: editor)
                var changed = original
                change(&changed)
                app.hosts[host] = changed
                bar.runSelected()
                #expect(bar.isOpen && scope.previewPath(in: defaults) == "/start")
                app.hosts[host] = original
            }
            let panel = try #require(bar.owner?.workShell?.view.list as? WorkPanelView)
            let previous = panel.sidebar.selectedWorkspaceID
            let editor = try edit(bar)
            type("/changed", in: editor)
            panel.sidebar.selectedWorkspaceID = BastionID.make()
            panel.sidebar.selectedWorkspaceID = previous
            bar.runSelected()
            #expect(bar.isOpen && scope.previewPath(in: defaults) == "/start")
            app.hosts[host]?.connectionState = .disconnected
            bar.open(">preview path", animated: false)
            #expect(!bar.items.contains { $0.key == key })
            app.hosts[host] = original
        }
    }

    @Test func a4655_changedBytesInvalidateBothTheResultAndTheEditor() async throws {
        try await visit { _, bar, _, scope, defaults in
            let stale = try command(bar)
            let original = "/\u{00C5}"
            let replacement = "/\u{212B}"
            scope.savePreview(original, in: defaults)
            stale.run()
            #expect(bar.step.isRoot && stale.contentAvailable?() == false)
            let editor = try edit(bar)
            try #require(bar.text.utf8.elementsEqual(original.utf8))
            type("/changed", in: editor)
            scope.savePreview(replacement, in: defaults)
            let stored = try #require(scope.previewPath(in: defaults))
            try #require(stored == original && !stored.utf8.elementsEqual(original.utf8))
            bar.runSelected()
            #expect(bar.isOpen && scope.previewPath(in: defaults)?.utf8.elementsEqual(stored.utf8) == true)
        }
    }

    @Test func a4655_pendingSettingsDraftBlocksEditsAndGearStillTargetsSelectedProject() async throws {
        try await visit { app, bar, window, scope, defaults in
            let source = ProjectsSource.of(app)
            let editor = try edit(bar)
            type("/changed", in: editor)
            try a927Typing(window, .baseBranch, "release")
            try await a35Until("dirty project settings") { source.hasPendingEdits }
            bar.runSelected()
            #expect(bar.isOpen && app.work.settingsProject == remembered && scope.previewPath(in: defaults) == "/start")
            bar.open(">preview path", animated: false)
            #expect(!bar.items.contains { $0.key == key })
            try a927Typing(window, .baseBranch, "main")
            try await a35Until("restored settings draft") { !source.hasPendingEdits }
            let old = try command(bar)
            let gear = try #require(bar.card?.list.accessibilityChildren()?.first as? NSAccessibilityElement)
            try #require(gear.accessibilityRole() == .button && gear.accessibilityPerformPress())
            #expect(!bar.isOpen && window.model.flash == "project.preview" && app.work.settingsProject == selected)
            bar.open(">project base branch", animated: false)
            old.run()
            old.gear?()
            #expect(bar.isOpen && bar.step.isRoot && !gear.accessibilityPerformPress())
            #expect(bar.items.first?.key == "set:\(ProjectsRow.baseBranch.id)")
        }
    }
}

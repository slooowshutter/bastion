import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4555DockProjectFieldsTests {
    private func withPanel(
        _ test: @MainActor (AppModel, DockProjectSettings, A927Window, ProjectSettingsRef, NSWindow) async throws -> Void
    ) async throws {
        try await a4530App { app, peer, setting, _ in
            let ref = setting.scope.ref
            var state = try #require(app.hosts[ref.hostID])
            state.work.projects[0].folderName = "alpine-client"
            var other = state.work.projects[0]
            other.projectID = BastionID.make()
            other.settings.baseBranch = "develop"
            state.work.projects.append(other)
            app.hosts[ref.hostID] = state
            let remembered = ProjectSettingsRef(hostID: ref.hostID, projectID: other.projectID)
            ProjectsSource.of(app).choose(remembered)
            let settings = try A927Window(source: nil, app: app)
            defer { settings.finish() }
            let panel = DockProjectSettings()
            panel.registeredApp = { [weak app] in app }
            panel.openField = { id in
                #expect(app.work.settingsProject == ref)
                settings.model.show(page: .projects, row: id)
            }
            let application: NSObject = NSApplication.shared
            let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
            let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
            let old = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
            _ = application.perform(set, with: NSNumber(value: true), with: key)
            defer { _ = application.perform(set, with: NSNumber(value: old), with: key) }
            let window = host(panel.view, size: NSSize(width: 338, height: 710))
            defer { window.close() }
            panel.refresh(work: app.work, chat: app.chat, style: settings.style)
            try await a35Until("project settings header") { node(panel.view, "dock.project.folder") != nil }
            #expect(app.work.settingsProject == remembered && settings.model.flash == nil)
            try await test(app, panel, settings, ref, window)
            #expect(!window.isVisible && settings.controller.window?.isVisible == false)
            for command in await peer.commands {
                switch command.body {
                case .updateProject, .runWorkspaceCommand, .checkWorkspaceCommand, .readProjectPrompt, .setProjectPrompt, .listModels:
                    Issue.record("The dock must not execute, fetch or save a setting")
                default: break
                }
            }
        }
    }

    private func node(_ root: NSView, _ id: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var pending = [root as AnyObject]
        var seen = Set<ObjectIdentifier>()
        while let item = pending.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == id { return item }
            pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    private func field(_ panel: DockProjectSettings, _ name: String) -> AnyObject? {
        node(panel.view, "dock.project.field.project." + name)
    }

    @Test func a4555_scriptsAndNewChatsRevealTheSelectedProjectsSectionsOnlyOnClick() async throws {
        try await withPanel { app, panel, settings, ref, window in
            let prior = app.work.settingsProject
            for (section, names) in [(DockProjectSection.scripts, ["run", "check", "preview"]), (.agent, ["model", "effort", "prompt"])] {
                if section == .agent { window.setContentSize(NSSize(width: 764, height: 710)) }
                panel.choose(section)
                try await a35Until("project jump rows") { names.allSatisfy { field(panel, $0) != nil } }
                let picture = try Snapshotter.png(of: panel.view, size: panel.view.bounds.size, scale: 1)
                #expect(!picture.isEmpty && node(panel.view, "dock.project.folder") != nil)
                if section == .scripts { #expect(app.work.settingsProject == prior && settings.model.flash == nil) }
                for name in names {
                    let id = "project." + name
                    #expect(DockProjectLink(id[...]) == nil)
                    let control = try #require(field(panel, name))
                    try #require(control.accessibilityPerformPress?() == true)
                    #expect(app.work.settingsProject == ref && settings.model.flash == id)
                    #expect(SettingsRowFlash.washAlpha(of: id, flash: settings.model.flash) == SettingsMetrics.flashAlpha)
                    settings.layout()
                }
            }
            let root = try settings.root
            #expect(find(root, "project.run.command") != nil && find(root, "project.check.command") != nil)
            #expect(node(root, "project.preview.save") != nil)
            #expect(ProjectPromptSource(ref, in: settings.model) != nil && find(root, "project.prompt.load") != nil)
        }
    }

    @Test func a4555_unsavedDraftOrChangedDestinationCannotMoveThePicker() async throws {
        try await withPanel { app, panel, settings, ref, _ in
            let prior = app.work.settingsProject
            let source = ProjectsSource.of(app)
            panel.choose(.scripts)
            try await a35Until("the Check destination") { field(panel, "check") != nil }
            try a927Typing(settings, .baseBranch, "release")
            try await a35Until("an unfinished edit") { source.hasPendingEdits }
            let button = try #require(field(panel, "check"))
            _ = button.accessibilityPerformPress?()
            #expect(prior != ref && app.work.settingsProject == prior && settings.model.flash == nil)
            try a927Typing(settings, .baseBranch, "develop")
            try await a35Until("revert the edit") { !source.hasPendingEdits }

            panel.registeredApp = { nil }
            _ = button.accessibilityPerformPress?()
            panel.registeredApp = { [weak app] in app }
            app.hosts[ref.hostID]?.work.projects[0].originURL = "https://example.test/replaced.git"
            _ = button.accessibilityPerformPress?()
            #expect(app.work.settingsProject == prior && settings.model.flash == nil)
            app.hosts[ref.hostID]?.work.projects[0].kind = .folder
            panel.refresh(work: app.work, chat: app.chat, style: settings.style)
            try await a35Until("local folder without Git commands") {
                field(panel, "run") == nil && field(panel, "check") == nil && field(panel, "preview") != nil
            }
            let preview = try #require(field(panel, "preview"))
            panel.choose(.agent)
            _ = preview.accessibilityPerformPress?()
            #expect(app.work.settingsProject == prior && settings.model.flash == nil)
            app.hosts[ref.hostID]?.work.projects[0].settingsSource = .fileBroken
            panel.refresh(work: app.work, chat: app.chat, style: settings.style)
            try await a35Until("broken configuration") { field(panel, "model") == nil && field(panel, "prompt") == nil }
            #expect(app.work.settingsProject == prior && settings.model.flash == nil)
        }
    }
}

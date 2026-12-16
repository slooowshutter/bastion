import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4530_checkSettingsAreExplicitAndIndependentOfRun() async throws {
    try await a4530App { app, peer, check, defaults in
        let run = try #require(ProjectRunSetting(check.scope, app: app))
        run.save("example-run", in: defaults)
        let settings = try A927Window(source: nil, app: app)
        defer { settings.finish() }
        let root = try settings.root
        let field = try #require(find(root, "project.check.command") as? NSTextField)
        let save = try #require(find(root, "project.check.save") as? NSButton)
        let clear = try #require(find(root, "project.check.clear") as? NSButton)
        #expect(field.stringValue.isEmpty && !clear.isEnabled && !save.isEnabled)
        try #require(root.window?.makeFirstResponder(field) == true)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.string = "example-check"
        editor.didChangeText()
        try await a35Until("unsaved Check draft") { save.isEnabled && ProjectsSource.of(app).hasPendingEdits }
        #expect(check.saved(in: defaults) == nil)
        save.performClick(nil)
        try await a35Until("Check saved locally") { clear.isEnabled && !save.isEnabled && !ProjectsSource.of(app).hasPendingEdits }
        #expect(check.saved(in: defaults)?.command == "example-check")
        check.save("first\nsecond", in: defaults)
        #expect(check.saved(in: defaults)?.command == "example-check")
        clear.performClick(nil)
        try await a35Until("cleared Check") { !clear.isEnabled && check.saved(in: defaults) == nil }
        #expect(run.saved(in: defaults)?.command == "example-run")
        for command in await peer.commands {
            switch command.body {
            case .readBranchCommits, .checkWorkspaceCommand: Issue.record("Saving a command cannot run it")
            default: break
            }
        }
    }
}

@MainActor @Test func a4530_damagedOrUnverifiableSettingsDoNotBypassCheck() async throws {
    try await a4530App { app, peer, check, defaults in
        var refusals = 0
        app.review.notice = { _ in refusals += 1 }
        app.review.sendPrompt = { _, _ in Issue.record("An unverifiable Check must not send a prompt") }
        let ref = check.scope.ref
        let original = try #require(app.hosts[ref.hostID])
        check.save("example-check", in: defaults)
        for change: (inout AppModel.Host) -> Void in [
            { $0.record.deviceID = BastionID.make() }, { $0.work.projects[0].createdMs += 1 },
            { $0.work.organizations[0].createdMs += 1 }, { $0.work.projects[0].originURL += "/" }
        ] {
            var host = original
            change(&host)
            app.hosts[ref.hostID] = host
            let replacement = try #require(ProjectPreferenceScope(ref, app: app))
            let setting = try #require(ProjectRunSetting(replacement, app: app, check: true))
            #expect(setting.saved(in: defaults) == nil)
        }
        app.hosts[ref.hostID] = original
        app.hosts[ref.hostID]?.work.projects.append(original.work.projects[0])
        app.review.send(PullRequestBarAction.run(.createPullRequest))
        try await a35Until("unavailable project refused") { refusals == 1 }
        app.hosts[ref.hostID] = original
        defaults.set(["command": "incomplete"], forKey: check.key)
        app.review.send(PullRequestBarAction.run(.createPullRequest))
        try await a35Until("invalid Check refused") { refusals == 2 }
        let window = try A927Window(source: nil, app: app)
        defer { window.finish() }
        let root = try window.root
        let field = try #require(find(root, "project.check.command") as? NSTextField)
        let clear = try #require(find(root, "project.check.clear") as? NSButton)
        #expect(field.stringValue.isEmpty && clear.isEnabled)
        clear.performClick(nil)
        try await a35Until("invalid Check removed") { defaults.object(forKey: check.key) == nil }
        let commands = await peer.commands
        #expect(!commands.contains { if case .checkWorkspaceCommand = $0.body { true } else { false } })
    }
}

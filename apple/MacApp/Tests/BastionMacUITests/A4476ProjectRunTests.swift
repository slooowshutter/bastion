import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

// The in-memory host captures ordered commands. No shell or user process is started.
private struct A4476Mac: TransportDialer {
    let peer = A35Host()
    let welcome = BastionID.make()
    let snapshot: BNHostSnapshot

    func dial() async throws -> any Transport {
        Link(base: try await A962bDialer(host: peer).dial(), mac: self)
    }

    struct Link: Transport {
        let base: any Transport
        let mac: A4476Mac
        func send(_ frame: Data) async throws { try await base.send(frame) }
        func close() async { await base.close() }
        func receive() async throws -> Data? {
            guard let frame = try await base.receive() else { return nil }
            guard case .message(var message) = try FrameCodec.decodeFromHost(frame) else { return frame }
            switch message.body {
            case .welcome:
                message.welcome.protocol = Limits.protocolVersion
                message.welcome.hostID = mac.welcome
                message.welcome.features = ["terminals", "workspaces"]
            case .resumeReset:
                message.resumeReset.epoch = 1
                message.resumeReset.host.snapshot = mac.snapshot
            default: return frame
            }
            return try FrameCodec.encode(message)
        }
    }

    func requests() async -> [BNRunWorkspaceCommand] {
        await peer.commands.compactMap {
            guard case .runWorkspaceCommand(let request) = $0.body else { return nil }
            return request
        }
    }
}

@MainActor @Suite(.serialized)
struct A4476ProjectRunTests {
    private let host = "studio"
    private let project = BastionID.make()
    private let workspace = BastionID.make()
    private let other = BastionID.make()
    private let command = "sample  --port \"$BASTION_PORT\""
    private let review = "Review run…"

    private func withRun(_ test: @MainActor (AppModel, A4476Mac, ProjectRunSetting, UserDefaults) async throws -> Void) async throws {
        let org = BastionID.make()
        let mac = A4476Mac(snapshot: .with {
            $0.organizations = [.with { $0.organizationID = org; $0.name = "Studio"; $0.createdMs = 1 }]
            $0.projects = [.with {
                $0.projectID = project; $0.organizationID = org; $0.name = "Alpine"; $0.kind = .git; $0.createdMs = 2
                $0.originURL = "https://github.com/studio/alpine.git"; $0.settings.baseBranch = "main"
            }]
            $0.workspaces = [workspace, other].map { id in
                .with {
                    $0.workspaceID = id; $0.projectID = project; $0.state = .ready; $0.createdMs = 3
                    $0.name = id == workspace ? "Guide" : "Summit"
                    $0.branch = id == workspace ? "feature" : "another"
                    $0.portBase = id == workspace ? 5173 : 5193
                }
            }
        })
        try await withFixApp { app, dock in
            app.dialer = { _ in mac }
            var record = try #require(app.hosts["rec-box"]?.record)
            record.id = host
            record.name = "Studio Mac"
            record.firstHostID = mac.welcome
            try await app.addHost(record)
            let ref = ProjectSettingsRef(hostID: host, projectID: project)
            try await a35Until("paired project") { ProjectPreferenceScope(ref, app: app) != nil }
            let model = try #require(dock.controller.dashboard?.model)
            model.registeredApp = { [weak app] in app }
            app.work.show(workspaceID: workspace, onHost: host)
            app.work.send(ProjectSettingsAction.choose(hostID: host, projectID: project))
            dock.controller.home.leave()
            if !app.work.isListOpen { app.work.toggleList() }
            dock.window?.setContentSize(NSSize(width: 1060, height: 760))
            dock.rootView.layoutSubtreeIfNeeded()
            let scope = try #require(ProjectPreferenceScope(ref, app: app))
            let setting = try #require(ProjectRunSetting(scope, app: app))
            let defaults = try #require(app.chat.defaults)
            app.projectRun.confirm = { _ in Issue.record("Unexpected Run confirmation"); return false }
            try await test(app, mac, setting, defaults)
            for sent in await mac.peer.commands {
                switch sent.body {
                case .updateProject, .openTerminal: Issue.record("Run cannot edit shared settings or open a separate shell")
                default: break
                }
            }
        }
    }

    private func choose(_ menu: NSMenu?) throws {
        let menu = try #require(menu)
        let item = try #require(menu.item(withTitle: review))
        try #require(item.isEnabled)
        menu.performActionForItem(at: menu.index(of: item))
    }

    private var terminal: BNTerminalInfo {
        .with {
            $0.terminalID = BastionID.make(); $0.name = "Run"; $0.workspaceID = workspace
            $0.state = .running; $0.cols = 80; $0.rows = 24; $0.epoch = 1; $0.createdMs = 4
        }
    }

    @Test func a4476_localSaveClearAndOriginIsolationNeverStartAnything() async throws {
        try await withRun { app, mac, setting, defaults in
            #expect(app.work.rowMenu(workspace, host)?.item(withTitle: review) == nil)
            let window = try A927Window(source: nil, app: app)
            defer { window.finish() }
            let root = try window.root
            let field = try #require(find(root, "project.run.command") as? NSTextField)
            let save = try #require(find(root, "project.run.save") as? NSButton)
            let clear = try #require(find(root, "project.run.clear") as? NSButton)
            try #require(root.window?.makeFirstResponder(field) == true)
            let editor = try #require(field.currentEditor() as? NSTextView)
            editor.string = command
            editor.didChangeText()
            try await a35Until("valid draft") { save.isEnabled }
            #expect(setting.saved(in: defaults) == nil)
            save.performClick(nil)
            try await a35Until("saved local command") { clear.isEnabled && !save.isEnabled }
            #expect(setting.saved(in: defaults)?.command == command)
            #expect(app.work.rowMenu(workspace, host)?.item(withTitle: review) != nil)
            #expect(app.work.rowMenu(other, host)?.item(withTitle: review) == nil)
            let original = try #require(app.hosts[host])
            for change: (inout AppModel.Host) -> Void in [
                { $0.record.deviceID = BastionID.make() }, { $0.work.projects[0].createdMs += 1 },
                { $0.work.organizations[0].createdMs += 1 }, { $0.work.projects[0].originURL += "/" }
            ] {
                var changed = original
                change(&changed)
                app.hosts[host] = changed
                #expect(app.work.rowMenu(workspace, host)?.item(withTitle: review) == nil)
                app.hosts[host] = original
            }
            setting.save("first\nsecond", in: defaults)
            #expect(setting.saved(in: defaults)?.command == command)
            clear.performClick(nil)
            #expect(setting.saved(in: defaults) == nil)
            #expect(app.work.rowMenu(workspace, host)?.item(withTitle: review) == nil)
            #expect(await mac.requests().isEmpty)
        }
    }

    @Test func a4476_cancelAndReplacedCommandInvalidateReview() async throws {
        try await withRun { app, mac, setting, defaults in
            setting.save(command, in: defaults)
            var reviews = 0
            app.projectRun.confirm = { alert in
                reviews += 1
                let view = (alert.accessoryView as? NSScrollView)?.documentView as? NSTextView
                #expect(view?.string.utf8.elementsEqual(command.utf8) == true)
                #expect(view?.isEditable == false)
                #expect(alert.buttons.map(\.title) == ["Cancel", "Run"])
                #expect(alert.buttons.first?.keyEquivalent == "\r" && alert.buttons.last?.keyEquivalent == "")
                for value in ["Studio Mac", "Alpine", "feature", "5173"] { #expect(alert.informativeText.contains(value)) }
                if reviews == 1 { return false }
                setting.save("different", in: defaults)
                setting.save(command, in: defaults)
                return true
            }
            try choose(app.work.rowMenu(workspace, host))
            try await a35Until("cancel") { reviews == 1 }
            try choose(app.work.rowMenu(workspace, host))
            try await a35Until("replaced command stopped") { reviews == 2 && app.lastNotice?.contains("changed") == true }
            #expect(await mac.requests().isEmpty)
        }
    }

    @Test func a4476_exactlyOneLaunchAndOnlyItsListedTerminal() async throws {
        try await withRun { app, mac, setting, defaults in
            setting.save(command, in: defaults)
            let reply = terminal
            await mac.peer.set { if case .runWorkspaceCommand = $0.body { .terminal(reply) } else { nil } }
            await mac.peer.hold { if case .runWorkspaceCommand = $0.body { true } else { false } }
            app.projectRun.confirm = { _ in true }
            let menu = app.work.rowMenu(workspace, host)
            try choose(menu)
            try choose(menu)
            try await a35Until("one ordered request") { await mac.requests().count == 1 }
            #expect(app.work.rowMenu(workspace, host)?.item(withTitle: review) == nil)
            let request = try #require(await mac.requests().first)
            #expect(request.command.utf8.elementsEqual(command.utf8))
            #expect(request.target.workspaceID == workspace && request.target.projectID == project && request.port == 5173)
            #expect(request.originSha256 == WorkspaceRunRequest.originDigest(mac.snapshot.projects[0].originURL))
            await mac.peer.sendHost(.terminalUpserted(reply))
            try await a35Until("metadata before receipt") { app.hosts[host]?.state.terminals.first?.id == reply.terminalID }
            #expect(app.selectedTerminalID == nil)
            await mac.peer.release()
            try await a35Until("verified Run terminal") { app.selectedTerminalID == reply.terminalID }
            try choose(menu)
            #expect(app.work.selectedWorkspaceID == workspace)
            #expect(await mac.requests().count == 1)
        }
    }

    @Test func a4476_staleVisitAndSuccessNeverReplayOrSelect() async throws {
        try await withRun { app, mac, setting, defaults in
            setting.save(command, in: defaults)
            app.projectRun.confirm = { _ in true }
            let stale = app.work.rowMenu(workspace, host)
            app.work.show(workspaceID: other, onHost: host)
            app.work.show(workspaceID: workspace, onHost: host)
            try choose(stale)
            try await a35Until("stale visit refused") { app.lastNotice?.contains("changed") == true }
            #expect(await mac.requests().isEmpty)
            let reply = terminal
            await mac.peer.set { if case .runWorkspaceCommand = $0.body { .terminal(reply) } else { nil } }
            await mac.peer.hold { if case .runWorkspaceCommand = $0.body { true } else { false } }
            try choose(app.work.rowMenu(workspace, host))
            try await a35Until("held request") { await mac.requests().count == 1 }
            app.work.show(workspaceID: other, onHost: host)
            await mac.peer.release()
            try await a35Until("stale success") { app.lastNotice?.contains("Check Terminals") == true }
            await mac.peer.sendHost(.terminalUpserted(reply))
            try await a35Until("background terminal") { app.hosts[host]?.state.terminals.first?.id == reply.terminalID }
            #expect(app.work.selectedWorkspaceID == other && app.selectedTerminalID == nil)
            #expect(await mac.requests().count == 1)
        }
    }

    @Test func a4476_failedResponseAndUnlistedTerminalCanBeRetiredWithoutReplay() async throws {
        try await withRun { app, mac, setting, defaults in
            setting.save(command, in: defaults)
            app.projectRun.confirm = { _ in true }
            try choose(app.work.rowMenu(workspace, host))
            try await a35Until("unexpected reply refused") { app.lastNotice?.contains("Check Terminals") == true }
            let reply = terminal
            await mac.peer.set { if case .runWorkspaceCommand = $0.body { .terminal(reply) } else { nil } }
            try choose(app.work.rowMenu(workspace, host))
            let stop = "Stop waiting for Run terminal"
            try await a35Until("receipt before list") { app.work.rowMenu(workspace, host)?.item(withTitle: stop) != nil }
            let menu = try #require(app.work.rowMenu(workspace, host))
            let item = try #require(menu.item(withTitle: stop))
            menu.performActionForItem(at: menu.index(of: item))
            #expect(app.work.rowMenu(workspace, host)?.item(withTitle: review) != nil)
            await mac.peer.sendHost(.terminalUpserted(reply))
            try await a35Until("late terminal") { app.hosts[host]?.state.terminals.first?.id == reply.terminalID }
            #expect(await mac.requests().count == 2)
            #expect(app.work.selectedWorkspaceID == workspace && app.selectedTerminalID == nil)
        }
    }
}

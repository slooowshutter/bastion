import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4471ProjectPreviewTests {
    private let host = "rec-box"
    private let project = BastionID.make()
    private let workspace = BastionID.make()
    private let another = BastionID.make()
    private let opened = Shared<[URL]>([])

    private func withPreview(_ test: @MainActor (AppModel, ProjectPreferenceScope, UserDefaults) async throws -> Void) async throws {
        let org = BastionID.make()
        let snapshot = BNHostSnapshot.with {
            $0.organizations = [.with { $0.organizationID = org; $0.name = "Studio"; $0.createdMs = 1 }]
            $0.projects = [.with {
                $0.projectID = project; $0.organizationID = org; $0.name = "App"; $0.kind = .git; $0.createdMs = 2
            }]
            $0.workspaces = [workspace, another].map { id in
                .with {
                    $0.workspaceID = id; $0.projectID = project; $0.state = .ready; $0.createdMs = 3
                    $0.branch = id == workspace ? "feature" : "other"
                    $0.portBase = id == workspace ? 5173 : 5193
                }
            }
            $0.ports = [.with {
                $0.workspaceID = workspace
                $0.ports = [.with { $0.port = 5173; $0.address = "127.0.0.1"; $0.pid = 123 }]
                $0.sources = [.with { $0.port = 5173; $0.pid = 123; $0.tree = .terminal }]
            }]
        }
        try await withFixApp(snapshot: snapshot, answer: { command in
            switch command.body {
            case .updateProject, .openTerminal, .listModels:
                Issue.record("Preview must not change shared settings, start a terminal or request models")
            default: break
            }
            return nil
        }) { app, _ in
            app.review.openURL = { [opened] url in opened.change { $0.append(url) } }
            let ref = ProjectSettingsRef(hostID: host, projectID: project)
            try await a35Until("paired project snapshot") { ProjectPreferenceScope(ref, app: app) != nil }
            app.work.show(workspaceID: workspace, onHost: host)
            app.work.send(ProjectSettingsAction.choose(hostID: host, projectID: project))
            let scope = try #require(ProjectPreferenceScope(ref, app: app))
            let defaults = try #require(app.chat.defaults)
            try await a35Until("assigned port in the selected workspace") { ProjectPreview(scope, app: app) != nil }
            try await test(app, scope, defaults)
        }
    }

    @Test func a4471_normalPathsPersistForOnePairingAndNeverNavigateOnSave() async throws {
        try await withPreview { app, scope, defaults in
            #expect(scope.previewPath(in: defaults) == "/")
            scope.savePreview("/café/next page", in: defaults)
            let again = try #require(ProjectPreferenceScope(scope.ref, app: app))
            #expect(again.previewPath(in: defaults) == "/café/next page")
            for bad in ["next", "https://example.com", "//host", "/x//y", "/auth", "/.env", "/key/value", "/x?q", "/x#top",
                        "/x/..", "/./a", "/a/ ..", "/foo\\bar", "/x/%2e%2e", "/%252f", "/x\u{202E}", "/foo\nbar", "/a\u{200B}"] {
                #expect(!ProjectPreview.valid(bad))
                scope.savePreview(bad, in: defaults)
                #expect(scope.previewPath(in: defaults) == "/café/next page")
            }
            let preview = try #require(ProjectPreview(scope, app: app))
            #expect(preview.address(5173)?.absoluteString == "http://localhost:5173/caf%C3%A9/next%20page")
            app.hosts[host]?.record.deviceID = BastionID.make()
            let replaced = try #require(ProjectPreferenceScope(scope.ref, app: app))
            #expect(replaced.previewPath(in: defaults) == "/")
            await preview.open(in: app) { true }
            scope.savePreview("", in: defaults)
            #expect(scope.previewPath(in: defaults) == "/")
            #expect(opened.value.isEmpty)
        }
    }

    @Test func a4471_settingsPreviewUsesForwardedPortWithoutChangingNormalLinks() async throws {
        let application: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let prior = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = application.perform(set, with: NSNumber(value: true), with: key)
        defer { _ = application.perform(set, with: NSNumber(value: prior), with: key) }
        try await withPreview { app, scope, defaults in
            scope.savePreview("/fights", in: defaults)
            let window = try A927Window(source: nil, app: app)
            defer { window.finish() }
            let root = try window.root
            @MainActor func control(_ suffix: String) -> AnyObject? {
                root.layoutSubtreeIfNeeded()
                var nodes: [AnyObject] = [root]
                var seen = [ObjectIdentifier: AnyObject]()
                while let node = nodes.popLast() {
                    guard seen.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { continue }
                    if node.accessibilityIdentifier?() == "project.preview." + suffix { return node }
                    nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
                }
                return nil
            }
            try await a35Until("preview controls in the hidden settings window") { control("open") != nil }
            #expect(control("save") != nil)
            #expect(opened.value.isEmpty && root.window?.isVisible == false)
            try #require(control("open")?.accessibilityPerformPress?() == true)
            try await a35Until("one captured preview URL") { opened.value.count == 1 }
            let forwards = await app.review.forwarder.forwards
            let local = try #require(forwards.first?.localPort)
            #expect(forwards.count == 1)
            #expect(opened.value.first?.absoluteString == "http://localhost:\(local)/fights")
            await app.review.openPort(5173)
            #expect(opened.value.last?.absoluteString == "http://localhost:\(local)")
            #expect(await app.review.forwarder.forwards == forwards)
        }
    }

    @Test func a4471_onlyTheCurrentWorkspaceAndLiveAssignedPortCanOpen() async throws {
        try await withPreview { app, scope, defaults in
            scope.savePreview("/home", in: defaults)
            let original = try #require(app.hosts[host])
            let index = try #require(original.work.workspaces.firstIndex { $0.workspaceID == workspace })
            let preview = try #require(ProjectPreview(scope, app: app))
            for change: (inout AppModel.Host) -> Void in [
                { $0.work.projects[0].createdMs += 1 },
                { $0.work.workspaces[index].createdMs += 1 },
                { $0.work.workspaces[index].state = .moving },
                { $0.work.workspaces[index].moveID = BastionID.make() },
                { $0.work.workspaces[index].portBase += 1 },
                { $0.work.workspaces.append(original.work.workspaces[index]) },
                { $0.ports.clearTreeLabels() },
                { $0.ports.byWorkspace.removeAll() },
                { $0.connectionState = .disconnected }
            ] {
                var changed = original
                change(&changed)
                app.hosts[host] = changed
                await preview.open(in: app) { true }
                app.hosts[host] = original
            }
            await preview.open(in: app) { false }
            scope.savePreview("/new", in: defaults)
            await preview.open(in: app) { true }
            let fresh = try #require(ProjectPreview(scope, app: app))
            app.work.show(workspaceID: another, onHost: host)
            await fresh.open(in: app) { true }
            #expect(opened.value.isEmpty)
            #expect(await app.review.forwarder.forwards.isEmpty)
            app.work.show(workspaceID: workspace, onHost: host)
            app.hosts[host]?.record.endpoint = .local(socketPath: "/tmp/unused")
            let local = try #require(ProjectPreferenceScope(scope.ref, app: app))
            let action = try #require(ProjectPreview(local, app: app))
            await action.open(in: app) { true }
            #expect(opened.value.map(\.absoluteString) == ["http://localhost:5173/new"])
            #expect(await app.review.forwarder.forwards.isEmpty)
        }
    }

    @Test func a4471_lostPortDuringForwardNeverOpensTheBrowser() async throws {
        try await withPreview { app, scope, _ in
            let preview = try #require(ProjectPreview(scope, app: app))
            let changed = app.review.changed
            app.review.changed = { [weak app] in app?.hosts[host]?.ports.clearTreeLabels() }
            defer { app.review.changed = changed }
            await preview.open(in: app) { true }
            #expect(opened.value.isEmpty)
        }
    }
}

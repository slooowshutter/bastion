import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4557PreviewMenuTests {
    private let title = "Open preview"

    private func listener(_ space: BNWorkspace) -> BNWorkspacePorts {
        .with {
            $0.workspaceID = space.workspaceID
            $0.ports = [.with { $0.port = space.portBase; $0.pid = 17; $0.address = "127.0.0.1"; $0.command = "sample" }]
            $0.sources = [.with { $0.port = space.portBase; $0.pid = 17; $0.tree = .terminal }]
        }
    }

    private func choose(_ menu: NSMenu) throws {
        let button = try #require(menu.item(withTitle: title))
        try #require(button.isEnabled)
        menu.performActionForItem(at: menu.index(of: button))
    }

    @Test func a4557_pathOnlyOpensTheSelectedWorkspaceWithoutChangingTheSettingsPicker() async throws {
        try await a4530App { app, peer, check, defaults in
            let scope = check.scope
            let host = scope.ref.hostID
            let space = try #require(app.work.selected?.workspace)
            let seen = Shared<[URL]>([])
            app.review.openURL = { url in seen.change { $0.append(url) } }
            await peer.sendHost(.workspacePorts(listener(space)))
            try await a35Until("the assigned port belongs to this workspace") { ProjectPreview(scope, app: app) != nil }
            #expect(app.work.rowMenu(space.workspaceID, host)?.item(withTitle: title) == nil)

            var other = try #require(app.work.selected?.project)
            other.projectID = BastionID.make()
            other.name = "Other"
            app.hosts[host]?.work.projects.append(other)
            app.work.send(ProjectSettingsAction.choose(hostID: host, projectID: other.projectID))
            let picked = ProjectSettingsRef(hostID: host, projectID: other.projectID)
            try #require(app.work.settingsProject == picked)
            scope.savePreview("/café/view", in: defaults)
            #expect(ProjectPreview(scope, app: app) == nil)
            let menu = try #require(app.work.rowMenu(space.workspaceID, host))
            #expect(menu.item(withTitle: "Review run…") == nil)
            #expect(seen.value.isEmpty)
            #expect(await app.review.forwarder.forwards.isEmpty)
            try choose(menu)
            try choose(menu)
            try await a35Until("one preview URL") { !seen.value.isEmpty }
            let forwards = await app.review.forwarder.forwards
            let local = try #require(forwards.first?.localPort)
            #expect(seen.value.map(\.absoluteString) == ["http://localhost:\(local)/caf%C3%A9/view"])
            #expect(app.work.settingsProject == picked)
            #expect(app.work.selectedWorkspaceID == space.workspaceID)
        }
    }

    @Test func a4557_reviewAndRootPreviewNeedOneUnambiguousListenerAndTheOriginalRun() async throws {
        try await a4530App { app, peer, check, defaults in
            let host = check.scope.ref.hostID
            let space = try #require(app.work.selected?.workspace)
            let run = try #require(ProjectRunSetting(check.scope, app: app))
            run.save("example-command", in: defaults)
            let heard = listener(space)
            let seen = Shared<[URL]>([])
            app.review.openURL = { url in seen.change { $0.append(url) } }
            app.projectRun.confirm = { _ in Issue.record("A preview cannot start Run"); return false }
            @MainActor func menu() -> NSMenu? { app.work.rowMenu(space.workspaceID, host) }
            #expect(menu()?.item(withTitle: title) == nil)
            await peer.sendHost(.workspacePorts(heard))
            try await a35Until("a preview beside Review run") { menu()?.item(withTitle: title) != nil }
            let stale = try #require(menu())
            #expect(stale.items.map(\.title).suffix(2) == ["Review run…", title])
            let snapshot = try #require(app.hosts[host])
            let other = try #require(snapshot.work.workspaces.first(where: { $0.workspaceID != space.workspaceID }))
            #expect(app.work.rowMenu(other.workspaceID, host)?.item(withTitle: title) == nil)
            app.hosts[host]?.ports.byWorkspace[other.workspaceID] = heard.ports
            #expect(menu()?.item(withTitle: title) == nil)
            app.hosts[host] = snapshot
            var wrong = heard
            wrong.sources[0].pid += 1
            var duplicate = heard
            duplicate.ports.append(heard.ports[0])
            for bad in [wrong, duplicate] {
                var ports = snapshot.ports
                PortsStore.reduce(&ports, .with { $0.hostEvent.workspacePorts = bad })
                app.hosts[host]?.ports = ports
                #expect(menu()?.item(withTitle: title) == nil)
            }
            app.hosts[host] = snapshot
            run.save("example-command", in: defaults)
            try choose(stale)
            let fresh = try #require(menu())
            try choose(fresh)
            try await a35Until("one verified root") { !seen.value.isEmpty }
            let forwards = await app.review.forwarder.forwards
            let port = try #require(forwards.first?.localPort)
            #expect(seen.value.map(\.absoluteString) == ["http://localhost:\(port)/"])
        }
    }

    @Test func a4557_aChangedBranchOrListenerRetiresTheActionAndAChangedPathStopsTheForwardedOpen() async throws {
        try await a4530App { app, peer, check, defaults in
            let scope = check.scope
            let host = scope.ref.hostID
            let space = try #require(app.work.selected?.workspace)
            scope.savePreview("/one", in: defaults)
            let heard = listener(space)
            await peer.sendHost(.workspacePorts(heard))
            try await a35Until("preview port") { ProjectPreview(scope, app: app) != nil }
            let snapshot = try #require(app.hosts[host])
            let index = try #require(snapshot.work.workspaces.firstIndex { $0.workspaceID == space.workspaceID })
            let seen = Shared<[URL]>([])
            app.review.openURL = { url in seen.change { $0.append(url) } }
            let before = app.review.forwardTarget
            var started = false
            app.review.forwardTarget = { host, id, port in
                started = true
                return before(host, id, port)
            }
            @MainActor func menu() throws -> NSMenu { try #require(app.work.rowMenu(space.workspaceID, host)) }
            let branch = try menu()
            app.hosts[host]?.work.workspaces[index].branch += "-other"
            try choose(branch)
            app.hosts[host] = snapshot
            let changed = try menu()
            var updated = heard
            updated.sources[0].tree = .agent
            var ports = snapshot.ports
            PortsStore.reduce(&ports, .with { $0.hostEvent.workspacePorts = updated })
            app.hosts[host]?.ports = ports
            try choose(changed)
            app.hosts[host] = snapshot

            let refresh = app.review.changed
            var states = 0
            app.review.changed = {
                guard started else { return }
                states += 1
                scope.savePreview("/two", in: defaults)
            }
            defer { app.review.changed = refresh }
            try choose(menu())
            try await a35Until("the open and its receipt") { states >= 2 }
            #expect(await app.review.forwarder.forwards.count == 1)
            #expect(seen.value.isEmpty)
            #expect(scope.previewPath(in: defaults) == "/two")
        }
    }
}

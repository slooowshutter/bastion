import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4573ServerMenuTests {
    private func report(_ space: BNWorkspace) -> BNWorkspacePorts {
        .with {
            $0.workspaceID = space.workspaceID
            $0.ports = [
                .with { $0.port = space.portBase; $0.pid = 17; $0.address = "127.0.0.1"; $0.command = "node" },
                .with { $0.port = space.portBase + 1; $0.pid = 18; $0.address = "::1"; $0.command = "next-server" },
                .with { $0.port = space.portBase + 2; $0.pid = 17; $0.command = "agent" },
                .with { $0.port = space.portBase + 3; $0.pid = 19; $0.command = "/private/program --verbose" }
            ]
            $0.sources = [
                .with { $0.port = space.portBase; $0.pid = 17; $0.tree = .terminal },
                .with { $0.port = space.portBase + 1; $0.pid = 18; $0.tree = .agent }
            ]
        }
    }

    private func makeSource(_ app: AppModel, _ defaults: UserDefaults) throws -> AppStatusSource {
        let dock = try #require(app.host as? DockAppHost)
        let reader = AppStatusReader(app: app, dock: dock)
        let settings = StatusBarSettings(defaults: defaults)
        for id in StatusBarItem.ID.allCases { settings.set(id, on: id == .servers) }
        return AppStatusSource(settings: settings, actions: reader.actions(style: StyleModel(defaults: defaults))) { reader.read() }
    }

    private func rows(_ source: AppStatusSource) throws -> [StatusBarMenu.Row] {
        source.refresh()
        return try #require(source.items.first(where: { $0.id == .servers })?.menu?.rows)
    }

    @Test func a4573_liveMenuUsesOnlyCurrentProcessReportsAndKeepsPlainLinks() async throws {
        try await a4530App { app, peer, check, defaults in
            let host = check.scope.ref.hostID
            let space = try #require(app.work.selected?.workspace)
            let heard = report(space)
            await peer.sendHost(.workspacePorts(heard))
            try await a35Until("the recorded terminal listener") {
                app.hosts[host]?.ports.treeLabel(workspaceID: space.workspaceID, listener: heard.ports[0]) == "Terminal process"
            }
            let seen = Shared<[URL]>([])
            app.review.openURL = { url in seen.change { $0.append(url) } }
            let source = try makeSource(app, defaults)
            let dock = try #require(app.host as? DockAppHost)
            dock.controller.statusBar = source
            dock.rootView.layoutSubtreeIfNeeded()
            let bar = try #require(dock.controller.root.statusBar)
            let commandCount = await peer.commands.count
            try #require(bar.openMenu(of: .servers, animated: false))
            let rows = try #require(bar.shownMenu?.panel.rows)
            #expect(rows.map(\.spec.text) == ["node  :5173", "next-server  :5174", "agent  :5175", ":5176"])
            #expect(rows.map(\.spec.detail) == [
                "Terminal process · Open in the browser", "Agent process · Open in the browser",
                "Open in the browser", "Open in the browser"
            ])
            var wrong = heard
            wrong.sources[0].pid += 1
            var ports = try #require(app.hosts[host]?.ports)
            PortsStore.reduce(&ports, .with { $0.hostEvent.workspacePorts = wrong })
            app.hosts[host]?.ports = ports
            source.refresh()
            let fallback = try #require(bar.shownMenu?.panel.rows)
            try #require(fallback.count == heard.ports.count)
            #expect(fallback.allSatisfy { $0.spec.detail == "Open in the browser" })
            #expect(await peer.commands.count == commandCount)
            #expect(await app.review.forwarder.forwards.isEmpty)
            #expect(seen.value.isEmpty)
            fallback[2].press()
            try await a35Until("the ordinary listener opens") { !seen.value.isEmpty }
            let forward = try #require(await app.review.forwarder.forwards.first)
            #expect(forward.port == 5175 && forward.workspaceID == space.workspaceID)
            #expect(seen.value.map(\.absoluteString) == ["http://localhost:\(forward.localPort)"])
        }
    }

    @Test func a4573_replacingTheListenerOrLeavingAndReturningRetiresTheRow() async throws {
        try await a4530App { app, peer, check, defaults in
            let host = check.scope.ref.hostID
            let space = try #require(app.work.selected?.workspace)
            let heard = report(space)
            await peer.sendHost(.workspacePorts(heard))
            try await a35Until("the original ports") { app.hosts[host]?.ports.byWorkspace[space.workspaceID] == heard.ports }
            let snapshot = try #require(app.hosts[host])
            let other = try #require(snapshot.work.workspaces.first { $0.workspaceID != space.workspaceID })
            let source = try makeSource(app, defaults)
            let initial = try rows(source)
            let run = try #require(initial.first?.run)
            let seen = Shared<[URL]>([])
            app.review.openURL = { url in seen.change { $0.append(url) } }
            var routes: [String] = []
            let route = app.review.forwardTarget
            app.review.forwardTarget = { machine, id, port in
                routes.append(id)
                return route(machine, id, port)
            }
            var changed = heard
            changed.ports[0].pid += 1
            changed.sources[0].pid += 1
            var ports = snapshot.ports
            PortsStore.reduce(&ports, .with { $0.hostEvent.workspacePorts = changed })
            app.hosts[host]?.ports = ports
            run()
            app.hosts[host] = snapshot
            app.hosts[host]?.state.epoch = 2
            run()
            app.hosts[host] = snapshot
            app.hosts[host]?.welcomeHostID = "different-host"
            run()
            let retired = try rows(source)
            #expect(retired.allSatisfy { $0.detail == nil && $0.run == nil })
            app.hosts[host] = snapshot
            app.hosts[host]?.ports.byWorkspace[other.workspaceID] = heard.ports
            app.work.show(workspaceID: other.workspaceID, onHost: host)
            try #require(app.work.selectedWorkspaceID == other.workspaceID)
            run()
            app.hosts[host] = snapshot
            app.work.show(workspaceID: space.workspaceID, onHost: host)
            try #require(app.work.selectedWorkspaceID == space.workspaceID)
            run()
            let current = try rows(source)
            let fresh = try #require(current.first?.run)
            fresh()
            try await a35Until("only the current visit opens") { !seen.value.isEmpty }
            #expect(seen.value.count == 1)
            #expect(routes == [space.workspaceID, space.workspaceID])
        }
    }

    @Test func a4573_aChangedListenerDuringForwardCannotOpenTheBrowser() async throws {
        try await a4530App { app, peer, check, defaults in
            let host = check.scope.ref.hostID
            let space = try #require(app.work.selected?.workspace)
            let heard = report(space)
            await peer.sendHost(.workspacePorts(heard))
            try await a35Until("ports before forwarding") { app.hosts[host]?.ports.byWorkspace[space.workspaceID] == heard.ports }
            let source = try makeSource(app, defaults)
            let initial = try rows(source)
            let run = try #require(initial.first?.run)
            let seen = Shared<[URL]>([])
            app.review.openURL = { url in seen.change { $0.append(url) } }
            var changed = heard
            changed.ports[0].address = "::1"
            var next = PortsState()
            PortsStore.reduce(&next, .with { $0.hostEvent.workspacePorts = changed })
            let route = app.review.forwardTarget
            var started = false
            app.review.forwardTarget = { machine, id, port in
                started = true
                return route(machine, id, port)
            }
            let refresh = app.review.changed
            var states = 0
            app.review.changed = { [weak app] in
                guard started else { return }
                states += 1
                app?.hosts[host]?.ports = next
            }
            defer { app.review.changed = refresh }
            run()
            try await a35Until("the forward response") { states >= 2 }
            #expect(await app.review.forwarder.forwards.count == 1)
            #expect(seen.value.isEmpty)
        }
    }
}

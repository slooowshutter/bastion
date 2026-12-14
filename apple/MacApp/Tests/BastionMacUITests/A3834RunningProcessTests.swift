import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private struct A3834Server: Sendable {
    let workspace = BastionID.make()
    let record = "rec-box"
    let port = BNListeningPort.with {
        $0.port = 4100; $0.command = "next-server"; $0.pid = 74; $0.address = "127.0.0.1"
    }

    func report(_ tree: BNListenerSource.Tree?) -> BNWorkspacePorts {
        .with { state in
            state.workspaceID = workspace
            state.ports = [port]
            if let tree {
                state.sources = [.with { $0.pid = port.pid; $0.port = port.port; $0.tree = tree }]
            }
        }
    }

    @MainActor func mount(
        _ tree: BNListenerSource.Tree?,
        _ run: @MainActor (AppModel, DashboardModel, NeedsYouWork, HomeWorkspace) async throws -> Void
    ) async throws {
        let project = BastionID.make(), org = BastionID.make()
        let snapshot = BNHostSnapshot.with {
            $0.organizations = [.with { $0.organizationID = org; $0.name = "Studio" }]
            $0.projects = [.with { $0.organizationID = org; $0.projectID = project; $0.kind = .git; $0.name = "Calendar" }]
            $0.workspaces = [.with {
                $0.workspaceID = workspace; $0.projectID = project; $0.state = .ready
                $0.name = "Monday"; $0.branch = "monday"; $0.createdMs = 1_800_000_000_000
            }]
            $0.ports = [report(tree)]
        }
        try await withFixApp(snapshot: snapshot) { app, dock in
            try await a35Until("the live server") { app.hosts[record]?.ports.byWorkspace[workspace] == [port] }
            dock.controller.attachDashboard()
            let model = try #require(dock.controller.dashboard?.model)
            model.registeredApp = { [weak app] in app }
            let work = NeedsYouWork(model: model, source: .app(app))
            let rows = HomeOverviewData.workspaces(hosts: work.source.hosts(), agents: [], ports: work.source.ports)
            let row = try #require(rows.first { $0.workspaceID == workspace })
            try await run(app, model, work, row)
        }
    }

    @MainActor func replace(_ report: BNWorkspacePorts, on app: AppModel) throws {
        var state = try #require(app.hosts[record]?.ports)
        PortsStore.reduce(&state, .with { $0.hostEvent.workspacePorts = report })
        app.hosts[record]?.ports = state
        app.render()
    }
}

@MainActor @Test func a3834_onlyCurrentVerifiedListenersShowTreesAndDisconnectKeepsThePort() async throws {
    let server = A3834Server()
    try await server.mount(nil) { app, _, work, row in
        let port = server.port
        @MainActor func tree(_ shown: HomeWorkspace) -> String? {
            work.runningPorts(for: shown)?.treeLabel(workspaceID: shown.workspaceID, listener: port)
        }
        #expect(row.ports == [port])
        #expect(tree(row) == nil)
        var report = server.report(.terminal)
        try server.replace(report, on: app)
        #expect(tree(row) == "Terminal process")
        report.ports[0].pid += 1
        report.sources[0].pid = report.ports[0].pid
        try server.replace(report, on: app)
        #expect(tree(row) == nil)
        try server.replace(server.report(.agent), on: app)
        #expect(tree(row) == "Agent process")
        let host = try #require(app.hosts[server.record])
        app.hosts[server.record]?.welcomeHostID = "another-host"
        #expect(tree(row) == nil)
        app.hosts[server.record]?.welcomeHostID = host.welcomeHostID
        #expect(tree(row) == "Agent process")
        await host.connection.stop()
        try await a35Until("disconnected") { app.hosts[server.record]?.connectionState == .disconnected }
        #expect(tree(row) == nil)
        let retained = app.review.ports(server.record)
        #expect(retained.byWorkspace[server.workspace] == [port])
        #expect(retained.treeLabel(workspaceID: server.workspace, listener: port) == nil)
    }
}

@MainActor @Test func a3834_runningLinkAnnouncesAndUpdatesTheTreeAtBothWidths() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }
    let server = A3834Server()
    try await server.mount(.terminal) { app, model, work, row in
        for width in [180, 400] {
            try server.replace(server.report(.terminal), on: app)
            let size = NSSize(width: width, height: 190)
            let tokens = model.look.tokens
            let root = NSHostingView(rootView: HomeRunning(model: model, work: work, workspaces: [row])
                .notionTokens(tokens).padding(.horizontal, 4)
                .frame(width: size.width, height: size.height).background(Color(tokens.work.color())))
            let window = host(root, size: size)
            defer { window.close() }
            @MainActor func link() -> AnyObject? {
                root.layoutSubtreeIfNeeded()
                var nodes = [root as AnyObject]
                var seen = Set<ObjectIdentifier>()
                while let node = nodes.popLast() {
                    guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                    if node.accessibilityIdentifier?() == HomeOverviewID.port(server.workspace, server.port.port) { return node }
                    nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
                }
                return nil
            }
            try await a35Until("the terminal source on the port") { link()?.accessibilityLabel?() == "Open port 4100, Terminal process" }
            let frame = try #require(link()?.accessibilityFrame?())
            #expect(frame.width > 0 && frame.width <= size.width)
            Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3834-\(width).png")
            try server.replace(server.report(.agent), on: app)
            try await a35Until("the agent on that same listener") { link()?.accessibilityLabel?() == "Open port 4100, Agent process" }
            try server.replace(server.report(nil), on: app)
            try await a35Until("the original legacy link") { link()?.accessibilityLabel?() == "Open port 4100" }
        }
    }
}

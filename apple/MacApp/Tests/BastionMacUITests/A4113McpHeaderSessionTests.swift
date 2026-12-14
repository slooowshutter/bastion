import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private struct A4113Host: Sendable {
    // Reuse the in-memory dialer with a stable Welcome identity and controllable reconnects.
    let link = A3997Fixture(kind: "fixture")
    let id = "rec-local"
    let remote = "rec-box"
    let server = BNMcpServer.with {
        $0.serverID = BastionID.make()
        $0.name = "docs"
        $0.transport = .http
        $0.url = "https://docs.example.invalid/private-view?source=fixture"
        $0.auth = .header
        $0.headerName = "Authorization"
        $0.createdMs = 1
        $0.enabled = true
    }
    let initial: BNMcpHeaderList
    let reordered: BNMcpHeaderList

    init() {
        let target = server
        let first = BNMcpHeaderList.with {
            $0.target.serverID = target.serverID
            $0.target.url = target.url
            $0.target.headerName = target.headerName
            $0.target.createdMs = target.createdMs
            $0.revision = BastionID.make()
            $0.keys = [
                .with { $0.keyID = "primary"; $0.name = "Original" },
                .with { $0.keyID = BastionID.make(); $0.name = "Studio" }
            ]
        }
        initial = first
        var changed = first
        changed.keys.reverse()
        changed.revision = BastionID.make()
        reordered = changed
    }

    var order: BNMcpHeaderKeys.OneOf_Action {
        .order(.with { $0.keyIds = reordered.keys.map(\.keyID) })
    }

    var snapshot: BNHostSnapshot { .with { $0.mcpServers = [server] } }

    var requests: [BNMcpHeaderKeys] {
        get async {
            await link.wire.commands.compactMap {
                guard case .mcpHeaderKeys(let request) = $0.command.body else { return nil }
                return request
            }
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        guard case .mcpHeaderKeys(let request) = command.body else { return nil }
        switch request.action {
        case .read: return .mcpHeaderList(initial)
        case .order: return .mcpHeaderList(reordered)
        default: return nil
        }
    }

    @MainActor func visit(_ test: @MainActor (AppModel, AgentsFeed) async throws -> Void) async throws {
        await link.wire.set(answer: answer)
        try await withFixApp(snapshot: snapshot, answer: { command in
            if case .mcpHeaderKeys = command.body { Issue.record("The remote host received a header command") }
            return nil
        }) { app, _ in
            app.dialer = { _ in link }
            try await app.addHost(HostRecord(
                id: id, name: "This Mac", shortName: "Mac", colorHex: "#34d399",
                endpoint: .local(socketPath: "fixture"), deviceID: BastionID.make()))
            try await a35Until("both in-memory machines") {
                app.hosts[id]?.state.epoch != nil && app.hosts[remote]?.state.epoch != nil
                    && app.hosts[id]?.welcomeHostID == link.hostID
            }
            app.hosts[id]?.tools.apply(snapshot: snapshot)
            let feed = AgentsFeed.of(app)
            defer { feed.closeHeaderKeys() }
            feed.chooseHost(id)
            feed.refresh()
            try #require(feed.facts.hostID == id)
            try await test(app, feed)
        }
    }

    @MainActor func read(_ feed: AgentsFeed) async throws -> McpHeaderSession {
        feed.openHeaderKeys(server, on: id)
        let session = try #require(feed.headerSession)
        session.refresh()
        try await a35Until("the local header list") { !session.busy }
        try #require(session.list == initial && session.problem == nil)
        return session
    }
}

@MainActor @Test func a4113_readThenOrderRequiresTheDisplayedRevisionAndExactKeys() async throws {
    let host = A4113Host()
    try await host.visit { _, feed in
        let session = try await host.read(feed)
        let revision = host.initial.revision
        session.submit(BastionID.make(), host.order)
        session.submit(revision, .removeID(BastionID.make()))
        session.submit(revision, .order(.with { $0.keyIds = ["primary"] }))
        #expect(!session.busy)
        session.submit(revision, host.order)
        try #require(session.busy && session.list == host.initial)
        session.submit(revision, host.order)
        session.refresh()
        try await a35Until("the host's order and revision") { !session.busy }
        #expect(session.list == host.reordered && session.problem == nil)
        session.submit(revision, host.order)
        #expect(!session.busy)
        let sent = await host.requests
        try #require(sent.count == 2)
        #expect(sent[0].target == host.initial.target && sent[0].expectedRevision.isEmpty)
        #expect(sent[0].action == .read(.init()))
        #expect(sent[1].target == host.initial.target && sent[1].expectedRevision == revision)
        #expect(sent[1].action == host.order)
    }
}

@MainActor @Test func a4113_onlyOneVerifiedLocalServerMayOpenAndTargetChangesRevokeTheVisit() async throws {
    let host = A4113Host()
    try await host.visit { app, feed in
        let id = host.id
        feed.chooseHost(host.remote)
        try #require(feed.facts.hostID == host.remote)
        #expect(McpHeaderSession(feed: feed, hostID: host.remote, server: host.server) == nil)
        #expect(McpHeaderSession(feed: feed, hostID: id, server: host.server) == nil)
        feed.chooseHost(id)
        let session = try await host.read(feed)
        let changes: [(inout BNMcpServer) -> Void] = [
            { $0.url += "-changed" }, { $0.headerName = "X-Access" }, { $0.createdMs += 1 },
            { $0.name = "renamed" }, { $0.transport = .stdio }, { $0.auth = .none },
            { $0.serverID = BastionID.make() }
        ]
        for change in changes {
            var next = host.server
            change(&next)
            app.hosts[id]?.tools.apply(snapshot: .with { $0.mcpServers = [next] })
            #expect(!session.current)
            #expect(McpHeaderSession(feed: feed, hostID: id, server: host.server) == nil)
            session.submit(host.initial.revision, host.order)
            #expect(!session.busy)
        }
        app.hosts[id]?.tools.apply(snapshot: .with { $0.mcpServers = [host.server, host.server] })
        #expect(!session.current)
        #expect(McpHeaderSession(feed: feed, hostID: id, server: host.server) == nil)
        feed.refresh()
        #expect(feed.headerSession == nil && session.list == nil)
        app.hosts[id]?.tools.apply(snapshot: host.snapshot)
        feed.refresh()
        let next = try await host.read(feed)
        #expect(next !== session && !session.current)
        app.hosts[id]?.welcomeHostID = ""
        #expect(!next.current)
        #expect(McpHeaderSession(feed: feed, hostID: id, server: host.server) == nil)
        app.hosts[id]?.welcomeHostID = host.link.hostID
        app.pairing.receive(.welcome(.with { $0.protocol = Limits.protocolVersionMin }), fromHost: id)
        #expect(!next.current)
        #expect(McpHeaderSession(feed: feed, hostID: id, server: host.server) == nil)
        #expect(await host.requests.count == 2)
    }
}

@MainActor @Test func a4113_lateReplyAndRetainedActionsCannotCrossVisitsOrReconnects() async throws {
    let host = A4113Host()
    try await host.visit { app, feed in
        let prior = try await host.read(feed)
        await host.link.wire.hold { if case .mcpHeaderKeys = $0.body { true } else { false } }
        prior.submit(host.initial.revision, host.order)
        try await a35Until("the delayed order") { await host.requests.count == 2 }
        feed.chooseHost(host.remote)
        try #require(feed.headerSession == nil && !prior.current && prior.list == nil)
        feed.chooseHost(host.id)
        await host.link.wire.release()
        let current = try await host.read(feed)
        prior.submit(host.initial.revision, host.order)
        prior.refresh()
        #expect(!prior.busy && prior.list == nil && prior.problem == nil)
        #expect(current.list == host.initial)

        let connection = try #require(app.hosts[host.id]?.connection)
        let original = try #require(await connection.chatActionGeneration)
        await host.link.wire.cut(1)
        try await a35Until("a different generation of the local connection") {
            guard let next = await connection.chatActionGeneration else { return false }
            return next != original && app.hosts[host.id]?.connectionState == .ready
        }
        app.hosts[host.id]?.tools.apply(snapshot: host.snapshot)
        feed.refresh()
        current.submit(host.initial.revision, host.order)
        try await a35Until("the retained action ends") { !current.busy }
        #expect(current.list == nil)
        #expect(await host.requests.count == 3)
    }
}

@MainActor @Test func a4113_malformedReceiptsAndPrivateHostErrorsRequireExplicitRefresh() async throws {
    let host = A4113Host()
    try await host.visit { _, feed in
        let session = try await host.read(feed)
        var wrong = host.reordered
        wrong.keys = host.initial.keys
        await host.link.wire.set { [wrong] _ in .mcpHeaderList(wrong) }
        session.submit(host.initial.revision, host.order)
        try await a35Until("an invalid order receipt") { !session.busy }
        #expect(session.list == nil && session.problem != nil)
        #expect(await host.requests.count == 2)
        await host.link.wire.set { _ in .error(.with {
            $0.code = .failedPrecondition
            $0.message = "Private diagnostics"
        }) }
        session.refresh()
        try await a35Until("a refused read") { !session.busy }
        let problem = try #require(session.problem)
        #expect(!problem.contains("Private diagnostics") && session.list == nil)
        #expect(await host.requests.count == 3)
        await host.link.wire.set(answer: host.answer)
        session.refresh()
        try await a35Until("a fresh read") { !session.busy }
        #expect(session.list == host.initial && session.problem == nil)
        #expect(await host.requests.count == 4)
    }
}

@MainActor @Test func a4113_mountedSheetShowsOnlyTheOriginAndCanMoveAndClose() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let fixture = A4113Host()
    try await fixture.visit { _, feed in
        feed.openHeaderKeys(fixture.server, on: fixture.id)
        let session = try #require(feed.headerSession)
        let view = NSHostingView(rootView: McpHeaderKeySheet(session: session, close: feed.closeHeaderKeys))
        let window = host(view, size: view.fittingSize)
        defer { window.close() }

        @MainActor func node(_ word: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [view]
            var seen = Set<ObjectIdentifier>()
            while let item = pending.popLast() {
                guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
                let read: (() -> Any?)? = item.accessibilityValue
                let value = read?() as? String
                let label: String? = item.accessibilityLabel?() ?? nil
                if item.accessibilityIdentifier?() == word || label?.contains(word) == true
                    || value?.contains(word) == true { return item }
                pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        try await a35Until("the editor in the sheet") { node("Move Studio up") != nil }
        #expect(node("\(session.machine) · docs · https://docs.example.invalid") != nil)
        #expect(node("private-view") == nil && node("source=fixture") == nil)
        try #require(node("Move Studio up")?.accessibilityPerformPress?() == true)
        try await a35Until("the confirmed priority") { session.list == fixture.reordered }
        try #require(node("mcp.keys.close")?.accessibilityPerformPress?() == true)
        try await a35Until("the list is gone") { feed.headerSession == nil && session.list == nil }
        #expect(await fixture.requests.count == 2)
    }
}

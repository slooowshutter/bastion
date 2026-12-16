import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A4346Peer: TransportDialer {
    let host: A949AppHost
    func dial() async throws -> any Transport { Peer(host: host, link: await host.accept()) }

    private struct Peer: Transport {
        let host: A949AppHost
        let link: Int
        func send(_ frame: Data) async throws { try await host.received(link, frame) }
        func receive() async throws -> Data? { await host.next(link) }
        func close() async { await host.cut(link) }
    }
}

private func a4346Snapshot(project: String, name: String) -> BNHostSnapshot {
    let organization = BastionID.make()
    var workspace = a959Workspace(BastionID.make(), "Drafts")
    workspace.projectID = project
    return .with {
        $0.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
        $0.projects = [.with {
            $0.projectID = project; $0.organizationID = organization; $0.name = "Journal"
            $0.kind = .git; $0.createdMs = 1
        }]
        $0.workspaces = [workspace]
        $0.chats = [a959Chat(BastionID.make(), workspace.workspaceID, state: .idle, minutesAgo: 1)]
        $0.mcpServers = [.with {
            $0.serverID = BastionID.make(); $0.name = name; $0.state = .needsLogin
            $0.transport = .http; $0.auth = .oauth; $0.enabled = true
            $0.url = "https://example.invalid/mcp"
            $0.error = "The login expired. Log in again."
        }]
    }
}

@MainActor @Test func a4346_invalidOrAmbiguousReportsAreNotEmptySuccesses() throws {
    let server = try #require(a4346Snapshot(project: BastionID.make(), name: "docs").mcpServers.first)
    var duplicate = server
    duplicate.serverID = BastionID.make()
    #expect(DashboardHub.projectServers([server, duplicate]) == nil)
    duplicate = server
    duplicate.name = "other"
    #expect(DashboardHub.projectServers([server, duplicate]) == nil)
    duplicate.serverID = ""
    #expect(DashboardHub.projectServers([duplicate]) == nil)
    duplicate = server
    duplicate.name = "not a name"
    #expect(DashboardHub.projectServers([duplicate]) == nil)
}

@MainActor @Test(.serialized, arguments: [PageLayout.classic, .notion])
func a4346_onlyTheSelectedAgentsMacAndLiveReportedNames(_ layout: PageLayout) async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let prior = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: prior), with: key) }

    let project = BastionID.make()
    let box = a4346Snapshot(project: project, name: "docs")
    let other = a4346Snapshot(project: project, name: "notes")
    let commands = Shared<[BNCommand]>([])
    try await withFixApp(snapshot: box, answer: { request in
        commands.change { $0.append(request) }
        return nil
    }) { app, dock in
        let peer = A4346Peer(host: A949AppHost(snapshot: other))
        app.dialer = { _ in peer }
        var record = try #require(app.hosts["rec-box"]?.record)
        record.id = "studio"; record.name = "Studio Mac"; record.shortName = "studio"; record.firstHostID = "host-home"
        try await app.addHost(record)
        try await a35Until("same project ID on two Macs") {
            app.work.hosts().count(where: { $0.work.projects.first?.projectID == project }) == 2
        }

        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.layout = { layout }
        model.needsYou.send = { _, _, done in Issue.record("Unexpected approval"); done(nil) }
        model.openChat = { _ in Issue.record("Unexpected navigation") }
        app.work.show(workspaceID: other.workspaces[0].workspaceID, onHost: record.id)
        dock.controller.window?.setContentSize(NSSize(width: layout == .classic ? 1512 : 1120, height: 1900))
        dock.controller.openDashboard(page: .agents, alone: layout == .classic)
        model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        let agent = try #require(AgentsData.agent(box.chats[0].chatID, in: model.state))
        let peerAgent = try #require(AgentsData.agent(other.chats[0].chatID, in: model.state))
        let link = AgentsLink.of(model)
        let watches = app.chat.followedChats
        link.focus(nil)
        try #require(link.pin(agent, in: model.state))

        @MainActor func node(_ suffix: String = "") -> AnyObject? {
            dock.rootView.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [board.view]
            var seen = [ObjectIdentifier: AnyObject]()
            while let item = stack.popLast() {
                guard seen.updateValue(item, forKey: ObjectIdentifier(item)) == nil else { continue }
                if item.accessibilityIdentifier?() == "dashboard.agents.servers" + suffix { return item }
                stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        @MainActor func reportedStatus() -> String? {
            guard let item = node(".row.docs") else { return nil }
            if let label = item.accessibilityLabel?(), !label.isEmpty { return label }
            let value: (() -> Any?)? = item.accessibilityValue
            return value?() as? String
        }

        try await a35Until("collapsed server disclosure") { node() != nil }
        #expect(node(".row.docs") == nil && node(".row.notes") == nil)
        let action = try #require(AgentsProjectAction(agent, in: model, link: link))
        var chief = agent
        chief.isChief = true
        #expect(AgentsProjectAction(chief, in: model, link: link) == nil)
        let initial = try #require(action.toolReport(agent, work: app.work))
        #expect(initial.rows.map(\.name) == ["docs"])
        #expect(initial.rows.first?.review == nil)
        try #require(initial.rows.first?.status.word == "Login expired")
        try #require(action.withCurrentProject(visible: true) { _ in })
        try #require(node()?.accessibilityPerformPress?() == true)
        try await a35Until("Mac-wide login status") { node(".row.docs") != nil }
        #expect(reportedStatus() == "docs, Login expired")
        #expect(node(".row.notes") == nil)

        @MainActor func publish(_ servers: [BNMcpServer]) {
            app.hosts[agent.hostID]?.tools.apply(snapshot: .with { $0.mcpServers = servers })
            app.work.objectWillChange.send()
        }
        var server = box.mcpServers[0]
        server.state = .failed
        server.error = "Internal details that must stay off the page"
        publish([server])
        try await a35Until("live, redacted state") {
            guard let current = reportedStatus() else { return false }
            return current != "docs, Login expired"
        }
        #expect(reportedStatus() == "docs, Failed")
        publish([])
        try await a35Until("empty local list") { node(".empty") != nil && node(".row.docs") == nil }
        #expect(node(".row.notes") == nil)
        publish(box.mcpServers)
        try await a35Until("same visit") { node(".row.docs") != nil }
        try #require(link.pin(agent, in: model.state))
        try await a35Until("new visit is folded") { node() != nil && node(".row.docs") == nil }
        #expect(!action.withCurrentProject(visible: true) { _ in Issue.record("Retired visit") })

        let current = try #require(AgentsProjectAction(agent, in: model, link: link))
        @MainActor func available() -> Bool { current.toolReport(agent, work: app.work) != nil }
        try #require(available())
        let host = try #require(app.hosts[agent.hostID])
        for change: (inout AppModel.Host) -> Void in [
            { $0.work.chats[0].pendingApprovals = 1 },
            { $0.work.projects[0].createdMs += 1 },
            { $0.work.workspaces[0].moveID = BastionID.make() },
            { $0.record.firstHostID = BastionID.make() }
        ] {
            var changed = host
            change(&changed)
            app.hosts[agent.hostID] = changed
            #expect(!available())
            app.hosts[agent.hostID] = host
        }
        model.needsYou.windowHidden = true
        #expect(!available())
        model.needsYou.windowHidden = false
        let samples = app.chat.sampleState
        app.chat.sampleState = { _ in ChatState() }
        #expect(!available())
        app.chat.sampleState = samples
        for name in ["password", agent.hostID] {
            server.name = name
            publish([server])
            #expect(!available())
        }
        publish(box.mcpServers)
        try #require(available())

        try #require(node()?.accessibilityPerformPress?() == true)
        try await a35Until("open before switching Macs") { node(".row.docs") != nil }
        try #require(link.pin(peerAgent, in: model.state))
        try await a35Until("peer disclosure") {
            node() != nil && node(".row.docs") == nil && node(".row.notes") == nil
        }
        #expect(!available())
        #expect(node(".row.docs") == nil && node(".row.notes") == nil)
        try #require(node()?.accessibilityPerformPress?() == true)
        try await a35Until("peer servers") { node(".row.notes") != nil && node(".row.docs") == nil }
        #expect(model.page == .agents && model.titleProject == nil && app.chat.followedChats == watches)
        for command in commands.value + (await peer.host.commands) {
            switch command.body {
            case .listChatTools, .readRecentTools, .readRecentTurns, .mcpHeaderKeys, .beginMcpLogin, .finishMcpLogin,
                 .upsertMcpServer, .removeMcpServer, .reconnectMcpServer, .setMcpSecret, .setToolState,
                 .sendPrompt, .answerApproval, .createChat, .openProject:
                Issue.record("A read-only server disclosure sent a command")
            default: break
            }
        }
    }
}

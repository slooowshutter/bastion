import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

private func hub4433(_ name: String, _ state: BNMcpServerState) -> BNMcpServer {
    .with {
        $0.serverID = BastionID.make()
        $0.name = name
        $0.enabled = true
        $0.transport = .http
        $0.state = state
        $0.toolCount = 7
    }
}

@MainActor @Test func a4433_loginFirstKeepsEqualNamesAndTheOriginalRetryIdentity() {
    let ready = PhoneToolServer(hub4433("docs", .ready))
    let login = PhoneToolServer(hub4433("mail", .needsLogin))
    let failure = PhoneToolServer(hub4433("mail", .failed))
    let another = PhoneToolServer(hub4433("wiki", .needsLogin))
    let accounts = GitLoginAssignments(WorkState(), showing: { $0 })
    let content = PhoneToolsContent(accounts: accounts, servers: [ready, login, failure, another])
    #expect(content.loginFirst == [login, another, ready, failure])
    #expect(content.loginFirst.compactMap(\.count) == [7])
}

#if os(macOS)
@MainActor @Test func a4433_inventoryGuidanceAppearsOnceForEachGroupInReadingOrder() throws {
    let servers: [BNAgentServer] = [
        .with { $0.name = "wiki"; $0.status = "failed"; $0.copyable = true },
        .with { $0.name = "docs"; $0.status = "configured"; $0.copyable = true; $0.transport = "stdio" },
        .with { $0.name = "calendar"; $0.status = "needs_auth"; $0.copyable = true; $0.transport = "http" },
        .with { $0.name = "mail"; $0.status = "connected"; $0.copyable = true; $0.toolCount = 3; $0.inBastion = true },
        .with { $0.name = "notes"; $0.status = "connected"; $0.copyable = true; $0.toolCount = 1; $0.transport = "http" },
        .with { $0.name = "drive"; $0.status = "needs_auth"; $0.transport = "claudeai-proxy" },
        .with { $0.name = "tasks"; $0.status = "configured" },
    ]
    let content = VStack { PhoneToolsInventoryRows(servers: servers, agent: AgentKinds.claude.builtInID) }
        .frame(width: 284).fixedSize(horizontal: false, vertical: true)
    let (window, view) = PhoneSnapshot.laidOutView(of: content, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.close() }
    let nodes = a3012Nodes(view).filter { $0.id?.hasPrefix("tools.inventory.") == true }.sorted {
        ($0.object.accessibilityFrame?().midY ?? 0) > ($1.object.accessibilityFrame?().midY ?? 0)
    }
    let expected = ["login", "server.calendar", "server.drive", "sharing", "server.docs", "server.notes",
                    "server.wiki", "server.mail", "server.tasks"]
    #expect(nodes.compactMap(\.id) == expected.map { "tools.inventory." + $0 })
    func spoken(_ suffix: String) throws -> String {
        let node = try #require(nodes.first { $0.id == "tools.inventory." + suffix })
        let value: (() -> Any?)? = node.object.accessibilityValue
        return value?() as? String ?? node.object.accessibilityLabel?() ?? ""
    }
    #expect(try spoken("login").contains("Manage on claude.ai"))
    #expect(try spoken("server.drive").contains("Needs sign-in on claude.ai"))
    #expect(try spoken("sharing").contains("Give to every agent"))
    #expect(try spoken("server.docs").contains("Configured"))
    #expect(try spoken("server.notes").contains("1 tool"))
    #expect(try spoken("server.mail").contains("3 tools"))
    #expect(try spoken("server.mail").contains("Also in the hub by name or address"))
}

@MainActor @Test func a4433_guidanceFollowsLiveMacAndAccountWithoutAnImplicitRead() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    var snapshot = phoneSnapshot()
    snapshot.agents = AgentSamples.agents.filter { $0.agentID == AgentKinds.claude.builtInID }
    var owner = BNOrganization()
    owner.organizationID = BastionID.make()
    owner.name = "Studio"
    owner.createdMs = 1
    owner.accounts = [.with { $0.accountID = BastionID.make(); $0.name = "First"; $0.agent = "claude" }]
    snapshot.organizations = [owner]
    snapshot.mcpServers = [hub4433("docs", .needsLogin), hub4433("docs", .failed), hub4433("mail", .needsLogin)]
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("server list received") { model.hosts.first?.toolServers?.count == 3 && model.hosts.first?.catchingUp == false }
    let machines = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let machine = try #require(machines.first)
    let sheet = PhoneToolsSheet(
        machines: machines, source: { PhoneToolsSnapshot.live(recordID: $0, model: model) },
        retry: PhoneHubRetry(model), model: model, selectedID: machine.id
    ).environment(\.scenePhase, .active)
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: .large)
    defer { window.close() }
    func ids() -> [String] {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).compactMap(\.id)
    }
    await phoneEventually("agent read available") { ids().contains("tools.inventory.read") }
    #expect(ids().count(where: { $0 == "tools.hub.login" }) == 1)
    #expect(!ids().contains(where: { $0.hasPrefix("tools.retry.") || $0.hasPrefix("tools.inventory.server.") }))
    owner.accounts = []
    try await setup.host.pushHostEvent(.with { $0.organizationUpserted = owner })
    await phoneEventually("retired account no longer available") { !ids().contains("tools.inventory.read") }
    for server in snapshot.mcpServers where server.state == .needsLogin {
        try await setup.host.pushHostEvent(.with { $0.mcpServerRemoved.id = server.serverID })
    }
    await phoneEventually("no login or duplicate remains") {
        let current = ids()
        return !current.contains("tools.hub.login") && current.contains("tools.retry." + snapshot.mcpServers[1].serverID)
    }
    #expect(await setup.host.commands.allSatisfy { if case .setPresence = $0 { true } else { false } })
}
#endif

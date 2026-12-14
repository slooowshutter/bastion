import Foundation
import Testing
@testable import BastionKit

private func settings92() -> AgentInventoryKeys {
    AgentInventoryKeys(agent: AgentKinds.claude.builtInID, account: "a", organizationID: BastionID.make(), workspaceID: "")
}

private func list92(_ keys: AgentInventoryKeys) -> BNAgentInventory {
    .with {
        $0.agent = keys.agent
        $0.account = keys.account
        $0.readMs = 1
        $0.servers = [
            .with {
                $0.name = "Calendar"; $0.transport = "http"; $0.status = "connected"; $0.toolCount = 0
                $0.urlHost = "calendar.example"; $0.copyable = true; $0.inBastion = true
                $0.plugins = ["private"]; $0.sources = ["private"]; $0.errorCode = "diagnostic"
            },
            .with {
                $0.name = "Issues"; $0.transport = "sse"; $0.status = "needs_auth"; $0.toolCount = 9
                $0.urlHost = "issues.example/private"; $0.copyable = true
            },
            .with { $0.name = "Music"; $0.status = "vendor status"; $0.transport = "unknown transport" },
        ]
    }
}

@Test func a4092_onlyExplicitHomeInventoryCanBeRequested() throws {
    let keys = settings92()
    let request = try #require(keys.homeServerRequest)
    #expect(request.refresh && request.account == "a" && request.agent == keys.agent)
    #expect(request.organizationID == keys.organizationID && request.workspaceID.isEmpty)
    var other = keys
    other.workspaceID = BastionID.make()
    #expect(other.homeServerRequest == nil)
    other.workspaceID = ""
    other.organizationID = ""
    #expect(other.homeServerRequest == nil)
    other = keys
    other.agent = ""
    #expect(other.homeServerRequest == nil)
    other = keys
    other.account = ""
    #expect(other.homeServerRequest == nil)
}

@Test func a4092_serverProjectionDropsPrivateDetailsAndUntrustedActions() throws {
    let keys = settings92()
    let inventory = list92(keys)
    let rows = try #require(keys.servers(from: inventory))
    #expect(rows == [
        BNAgentServer.with {
            $0.name = "Calendar"; $0.transport = "http"; $0.status = "connected"
            $0.urlHost = "calendar.example"; $0.copyable = true; $0.inBastion = true
        },
        BNAgentServer.with { $0.name = "Issues"; $0.transport = "sse"; $0.status = "needs_auth" },
        BNAgentServer.with { $0.name = "Music"; $0.status = "unknown" },
    ])
    let edits: [(inout BNAgentInventory) -> Void] = [
        { $0.account = "other" }, { $0.agent = "another" }, { $0.workspaceID = BastionID.make() },
        { $0.error = "private" }, { $0.readMs = 0 }, { $0.servers[0].name = "Bad\nname" },
        { $0.servers[1].name = "calendar" }, { $0.servers[1].off = true },
        { $0.servers = Array(repeating: .init(), count: Limits.inventoryItemsMax + 1) },
    ]
    for edit in edits {
        var changed = inventory
        edit(&changed)
        #expect(keys.servers(from: changed) == nil)
    }
}

@Test func a4092_pinnedInventoryCannotResumeOnAReplacementConnection() async throws {
    let keys = settings92()
    let request = try #require(keys.homeServerRequest)
    let inventory = list92(keys)
    let old = BastionID.make()
    let next = BastionID.make()
    let id = BastionID.make()
    func out(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
        ReplayLine(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
    }
    func back(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
        ReplayLine(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(BNHostMessage.with { $0.body = body }))
    }
    let hello = try out(.hello(.with { $0.protocol = Limits.protocolVersion }))
    let welcome = try back(.welcome(.with { $0.protocol = Limits.protocolVersion; $0.hostID = old }))
    let replacement = try back(.welcome(.with { $0.protocol = Limits.protocolVersion; $0.hostID = next }))
    let subscribe = try out(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name }))
    let read = try out(.command(.with { $0.commandID = id; $0.listAgentInventory = request }))
    let failure = try back(.commandResult(.with {
        $0.commandID = id; $0.error.code = .toolFailed; $0.error.message = "Private diagnostic"
    }))
    let reply = try back(.commandResult(.with { $0.commandID = id; $0.agentInventory = inventory }))
    let wire = ReplayDialer(connections: [[hello, welcome, subscribe, read],
                                          [hello, replacement, subscribe, read, failure, read, reply, read]])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let original = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.listAgentServers(keys, generation: original, expectedHostID: old)
    }
    let fresh = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.listAgentServers(keys, generation: fresh, expectedHostID: old)
    }
    do {
        _ = try await client.listAgentServers(keys, generation: fresh, expectedHostID: next)
        Issue.record("The server read ignored a refusal")
    } catch let error as CommandError {
        #expect(error.code == .toolFailed && !error.message.contains("Private diagnostic"))
    }
    let rows = try await client.listAgentServers(keys, generation: fresh, expectedHostID: next)
    #expect(rows == keys.servers(from: inventory))
    #expect(await wire.allMismatches() == [])
}

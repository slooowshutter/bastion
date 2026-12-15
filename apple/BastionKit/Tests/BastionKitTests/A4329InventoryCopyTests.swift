import Testing
@testable import BastionKit

@Test func a4329_copyNamesFollowTheHostScalarByScalar() {
    #expect(AgentInventoryReply.copyName("Node_REPL.2") == "node-repl-2")
    #expect(AgentInventoryReply.copyName("Aé") == "a-")
    #expect(AgentInventoryReply.copyName("Ae\u{301}") == "ae-")
    #expect(AgentInventoryReply.copyName("A👩‍💻") == "a---")
    for invalid in ["", "BASTION", "1password", "Éclair", "_missing"] {
        #expect(AgentInventoryReply.copyName(invalid) == nil)
    }
    let longest = String(repeating: "A", count: Limits.mcpServerNameMax - 1) + "é"
    #expect(AgentInventoryReply.copyName(longest) == String(repeating: "a", count: Limits.mcpServerNameMax - 1) + "-")
    #expect(AgentInventoryReply.copyName(longest + "x") == nil)
}

@Test func a4329_onlyTheRequestedCopyCanReturnAServer() async throws {
    let keys = AgentInventoryKeys(agent: "claude", account: "a", organizationID: BastionID.make(), workspaceID: "")
    let server = BNMcpServer.with { $0.serverID = BastionID.make(); $0.name = "node-repl" }
    let cases: [(BNAgentInventoryAction.OneOf_Action, BNCommandResult.OneOf_Result)] = [
        (.giveToEveryAgent("unrelated"), .mcpServer(server)),
        (.giveToEveryAgent("Node_REPL"), .agentInventory(.init())),
        (.giveToEveryAgent("BASTION"), .mcpServer(.with { $0.name = "bastion"; $0.serverID = server.serverID })),
        (.reconnect("node-repl"), .mcpServer(server)),
        (.signIn("node-repl"), .mcpServer(server)),
        (.pluginOff("node-repl"), .mcpServer(server)),
    ]
    func out(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
        ReplayLine(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
    }
    func back(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
        ReplayLine(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(BNHostMessage.with { $0.body = body }))
    }
    var lines = try [
        out(.hello(.with { $0.protocol = Limits.protocolVersion })),
        back(.welcome(.with { $0.protocol = Limits.protocolVersion; $0.hostID = BastionID.make() })),
        out(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name })),
    ]
    let copy = BNAgentInventoryAction.OneOf_Action.giveToEveryAgent("Node_REPL")
    for (action, result) in cases + [(copy, .mcpServer(server))] {
        let request = BNAgentInventoryAction.with {
            $0.agent = keys.agent; $0.account = keys.account; $0.organizationID = keys.organizationID; $0.action = action
        }
        let id = BastionID.make()
        lines.append(try out(.command(.with { $0.commandID = id; $0.agentInventoryAction = request })))
        lines.append(try back(.commandResult(.with { $0.commandID = id; $0.result = result })))
    }
    let wire = ReplayDialer(connections: [lines])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    _ = try await ready91(client)
    for (action, _) in cases {
        await #expect(throws: CommandError.self) { try await client.agentInventoryAction(keys, action) }
    }
    guard case .server(let returned) = try await client.agentInventoryAction(keys, copy) else {
        Issue.record("Expected the matching copy")
        return
    }
    #expect(returned == server)
    #expect(await wire.allMismatches().isEmpty)
}

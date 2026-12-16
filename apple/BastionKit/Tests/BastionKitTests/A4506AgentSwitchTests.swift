import Foundation
import Testing
@testable import BastionKit

private struct Switch4506 {
    let host = BastionID.make()
    let name = "plugin:work:Café"
    var keys = AgentInventoryKeys(agent: "custom-claude", account: "b", organizationID: BastionID.make(), workspaceID: BastionID.make())

    func inventory(off: Bool) -> BNAgentInventory {
        .with {
            $0.agent = keys.agent
            $0.account = keys.account
            $0.workspaceID = keys.workspaceID
            $0.readMs = 1
            $0.servers = [
                .with { $0.name = name; $0.off = off; $0.status = off ? "off" : "configured"; $0.sources = ["plugin"] },
                .with { $0.name = "Other"; $0.status = "connected" }
            ]
            $0.plugins = [.with { $0.id = "work@studio" }]
        }
    }

    func session(_ replies: [BNCommandResult.OneOf_Result]) throws -> [ReplayLine] {
        func send(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
            .init(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
        }
        func back(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
            .init(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(BNHostMessage.with { $0.body = body }))
        }
        var frames = try [
            send(.hello(.with { $0.protocol = Limits.protocolVersion })),
            back(.welcome(.with { $0.protocol = Limits.protocolVersion; $0.hostID = host })),
            send(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name }))
        ]
        let id = BastionID.make()
        let write = try send(.command(.with { $0.commandID = id; $0.agentInventoryAction = .init() }))
        for reply in replies {
            frames.append(write)
            frames.append(try back(.commandResult(.with { $0.commandID = id; $0.result = reply })))
        }
        frames.append(write)
        return frames
    }

    func commands(_ wire: ReplayDialer) async throws -> [BNAgentInventoryAction] {
        #expect(await wire.allMismatches().isEmpty)
        return try await wire.clientFramesByConnection().joined().compactMap { frame in
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame),
                  case .command(let command) = packet.body else { return nil }
            return command.agentInventoryAction
        }
    }
}

@Test(arguments: [true, false])
func a4506_switchesKeepTheWholeReviewedInventory(_ workspace: Bool) async throws {
    var fixture = Switch4506()
    if !workspace { fixture.keys.workspaceID = "" }
    let off = fixture.inventory(off: true), on = fixture.inventory(off: false)
    let wire = ReplayDialer(connections: [try fixture.session([.agentInventory(off), .agentInventory(on)])])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "test"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let keys = fixture.keys, host = workspace ? fixture.host : nil
    for name in ["", " ", "invalid\nrow", "path/private"] {
        await #expect(throws: CommandError.self) {
            try await client.switchAgentServer(keys, name: name, off: true, generation: generation, expectedHostID: host)
        }
    }
    #expect(try await fixture.commands(wire).isEmpty)
    for inventory in [off, on] {
        let result = try await client.switchAgentServer(
            keys, name: fixture.name, off: inventory.servers[0].off, generation: generation, expectedHostID: host)
        #expect(result == inventory)
    }
    let commands = try await fixture.commands(wire)
    #expect(commands.map(\.action) == [.serverOff(fixture.name), .serverOn(fixture.name)])
    #expect(commands.allSatisfy {
        $0.agent == keys.agent && $0.account == keys.account && $0.workspaceID == keys.workspaceID && $0.organizationID == keys.organizationID
    })
}

@Test func a4506_onlyTheExactKnownRowInACompleteReplyCanConfirm() async throws {
    let fixture = Switch4506()
    let unknown = try BNAgentInventory(serializedBytes: [UInt8(0xf8), 0x07, 0x01]).unknownFields
    let changes: [(inout BNAgentInventory) -> Void] = [
        { $0.agent = "other" }, { $0.account = "a" }, { $0.workspaceID = "" }, { $0.readMs = 0 },
        { $0.error = "private" }, { $0.unknownFields = unknown }, { $0.plugins[0].unknownFields = unknown },
        { $0.servers[0].unknownFields = unknown }, { $0.servers[0].name = "plugin:work:Cafe\u{301}" },
        { $0.servers[1].name = fixture.name.uppercased() }, { $0.servers.removeFirst() },
        { $0.servers[0].status = "unknown" }, { $0.servers[0].off = false }
    ]
    var replies: [BNCommandResult.OneOf_Result] = [
        .done(.init()), .error(.with { $0.message = "private"; $0.code = .toolFailed }),
        .agentInventory(fixture.inventory(off: false))
    ]
    for change in changes {
        var inventory = fixture.inventory(off: true)
        change(&inventory)
        replies.append(.agentInventory(inventory))
    }
    let wire = ReplayDialer(connections: [try fixture.session(replies)])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "test"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    for _ in replies {
        do {
            _ = try await client.switchAgentServer(
                fixture.keys, name: fixture.name, off: true, generation: generation, expectedHostID: fixture.host)
            Issue.record("Confirmed an unverified switch")
        } catch let error as CommandError {
            #expect(!error.message.contains("private"))
        }
    }
    #expect(try await fixture.commands(wire).count == replies.count)
}

@Test func a4506_aDroppedCommandNeverReplaysEvenOnTheSameMac() async throws {
    let fixture = Switch4506()
    let wire = ReplayDialer(connections: [
        try fixture.session([]), try fixture.session([.agentInventory(fixture.inventory(off: true))])
    ])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "test"))
    await client.start()
    defer { Task { await client.stop() } }
    func apply(_ generation: Int, _ host: String) async throws -> BNAgentInventory {
        try await client.switchAgentServer(fixture.keys, name: fixture.name, off: true, generation: generation, expectedHostID: host)
    }
    let old = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await apply(old, fixture.host) }
    let new = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await apply(old, fixture.host) }
    await #expect(throws: ConnectionError.stopped) { try await apply(new, BastionID.make()) }
    #expect(try await fixture.commands(wire).count == 1)
    #expect(try await apply(new, fixture.host) == fixture.inventory(off: true))
    #expect(try await fixture.commands(wire).count == 2)
}

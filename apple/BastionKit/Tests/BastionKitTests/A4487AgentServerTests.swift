import Foundation
import Testing
@testable import BastionKit

private struct Switch4487 {
    let keys = AgentInventoryKeys(agent: AgentKinds.claude.builtInID, account: "work",
                                  organizationID: BastionID.make(), workspaceID: "")
    let host = BastionID.make()
    let row = BNAgentServer.with { $0.name = "Café"; $0.status = "connected"; $0.toolCount = 2 }

    func inventory(off: Bool) -> BNAgentInventory {
        .with {
            $0.agent = keys.agent
            $0.account = keys.account
            $0.readMs = 1
            $0.servers = [row, .with { $0.name = "Other"; $0.status = "failed" }]
            if off {
                $0.servers[0].status = "off"
                $0.servers[0].off = true
            }
            $0.servers[0].sources = ["private"]
            $0.servers[1].plugins = ["private"]
            $0.servers[1].errorCode = "private"
            $0.servers[1].transport = "http"
            $0.servers[1].urlHost = "service.example/private"
        }
    }

    func session(_ replies: [BNCommandResult.OneOf_Result], on mac: String? = nil) throws -> [ReplayLine] {
        func out(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
            ReplayLine(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
        }
        func back(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
            ReplayLine(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(BNHostMessage.with { $0.body = body }))
        }
        let id = BastionID.make()
        let command = try out(.command(.with { $0.commandID = id; $0.agentInventoryAction = .init() }))
        var frames = try [
            out(.hello(.with { $0.protocol = Limits.protocolVersion })),
            back(.welcome(.with { $0.protocol = Limits.protocolVersion; $0.hostID = mac ?? host })),
            out(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name }))
        ]
        for reply in replies {
            frames.append(command)
            frames.append(try back(.commandResult(.with { $0.commandID = id; $0.result = reply })))
        }
        // An extra command keeps a live recording open or drops the first request of an empty one.
        frames.append(command)
        return frames
    }

    func sent(_ wire: ReplayDialer) async throws -> [BNAgentInventoryAction] {
        var requests = [BNAgentInventoryAction]()
        for frames in await wire.clientFramesByConnection() {
            for frame in frames {
                guard case .message(let packet) = try FrameCodec.decodeFromClient(frame),
                      case .command(let command) = packet.body else { continue }
                guard case .agentInventoryAction(let action) = command.body else {
                    Issue.record("Unexpected command")
                    continue
                }
                requests.append(action)
            }
        }
        #expect(await wire.allMismatches().isEmpty)
        return requests
    }
}

@Test func a4487_onlyTheReviewedHomeServerCanBeSwitchedAndBothRepliesAreProjected() async throws {
    let sample = Switch4487()
    let wire = ReplayDialer(connections: [try sample.session([
        .agentInventory(sample.inventory(off: true)), .agentInventory(sample.inventory(off: false))
    ])])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    func turnOff(_ row: BNAgentServer, using keys: AgentInventoryKeys) async throws -> [BNAgentServer] {
        try await client.setAgentServer(keys, server: row, off: true, generation: generation, expectedHostID: sample.host)
    }
    let edits: [(inout BNAgentServer) -> Void] = [
        { $0.name = "" }, { $0.name = "Bad\nname" }, { $0.name = "Untrimmed " },
        { $0.name = "server.example/private" }, { $0.status = "unknown" }, { $0.status = "off" },
        { $0.plugins = ["private"] }, { $0.errorCode = "private" }, { $0.off = true; $0.status = "off"; $0.toolCount = 0 }
    ]
    for edit in edits {
        var row = sample.row
        edit(&row)
        await #expect(throws: CommandError.self) { try await turnOff(row, using: sample.keys) }
    }
    var other = sample.keys
    other.workspaceID = BastionID.make()
    await #expect(throws: CommandError.self) { try await turnOff(sample.row, using: other) }
    #expect(try await sample.sent(wire).isEmpty)

    let disabled = try await turnOff(sample.row, using: sample.keys)
    let second = BNAgentServer.with { $0.name = "Other"; $0.status = "failed"; $0.transport = "http" }
    let first = BNAgentServer.with { $0.name = sample.row.name; $0.status = "off"; $0.off = true }
    #expect(disabled == [first, second])
    let selected = try #require(disabled.first)
    let enabled = try await client.setAgentServer(sample.keys, server: selected, off: false,
                                                  generation: generation, expectedHostID: sample.host)
    #expect(enabled == [sample.row, second])

    var expected = BNAgentInventoryAction()
    expected.organizationID = sample.keys.organizationID
    expected.agent = sample.keys.agent
    expected.account = sample.keys.account
    expected.serverOff = sample.row.name
    var reverse = expected
    reverse.serverOn = sample.row.name
    #expect(try await sample.sent(wire) == [expected, reverse])
}

@Test func a4487_wrongStateIdentityAndRefusalNeverConfirmOrLeakDiagnostics() async throws {
    let sample = Switch4487()
    let edits: [(inout BNAgentInventory) -> Void] = [
        { $0.account = "personal" }, { $0.agent = "other" }, { $0.workspaceID = BastionID.make() },
        { $0.servers[0].name = "Cafe\u{301}" }, { $0.servers[0].name = "Other name" },
        { $0.servers[1].name = "CAFÉ" }, { $0.servers.removeFirst() }, { $0.error = "private" },
        { $0.servers[0].status = "connected" }
    ]
    var replies: [BNCommandResult.OneOf_Result] = [
        .done(.init()), .agentInventory(sample.inventory(off: false)),
        .error(.with { $0.code = .toolFailed; $0.message = "private" })
    ]
    for edit in edits {
        var report = sample.inventory(off: true)
        edit(&report)
        replies.append(.agentInventory(report))
    }
    let wire = ReplayDialer(connections: [try sample.session(replies)])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    for reply in replies {
        do {
            _ = try await client.setAgentServer(sample.keys, server: sample.row, off: true,
                                                 generation: generation, expectedHostID: sample.host)
            Issue.record("Accepted an unverified server switch")
        } catch let error as CommandError {
            #expect(!error.message.contains("private"))
            if case .error = reply { #expect(error.code == .toolFailed) }
        }
    }
    #expect(try await sample.sent(wire).count == replies.count)
}

@Test func a4487_aDroppedSwitchCannotFollowAnotherMacOrGeneration() async throws {
    let sample = Switch4487()
    let replacement = BastionID.make()
    let wire = ReplayDialer(connections: [
        try sample.session([]),
        try sample.session([.agentInventory(sample.inventory(off: true))], on: replacement)
    ])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    func apply(_ generation: Int, _ host: String) async throws -> [BNAgentServer] {
        try await client.setAgentServer(sample.keys, server: sample.row, off: true,
                                        generation: generation, expectedHostID: host)
    }
    let original = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await apply(original, sample.host) }
    let fresh = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await apply(original, replacement) }
    await #expect(throws: ConnectionError.stopped) { try await apply(fresh, sample.host) }
    #expect(try await sample.sent(wire).count == 1)
    let switched = try await apply(fresh, replacement)
    #expect(switched.first?.off == true)
    #expect(try await sample.sent(wire).count == 2)
}

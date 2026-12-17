import Foundation
import Testing
@testable import BastionKit

private struct Copy4644 {
    let host = BastionID.make()
    let revision = BastionID.make()
    let serverID = BastionID.make()
    let owner = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.name = "Studio"
        $0.createdMs = 17
        $0.accounts = [.with { $0.agent = "claude"; $0.name = "Work"; $0.accountID = BastionID.make() }]
    }
    let server = BNAgentServer.with {
        $0.name = "Café Docs"
        $0.transport = "http"
        $0.urlHost = "docs.example.test"
        $0.status = "connected"
        $0.copyable = true
        $0.sources = ["user"]
    }
    var keys: AgentInventoryKeys {
        AgentInventoryKeys(agent: "claude", account: "Work", organizationID: owner.organizationID, workspaceID: "")
    }

    func review() throws -> BNCheckAgentServerCopy {
        try #require(CheckedServerCopy.request(keys, server: server, organization: owner))
    }

    func result(confirmed: Bool = false) throws -> BNCommandResult {
        var reply = BNCommandResult()
        reply.agentServerCopy.target = try review()
        reply.agentServerCopy.revision = revision
        reply.agentServerCopy.hubName = "caf--docs"
        if confirmed {
            reply.agentServerCopy.target.expectedRevision = revision
            reply.agentServerCopy.serverID = serverID
        }
        return reply
    }

    func session(
        _ replies: [BNCommandResult], version: UInt32 = Limits.protocolVersion, capability: Bool = true,
        secondOwner: Bool = false, replaceDuringLast: Bool = false
    ) throws -> [ReplayLine] {
        func out(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
            .init(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
        }
        func back(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
            .init(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(BNHostMessage.with { $0.body = body }))
        }
        var reset = BNResumeReset()
        reset.handle = 1
        reset.epoch = 1
        reset.host.snapshot.supportsCheckedServerCopy = capability
        reset.host.snapshot.agents = AgentSamples.agents
        reset.host.snapshot.organizations = secondOwner ? [owner, owner] : [owner]
        let id = BastionID.make()
        let command = try out(.command(.with { $0.commandID = id; $0.checkAgentServerCopy = .init() }))
        var session = try [
            out(.hello(.with { $0.protocol = Limits.protocolVersion })),
            back(.welcome(.with { $0.protocol = version; $0.hostID = host })),
            out(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name })),
            back(.resumeReset(reset))
        ]
        for (index, reply) in replies.enumerated() {
            session.append(command)
            if replaceDuringLast, index == replies.count - 1 {
                var changed = owner
                changed.accounts[0].accountID = BastionID.make()
                session.append(try back(.hostEvent(.with { $0.handle = 1; $0.seq = 1; $0.organizationUpserted = changed })))
            }
            var result = reply
            result.commandID = id
            session.append(try back(.commandResult(result)))
        }
        session.append(command)
        return session
    }

    func ready(_ client: Connection, supported: Bool = true) async throws -> Int {
        for await event in client.events {
            if case .host(let message) = event, case .resumeReset = message.body {
                #expect(message.resumeReset.host.snapshot.supportsCheckedServerCopy == supported)
                break
            }
        }
        return try #require(await client.chatActionGeneration)
    }

    func sent(_ wire: ReplayDialer) async throws -> [BNCheckAgentServerCopy] {
        #expect(await wire.allMismatches().isEmpty)
        return try await wire.clientFramesByConnection().joined().compactMap { frame in
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame),
                  case .command(let command) = packet.body else { return nil }
            guard case .checkAgentServerCopy(let request) = command.body else {
                Issue.record("Unexpected command instead of checked copy")
                return nil
            }
            return request
        }
    }
}

@Test func a4644_requiresOneUnambiguousHomeAccountAndAnEligiblePublicHTTPServer() throws {
    let sample = Copy4644()
    let unknown = try BNAgentServer(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    let request = try sample.review()
    #expect(request.expectedRevision.isEmpty && request.organizationCreatedMs == sample.owner.createdMs)
    #expect(request.name == sample.server.name && request.account == sample.keys.account)
    #expect(request.status == sample.server.status && request.urlHost == sample.server.urlHost)
    let invalid: [(inout BNAgentServer) -> Void] = [
        { $0.transport = "stdio" }, { $0.copyable = false }, { $0.name = "Bastion" }, { $0.name = "name/part" },
        { $0.errorCode = "code" }, { $0.plugins = ["plugin"] }, { $0.name = "user@example" },
        { $0.unknownFields = unknown }, { $0.status = "off"; $0.off = true }, { $0.status = "failed" },
        { $0.status = "unknown" }, { $0.status = "needs_auth" }, { $0.inBastion = true }
    ]
    for edit in invalid {
        var server = sample.server
        edit(&server)
        #expect(CheckedServerCopy.request(sample.keys, server: server, organization: sample.owner) == nil)
    }
    for host in ["", "127.0.0.1", "host", "a.local", "a.localhost", "a.home.arpa", "a.corp", "-a.example",
                 "a.123", "a.local:443", "a..example", "a.example.", "a.test/path", "a.test?query", "a@b.test"] {
        var server = sample.server
        server.urlHost = host
        #expect(CheckedServerCopy.request(sample.keys, server: server, organization: sample.owner) == nil)
    }
    let invalidOwners: [(inout BNOrganization) -> Void] = [
        { $0.organizationID = BastionID.make() }, { $0.createdMs = 0 }, { $0.createdMs = .max },
        { $0.accounts[0].unknownFields = unknown }, { $0.accounts[0].name = "work" }, { $0.accounts = [] },
        { $0.accounts = $0.accounts + $0.accounts }
    ]
    for edit in invalidOwners {
        var owner = sample.owner
        edit(&owner)
        #expect(CheckedServerCopy.request(sample.keys, server: sample.server, organization: owner) == nil)
    }
    var keys = sample.keys
    keys.workspaceID = BastionID.make()
    #expect(CheckedServerCopy.request(keys, server: sample.server, organization: sample.owner) == nil)
    keys = sample.keys
    keys.agent = "other"
    #expect(CheckedServerCopy.request(keys, server: sample.server, organization: sample.owner) == nil)
}

@Test func a4644_checkedConfirmationIsSingleUseAndOnlyThePublicIdentityIsSent() async throws {
    let sample = Copy4644()
    let reviewReply = try sample.result()
    let receipt = try sample.result(confirmed: true)
    let wire = ReplayDialer(connections: [try sample.session([reviewReply, receipt])])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await sample.ready(client)
    let request = try sample.review()
    await #expect(throws: CommandError.self) { try await client.run(.checkAgentServerCopy(request)) }
    await #expect(throws: ConnectionError.stopped) {
        try await client.reviewServerCopy(request, generation: generation, expectedHostID: BastionID.make())
    }
    let wait = AsyncStream<Void>.makeStream()
    let cancelled = Task {
        for await _ in wait.stream { break }
        return try await client.reviewServerCopy(request, generation: generation, expectedHostID: sample.host)
    }
    cancelled.cancel()
    wait.continuation.finish()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    let badRequests: [(inout BNCheckAgentServerCopy) -> Void] = [
        { $0.expectedRevision = sample.revision }, { $0.organizationCreatedMs += 1 }, { $0.account = "Other" },
        { $0.name = "a/b" }, { $0.agent = "other" }, { $0.status = "failed" }
    ]
    for edit in badRequests {
        var bad = request
        edit(&bad)
        await #expect(throws: CommandError.self) {
            try await client.reviewServerCopy(bad, generation: generation, expectedHostID: sample.host)
        }
    }
    #expect(try await sample.sent(wire).isEmpty)
    let review = try await client.reviewServerCopy(request, generation: generation, expectedHostID: sample.host)
    #expect(review.request == request && review.revision == sample.revision && review.hubName == "caf--docs")
    #expect(try await sample.sent(wire) == [request])
    let id = try await client.confirmServerCopy(review, generation: generation, expectedHostID: sample.host)
    #expect(id == sample.serverID)
    await #expect(throws: ConnectionError.stopped) {
        try await client.confirmServerCopy(review, generation: generation, expectedHostID: sample.host)
    }
    var expected = request
    expected.expectedRevision = sample.revision
    #expect(try await sample.sent(wire) == [request, expected])

    let command = BNCommand.with { $0.checkAgentServerCopy = expected }
    let outgoing = BNClientMessage.with { $0.command = command }
    let incoming = BNHostMessage.with { $0.commandResult = receipt }
    let packets: [Any] = [review, expected, command, command.body as Any, outgoing, outgoing.body as Any,
                          receipt.agentServerCopy, receipt, receipt.result as Any, incoming, incoming.body as Any]
    for packet in packets {
        var text = ""
        dump(packet, to: &text)
        text += String(describing: packet) + String(reflecting: packet)
        if text.contains(sample.revision) || text.contains(sample.server.urlHost) || text.contains(sample.serverID) {
            Issue.record("Checked copy content appeared in diagnostics")
        }
    }
}

@Test func a4644_noUnknownOrChangedCopyReceiptCanConfirm() async throws {
    let sample = Copy4644()
    let request = try sample.review()
    let unknown = try BNCommandResult(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    let mutations: [(inout BNCommandResult) -> Void] = [
        { $0.unknownFields = unknown }, { $0.agentServerCopy.unknownFields = unknown },
        { $0.agentServerCopy.target.unknownFields = unknown }, { $0.agentServerCopy.target.name = "Cafe\u{301} Docs" },
        { $0.agentServerCopy.target.agent = "codex" }, { $0.agentServerCopy.target.status = "configured" },
        { $0.agentServerCopy.target.account = "other" }, { $0.agentServerCopy.target.organizationCreatedMs += 1 },
        { $0.agentServerCopy.target.organizationID = BastionID.make() }, { $0.agentServerCopy.target.urlHost = "other.test" },
        { $0.agentServerCopy.target.expectedRevision = BastionID.make() }, { $0.agentServerCopy.hubName = "other" },
        { $0.agentServerCopy.serverID = "" }, { $0.agentServerCopy.revision = BastionID.make() }, { $0.done = .init() }
    ]
    var replies: [BNCommandResult] = [.with { $0.error.code = .toolFailed; $0.error.message = "private" }]
    var early = try sample.result()
    early.agentServerCopy.serverID = sample.serverID
    replies.append(early)
    for edit in mutations {
        replies.append(try sample.result())
        var bad = try sample.result(confirmed: true)
        edit(&bad)
        replies.append(bad)
    }
    let wire = ReplayDialer(connections: [try sample.session(replies)])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await sample.ready(client)
    func read() async throws -> CheckedServerCopy.Review {
        try await client.reviewServerCopy(request, generation: generation, expectedHostID: sample.host)
    }
    do {
        _ = try await read()
        Issue.record("A refused review was accepted")
    } catch let error as CommandError {
        #expect(error.code == .toolFailed && !error.message.contains("private"))
    }
    await #expect(throws: CommandError.self) { try await read() }
    for _ in mutations {
        let review = try await read()
        await #expect(throws: CommandError.self) {
            try await client.confirmServerCopy(review, generation: generation, expectedHostID: sample.host)
        }
    }
    #expect(try await sample.sent(wire).count == replies.count)
}

@Test func a4644_onlyAdvertisedCurrentSingleOwnerHostsCanReview() async throws {
    let sample = Copy4644()
    var work = WorkState()
    for supported in [true, false] {
        var host = BNHostMessage()
        host.resumeReset.host.snapshot.supportsCheckedServerCopy = supported
        #expect(WorkStore.reduce(&work, host))
        #expect(work.supportsCheckedServerCopy == supported)
    }
    let request = try sample.review()
    let sessions = try [sample.session([], version: Limits.protocolVersionMin), sample.session([], capability: false),
                        sample.session([], secondOwner: true)]
    for (index, session) in sessions.enumerated() {
        let wire = ReplayDialer(connections: [session])
        let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
        await client.start()
        defer { Task { await client.stop() } }
        let generation = try await sample.ready(client, supported: index == 2)
        await #expect(throws: CommandError.self) {
            try await client.reviewServerCopy(request, generation: generation, expectedHostID: sample.host)
        }
        #expect(try await sample.sent(wire).isEmpty)
    }
}

@Test func a4644_disconnectNeverReplaysAndChangedOwnershipRetiresAResponse() async throws {
    let sample = Copy4644()
    let request = try sample.review()
    let wire = ReplayDialer(connections: try [
        sample.session([sample.result()]),
        sample.session([sample.result(), sample.result(confirmed: true)], replaceDuringLast: true)
    ])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let first = try await sample.ready(client)
    let old = try await client.reviewServerCopy(request, generation: first, expectedHostID: sample.host)
    await #expect(throws: ConnectionError.stopped) {
        try await client.confirmServerCopy(old, generation: first, expectedHostID: sample.host)
    }
    let next = try await sample.ready(client)
    #expect(next != first)
    for generation in [first, next] {
        await #expect(throws: ConnectionError.stopped) {
            try await client.confirmServerCopy(old, generation: generation, expectedHostID: sample.host)
        }
    }
    #expect(try await sample.sent(wire).count == 2)
    let fresh = try await client.reviewServerCopy(request, generation: next, expectedHostID: sample.host)
    await #expect(throws: ConnectionError.stopped) {
        try await client.confirmServerCopy(fresh, generation: next, expectedHostID: sample.host)
    }
    #expect(try await sample.sent(wire).count == 4)
}

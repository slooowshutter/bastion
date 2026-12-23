import Foundation
import Testing
@testable import BastionKit

private struct Repository4641 {
    let host = BastionID.make()
    let clone = BNCommand.OneOf_Body.cloneProject(.with {
        $0.gitLoginID = BastionID.make()
        $0.organizationID = BastionID.make()
        $0.repo = "Studio/Project"
    })

    func send(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
        .init(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
    }

    func receive(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
        .init(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(BNHostMessage.with { $0.body = body }))
    }

    func start(_ version: UInt32 = Limits.protocolVersion) throws -> [ReplayLine] {
        try [
            send(.hello(.with { $0.protocol = Limits.protocolVersion })),
            receive(.welcome(.with { $0.protocol = version; $0.hostID = host })),
            send(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name }))
        ]
    }

    func request(_ body: BNCommand.OneOf_Body) throws -> ReplayLine {
        try send(.command(.with { $0.commandID = BastionID.make(); $0.body = body }))
    }

    func answer(_ result: BNCommandResult.OneOf_Result) throws -> ReplayLine {
        try receive(.commandResult(.with { $0.commandID = BastionID.make(); $0.result = result }))
    }

    func sent(_ wire: ReplayDialer) async throws -> [BNCommand] {
        #expect(await wire.allMismatches().isEmpty)
        return try await wire.clientFramesByConnection().joined().compactMap { frame in
            guard case .message(let message) = try FrameCodec.decodeFromClient(frame),
                  case .command(let command) = message.body else { return nil }
            return command
        }
    }
}

@Test(arguments: [Limits.protocolVersionMin, Limits.protocolVersion])
func a4641_projectSheetKeepsCloneProgressIDsAndTypedHostErrors(_ version: UInt32) async throws {
    let f = Repository4641()
    let owner = organization91()
    let login = BNGitLogin.with { $0.gitLoginID = BastionID.make(); $0.name = "Studio" }
    let project = BNProject.with { $0.projectID = BastionID.make(); $0.organizationID = owner.organizationID }
    let steps: [(BNCommand.OneOf_Body, BNCommandResult.OneOf_Result)] = [
        (.listFolder(.init()), .folder(.init())),
        (.openProject(.with { $0.organizationID = owner.organizationID }), .project(project)),
        (.createGitLogin(.with { $0.name = login.name }), .gitLogin(login)),
        (.updateOrganization(.with { $0.organization = owner }), .organization(owner)),
        (.listRepos(.with { $0.gitLoginID = login.gitLoginID }), .repos(.init())),
        (f.clone, .project(project)),
        (.createProject(.with { $0.name = "Project" }), .error(.with { $0.code = .alreadyExists; $0.message = "Choose another name." }))
    ]
    var lines = try f.start(version)
    for (body, answer) in steps { lines += try [f.request(body), f.answer(answer)] }
    lines.append(try f.request(f.clone))
    let wire = ReplayDialer(connections: [lines])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    var commands = [BNCommand]()
    for (body, answer) in steps {
        let id = BastionID.make()
        commands.append(.with { $0.commandID = id; $0.body = body })
        let result = try await client.runRepositoryCommand(body, id: id, generation: generation, expectedHostID: f.host)
        #expect(result.commandID == id)
        #expect(result.result == answer)
    }
    #expect(try await f.sent(wire) == commands)
}

@Test func a4641_lostCloneReceiptDoesNotResendOnReconnect() async throws {
    let f = Repository4641()
    let request = try f.request(f.clone)
    let wire = ReplayDialer(connections: [
        try f.start() + [request],
        try f.start() + [request, f.answer(.project(.init())), request]
    ])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    func clone(_ generation: Int, _ host: String, _ id: String) async throws -> BNCommandResult {
        try await client.runRepositoryCommand(f.clone, id: id, generation: generation, expectedHostID: host)
    }
    let first = try await ready91(client)
    let id = BastionID.make()
    for wrong in ["", BastionID.make(), f.host + " "] {
        await #expect(throws: ConnectionError.stopped) { try await clone(first, wrong, id) }
    }
    await #expect(throws: CommandError.self) { try await clone(first, f.host, "invalid") }
    await #expect(throws: CommandError.self) {
        try await client.runRepositoryCommand(.createWorkspace(.init()), id: id, generation: first, expectedHostID: f.host)
    }
    let gate = AsyncStream<Void>.makeStream()
    let cancelled = Task {
        for await _ in gate.stream {}
        return try await client.runRepositoryCommand(f.clone, id: id, generation: first, expectedHostID: f.host)
    }
    cancelled.cancel()
    gate.continuation.finish()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(try await f.sent(wire).isEmpty)
    await #expect(throws: ConnectionError.stopped) { try await clone(first, f.host, id) }
    let next = try await ready91(client)
    let newID = BastionID.make()
    await #expect(throws: ConnectionError.stopped) { try await clone(first, f.host, newID) }
    #expect(try await f.sent(wire).map(\.commandID) == [id])
    let reply = try await clone(next, f.host, newID)
    #expect(reply.commandID == newID)
    #expect(try await f.sent(wire).map(\.commandID) == [id, newID])
}

@Test func a4641_duplicateIDDoesNotReplaceALiveWaiterAndCancelledRepliesAreDiscarded() async throws {
    let f = Repository4641()
    let request = try f.request(f.clone)
    // The cancelled clone's reply arrives only after the next request.
    let lines = try f.start() + [request, request, f.answer(.project(.init())), f.answer(.error(.with {
        $0.code = .failedPrecondition
    })), request]
    let wire = ReplayDialer(connections: [lines])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let id = BastionID.make()
    let pending = Task {
        try await client.runRepositoryCommand(f.clone, id: id, generation: generation, expectedHostID: f.host)
    }
    let end = ContinuousClock.now.advanced(by: .seconds(Limits.handshakeTimeout))
    while try await f.sent(wire).isEmpty && ContinuousClock.now < end { await Task.yield() }
    let sent = try await f.sent(wire)
    try #require(sent.map(\.commandID) == [id])
    await #expect(throws: CommandError.self) {
        try await client.runRepositoryCommand(f.clone, id: id, generation: generation, expectedHostID: f.host)
    }
    pending.cancel()
    await #expect(throws: CancellationError.self) { try await pending.value }
    let next = BastionID.make()
    let reply = try await client.runRepositoryCommand(f.clone, id: next, generation: generation, expectedHostID: f.host)
    #expect(reply.error.code == .failedPrecondition)
    #expect(try await f.sent(wire).map(\.commandID) == [id, next])
}

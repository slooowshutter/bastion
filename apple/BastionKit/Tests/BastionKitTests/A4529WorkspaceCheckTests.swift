import Foundation
import Testing
@testable import BastionKit

private struct Check4529: Sendable {
    let host = BastionID.make()
    let marker = UUID().uuidString
    let owner: BNOrganization
    let project: BNProject
    let workspace: BNWorkspace
    let branch: BranchHistory.Request
    let run: WorkspaceRunRequest
    let commits: BNBranchCommits

    init() throws {
        let owner = organization91()
        let project = BNProject.with {
            $0.organizationID = owner.organizationID
            $0.projectID = BastionID.make()
            $0.createdMs = 2
            $0.kind = .git
            $0.originURL = "https://example.test/Studio/Project.git"
            $0.settings.baseBranch = "café"
        }
        let workspace = BNWorkspace.with {
            $0.workspaceID = BastionID.make()
            $0.projectID = project.projectID
            $0.createdMs = 3
            $0.state = .ready
            $0.branch = "work/café"
            $0.portBase = 8090
        }
        let branch = try #require(BranchHistory.Request(workspace: workspace, project: project))
        self.owner = owner
        self.workspace = workspace
        self.project = project
        self.branch = branch
        let line = "echo café " + marker
        run = try #require(WorkspaceRunRequest(workspace: workspace, project: project, organization: owner, command: line))
        commits = .with {
            $0.target = branch.target
            $0.head = String(repeating: "a", count: 40)
            $0.base = String(repeating: "b", count: 40)
        }
    }

    var check: BNCheckWorkspaceCommand {
        .with { $0.run = run.target; $0.head = commits.head; $0.base = commits.base }
    }

    func send(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
        .init(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
    }

    func receive(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
        .init(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(BNHostMessage.with { $0.body = body }))
    }

    func submit() throws -> ReplayLine {
        try send(.command(.with { $0.commandID = BastionID.make(); $0.checkWorkspaceCommand = check }))
    }

    func result(_ reply: BNCommandResult) throws -> ReplayLine {
        var result = reply
        result.commandID = BastionID.make()
        return try receive(.commandResult(result))
    }

    func session(_ answers: [BNCommandResult] = [], version: UInt32 = Limits.protocolVersion) throws -> [ReplayLine] {
        var lines = try [
            send(.hello(.with { $0.protocol = Limits.protocolVersion })),
            receive(.welcome(.with { $0.protocol = version; $0.hostID = host })),
            send(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name })),
            send(.command(.with { $0.commandID = BastionID.make(); $0.readBranchCommits = branch.target })),
            result(.with { $0.branchCommits = commits })
        ]
        for reply in answers {
            lines += try [submit(), result(reply)]
        }
        lines.append(try submit())
        return lines
    }

    func connect(_ wire: ReplayDialer) async throws -> (Connection, Int) {
        let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
        await client.start()
        return (client, try await ready91(client))
    }

    func commands(_ wire: ReplayDialer) async throws -> [BNCommand] {
        #expect(await wire.allMismatches().isEmpty)
        return try await wire.clientFramesByConnection().joined().compactMap { frame in
            guard case .message(let message) = try FrameCodec.decodeFromClient(frame),
                  case .command(let command) = message.body else { return nil }
            return command
        }
    }
}

@Test func a4529_aCheckRequiresTheSameConnectionAndExactBranchBytes() async throws {
    let f = try Check4529()
    let wire = ReplayDialer(connections: [try f.session([.with { $0.done = .init() }])])
    let (client, generation) = try await f.connect(wire)
    defer { Task { await client.stop() } }
    let history = try await client.branchHistory(f.branch, generation: generation, expectedHostID: f.host)
    func check(_ request: WorkspaceRunRequest, _ report: BranchHistory, _ host: String) async throws {
        try await client.checkWorkspaceCommand(request, against: report, generation: generation, expectedHostID: host)
    }
    await #expect(throws: CommandError.self) { try await client.run(.checkWorkspaceCommand(f.check)) }
    await #expect(throws: ConnectionError.stopped) { try await check(f.run, history, BastionID.make()) }
    let unbound = try #require(try BranchHistory(f.commits, request: f.branch, hostID: f.host))
    #expect(unbound == history)
    await #expect(throws: ConnectionError.stopped) { try await check(f.run, unbound, f.host) }
    let (other, next) = try await f.connect(ReplayDialer(connections: [try f.session()]))
    defer { Task { await other.stop() } }
    let identical = try await other.branchHistory(f.branch, generation: next, expectedHostID: f.host)
    #expect(identical == history && generation == next)
    await #expect(throws: ConnectionError.stopped) { try await check(f.run, identical, f.host) }
    let changes: [(inout BNWorkspace, inout BNProject) -> Void] = [
        { space, _ in space.branch = "work/cafe\u{301}" }, { _, project in project.settings.baseBranch = "cafe\u{301}" },
        { space, _ in space.createdMs += 1 }, { space, _ in space.workspaceID = BastionID.make() }
    ]
    for change in changes {
        var space = f.workspace, project = f.project
        change(&space, &project)
        let changed = try #require(WorkspaceRunRequest(workspace: space, project: project, organization: f.owner, command: f.run.target.command))
        await #expect(throws: CommandError.self) { try await check(changed, history, f.host) }
    }
    #expect(try await f.commands(wire).map(\.body) == [.readBranchCommits(f.branch.target)])
    try await check(f.run, history, f.host)
    let sent = try await f.commands(wire)
    #expect(sent.map(\.body) == [.readBranchCommits(f.branch.target), .checkWorkspaceCommand(f.check)])
    #expect(sent.last?.checkWorkspaceCommand.run.command.utf8.elementsEqual(f.run.target.command.utf8) == true)
    #expect(Set(sent.map(\.commandID)).count == sent.count)
}

@Test func a4529_checkCommandsAndEnclosingPacketsArePrivate() throws {
    let f = try Check4529()
    let command = BNCommand.with { $0.checkWorkspaceCommand = f.check }
    let packet = BNClientMessage.with { $0.command = command }
    for value in [f.check as Any, command, packet, command.body as Any, packet.body as Any] {
        var text = ""
        dump(value, to: &text)
        if text.contains(f.marker) || String(describing: value).contains(f.marker) || String(reflecting: value).contains(f.marker) {
            Issue.record("The command leaked into a diagnostic")
        }
    }
}

@Test func a4529_onlyCleanDoneConfirmsAndHostDiagnosticsNeverEscape() async throws {
    let f = try Check4529()
    let unknown = try BNCommandResult(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    let dirty = "Check requires a clean working tree. Review workspace changes."
    let stale = "The workspace or revision could not be verified. Review Check again."
    let failed = "The check command failed. Inspect the workspace before trying again."
    let unsure = "Check completion could not be confirmed. Inspect the workspace before trying again."
    let replies: [(BNCommandResult, String)] = [
        (.with { $0.error.code = .failedPrecondition; $0.error.message = dirty }, dirty),
        (.with { $0.error.code = .failedPrecondition; $0.error.message = stale }, stale),
        (.with { $0.error.code = .toolFailed; $0.error.message = failed }, failed),
        (.with { $0.error.code = .toolFailed; $0.error.message = dirty }, unsure),
        (.with { $0.error.code = .toolFailed; $0.error.message = failed + f.marker }, unsure),
        (.with { $0.error.code = .failedPrecondition; $0.error.message = f.marker }, unsure),
        (.with { $0.done = .init(); $0.unknownFields = unknown }, unsure),
        (.with { $0.done.unknownFields = unknown }, unsure),
        (.with { $0.terminal.name = f.marker }, unsure)
    ]
    let wire = ReplayDialer(connections: [try f.session(replies.map(\.0))])
    let (client, generation) = try await f.connect(wire)
    defer { Task { await client.stop() } }
    let history = try await client.branchHistory(f.branch, generation: generation, expectedHostID: f.host)
    for (_, message) in replies {
        do {
            try await client.checkWorkspaceCommand(f.run, against: history, generation: generation, expectedHostID: f.host)
            Issue.record("An unconfirmed Check was accepted")
        } catch let error as CommandError {
            #expect(error.message == message)
        }
    }
    let sent = try await f.commands(wire)
    #expect(sent.count == replies.count + 1 && Set(sent.map(\.commandID)).count == sent.count)
}

@Test func a4529_aDisconnectedCheckNeverReplaysOrAcceptsAnEarlierReport() async throws {
    let f = try Check4529()
    let wire = ReplayDialer(connections: [try f.session(), try f.session([.with { $0.done = .init() }])])
    let (client, first) = try await f.connect(wire)
    defer { Task { await client.stop() } }
    let prior = try await client.branchHistory(f.branch, generation: first, expectedHostID: f.host)
    func check(_ report: BranchHistory, _ generation: Int) async throws {
        try await client.checkWorkspaceCommand(f.run, against: report, generation: generation, expectedHostID: f.host)
    }
    await #expect(throws: ConnectionError.stopped) { try await check(prior, first) }
    let current = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await check(prior, first) }
    await #expect(throws: ConnectionError.stopped) { try await check(prior, current) }
    let reviewed = try await client.branchHistory(f.branch, generation: current, expectedHostID: f.host)
    #expect(reviewed == prior)
    try await check(reviewed, current)
    let sent = try await f.commands(wire)
    #expect(sent.map(\.body) == [.readBranchCommits(f.branch.target), .checkWorkspaceCommand(f.check),
                                .readBranchCommits(f.branch.target), .checkWorkspaceCommand(f.check)])
    #expect(Set(sent.map(\.commandID)).count == sent.count)
}

@Test func a4529_aLateDoneAfterCancellationCannotConfirmTheNextCheck() async throws {
    let f = try Check4529()
    var session = try f.session()
    // The transport releases the cancelled command's Done only after the next submission.
    session += try [f.submit(), f.result(.with { $0.done = .init() }),
                    f.result(.with { $0.error.code = .toolFailed }), f.submit()]
    let wire = ReplayDialer(connections: [session])
    let (client, generation) = try await f.connect(wire)
    defer { Task { await client.stop() } }
    let history = try await client.branchHistory(f.branch, generation: generation, expectedHostID: f.host)
    let pending = Task {
        try await client.checkWorkspaceCommand(f.run, against: history, generation: generation, expectedHostID: f.host)
    }
    let end = ContinuousClock.now.advanced(by: .seconds(Limits.handshakeTimeout))
    while try await f.commands(wire).count < 2 && ContinuousClock.now < end { await Task.yield() }
    pending.cancel()
    await #expect(throws: CancellationError.self) { try await pending.value }
    try #require(try await f.commands(wire).count == 2)
    await #expect(throws: CommandError.self) {
        try await client.checkWorkspaceCommand(f.run, against: history, generation: generation, expectedHostID: f.host)
    }
    #expect(try await f.commands(wire).count == 3)
}

@Test func a4529_protocolOneCannotCheck() async throws {
    let f = try Check4529()
    let wire = ReplayDialer(connections: [try f.session(version: Limits.protocolVersionMin)])
    let (client, generation) = try await f.connect(wire)
    defer { Task { await client.stop() } }
    let report = try #require(try BranchHistory(f.commits, request: f.branch, hostID: f.host))
    await #expect(throws: CommandError.self) {
        try await client.checkWorkspaceCommand(f.run, against: report, generation: generation, expectedHostID: f.host)
    }
    #expect(try await f.commands(wire).isEmpty)
}

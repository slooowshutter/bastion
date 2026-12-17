import CryptoKit
import Foundation
import Testing
@testable import BastionKit

private struct RunFixture4475 {
    var organization = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.createdMs = 1
        $0.gitLoginID = BastionID.make()
    }
    var project = BNProject.with {
        $0.projectID = BastionID.make()
        $0.createdMs = 2
        $0.kind = .git
        $0.originURL = "https://example.test/Studio/Project.git"
        $0.settings.baseBranch = "main"
    }
    var workspace = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.createdMs = 3
        $0.state = .ready
        $0.branch = "work/café"
        $0.portBase = 8090
    }

    init() {
        project.organizationID = organization.organizationID
        workspace.projectID = project.projectID
    }

    func request(_ line: String = "pnpm dev --port $BASTION_PORT") -> WorkspaceRunRequest? {
        WorkspaceRunRequest(workspace: workspace, project: project, organization: organization, command: line)
    }
}

@Test func a4475_onlyOneReviewedLineAndOneExactTarget() throws {
    var sample = RunFixture4475()
    let run = try #require(sample.request())
    let branch = try #require(BranchHistory.Request(workspace: sample.workspace, project: sample.project))
    #expect(run.target.target == branch.target)
    #expect(run.target.organizationID == sample.organization.organizationID && run.target.organizationCreatedMs == 1)
    #expect(run.target.gitLoginID == sample.organization.gitLoginID && run.target.projectCreatedMs == 2)
    #expect(run.target.originSha256 == Data(SHA256.hash(data: Data(sample.project.originURL.utf8))))
    #expect(run.target.port == sample.workspace.portBase)
    #expect(run.target.command == "pnpm dev --port $BASTION_PORT")
    let invalid: [(inout RunFixture4475) -> Void] = [
        { $0.workspace.state = .moving }, { $0.workspace.moveID = BastionID.make() },
        { $0.workspace.portBase = 0 }, { $0.workspace.portBase = .max }, { $0.workspace.projectID = BastionID.make() },
        { $0.workspace.branch = "bad..branch" }, { $0.project.settings.baseBranch = "" }, { $0.project.chief = true },
        { $0.project.createdMs = .max }, { $0.organization.createdMs = 0 }, { $0.organization.gitLoginID = "missing" },
        { $0.project.organizationID = BastionID.make() }
    ]
    for edit in invalid {
        var other = sample
        edit(&other)
        #expect(other.request() == nil)
    }
    let full = String(repeating: "a", count: Limits.deviceCommandMaxBytes)
    #expect(WorkspaceRunRequest.validCommand(full))
    for line in ["", " ", " ls", "ls ", "ls\nls", "ls\t.", "ls\u{85}a", "ls\u{2028}a", "a\u{2067}b",
                 "cat .env", "show --password", String(full.dropLast()) + "é"] {
        #expect(!WorkspaceRunRequest.validCommand(line))
    }
    #expect(sample.request("echo café") != sample.request("echo cafe\u{301}"))
    #expect(WorkspaceRunRequest.originDigest("café") != WorkspaceRunRequest.originDigest("cafe\u{301}"))
    sample.workspace.branch = "work/cafe\u{301}"
    #expect(sample.request() != run)
    sample.organization.gitLoginID = ""
    #expect(sample.request()?.target.gitLoginID == "")
}

@Test func a4475_runTextIsPrivateInsideBothWireEnvelopes() throws {
    let marker = UUID().uuidString
    let request = try #require(RunFixture4475().request("echo " + marker))
    let command = BNCommand.with { $0.runWorkspaceCommand = request.target }
    let packet = BNClientMessage.with { $0.command = command }
    let envelopes: [Any] = [request, request.target, command, packet]
    for value in envelopes {
        if String(reflecting: value).contains(marker) || String(describing: value).contains(marker) {
            Issue.record("Run text leaked into a diagnostic description")
        }
    }
    var reflected = ""
    dump(request, to: &reflected)
    if reflected.contains(marker) { Issue.record("The local review leaked into a diagnostic dump") }
}

@Test(arguments: [Limits.protocolVersionMin, Limits.protocolVersion], [false, true])
func a4475_onlyATypedLiveLaunchCanConfirmAFreshRunTerminal(_ version: UInt32, _ terminals: Bool) async throws {
    let request = try #require(RunFixture4475().request())
    let host = BastionID.make(), replacement = BastionID.make(), id = BastionID.make()
    func send(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
        .init(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
    }
    func receive(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
        .init(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(BNHostMessage.with { $0.body = body }))
    }
    func start(_ machine: String) throws -> [ReplayLine] {
        try [
            send(.hello(.with { $0.protocol = Limits.protocolVersion })),
            receive(.welcome(.with {
                $0.protocol = version
                $0.hostID = machine
                $0.features = terminals ? ["terminals"] : []
            })),
            send(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name }))
        ]
    }
    let launch = try send(.command(.with { $0.commandID = id; $0.runWorkspaceCommand = request.target }))
    let shell = BNTerminalInfo.with {
        $0.terminalID = BastionID.make()
        $0.workspaceID = request.target.target.workspaceID
        $0.state = .running
        $0.epoch = 1
        $0.cols = 80
        $0.rows = 24
        $0.createdMs = 4
        $0.name = "Run"
    }
    let unknown = try BNCommandResult(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    let invalid: [(inout BNCommandResult) -> Void] = [
        { $0.done = .init() }, { $0.terminal.workspaceID = BastionID.make() },
        { $0.terminal.folder = "untrusted" }, { $0.terminal.name = "Setup" },
        { $0.terminal.epoch += 1 }, { $0.terminal.restarts = 1 }, { $0.terminal.state = .exited },
        { $0.terminal.exit = .init() }, { $0.terminal.cols = 0 }, { $0.terminal.createdMs = 0 },
        { $0.terminal.terminalID = "" }, { $0.unknownFields = unknown }, { $0.terminal.unknownFields = unknown }
    ]
    let refusal = try receive(.commandResult(.with {
        $0.commandID = id
        $0.error.code = .failedPrecondition
        $0.error.message = "untrusted host diagnostics"
    }))
    let reply = BNCommandResult.with { $0.commandID = id; $0.terminal = shell }
    var second = try start(replacement) + [launch, refusal]
    for edit in invalid {
        var wrong = reply
        edit(&wrong)
        second += [launch, try receive(.commandResult(wrong))]
    }
    second += [launch, try receive(.commandResult(reply)), launch]
    let wire = ReplayDialer(connections: [try start(host) + [launch], second])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let first = try await ready91(client)
    func commands() async throws -> [BNCommand] {
        try await wire.clientFramesByConnection().joined().compactMap { frame in
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame),
                  case .command(let command) = packet.body else { return nil }
            return command
        }
    }
    await #expect(throws: CommandError.self) { try await client.run(.runWorkspaceCommand(request.target)) }
    if !terminals || version != Limits.protocolVersion {
        await #expect(throws: CommandError.self) {
            try await client.runWorkspaceCommand(request, generation: first, expectedHostID: host)
        }
        #expect(try await commands().isEmpty)
        return
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.runWorkspaceCommand(request, generation: first, expectedHostID: host)
    }
    let next = try await ready91(client)
    for (generation, mac) in [(first, replacement), (next, host)] {
        await #expect(throws: ConnectionError.stopped) {
            try await client.runWorkspaceCommand(request, generation: generation, expectedHostID: mac)
        }
    }
    do {
        _ = try await client.runWorkspaceCommand(request, generation: next, expectedHostID: replacement)
        Issue.record("Run accepted a refused launch")
    } catch let error as CommandError {
        #expect(error.code == .failedPrecondition && error.message.contains("Check Terminals"))
        #expect(!error.message.contains("untrusted"))
    }
    for _ in invalid {
        await #expect(throws: CommandError.self) {
            try await client.runWorkspaceCommand(request, generation: next, expectedHostID: replacement)
        }
    }
    let opened = try await client.runWorkspaceCommand(request, generation: next, expectedHostID: replacement)
    #expect(opened == shell)
    let sent = try await commands()
    #expect(sent.count == invalid.count + 3 && Set(sent.map(\.commandID)).count == sent.count)
    #expect(sent.allSatisfy { $0.body == .runWorkspaceCommand(request.target) })
    #expect(await wire.allMismatches().isEmpty)
}

import Foundation
import Testing
@testable import BastionKit

private struct Activity4630: Sendable {
    let host = BastionID.make()
    let workspace: BNWorkspace
    let project: BNProject
    let request: RecentWorkspaceActivity.Request
    let answer: BNCommandResult

    init(branch: String = "work/café") throws {
        let repo = BNProject.with {
            $0.projectID = BastionID.make()
            $0.kind = .git
            $0.createdMs = 1
            $0.organizationID = BastionID.make()
            $0.settings.baseBranch = "base/café"
        }
        let space = BNWorkspace.with {
            $0.workspaceID = BastionID.make()
            $0.projectID = repo.projectID
            $0.createdMs = 2
            $0.branch = branch
            $0.state = .ready
        }
        let target = try #require(RecentWorkspaceActivity.Request(workspace: space, project: repo))
        project = repo
        workspace = space
        request = target
        answer = .with {
            $0.commandID = BastionID.make()
            $0.workspaceActivity.target = target.target
            $0.workspaceActivity.entries = [
                .with {
                    $0.eventID = BastionID.make()
                    $0.atMs = 100
                    $0.kind = .stageChanged
                    $0.previous = .building
                    $0.current = .inReview
                },
                .with { $0.eventID = BastionID.make(); $0.atMs = 100; $0.kind = .pushed },
                .with { $0.eventID = BastionID.make(); $0.atMs = 130; $0.kind = .openedRequest; $0.requestNumber = 3 },
                .with { $0.eventID = BastionID.make(); $0.atMs = 90; $0.kind = .checkPassed; $0.head = String(repeating: "a", count: 40) }
            ]
        }
    }

    func report(_ edit: (inout BNWorkspaceActivity) -> Void = { _ in }) throws -> RecentWorkspaceActivity? {
        var reply = answer
        edit(&reply.workspaceActivity)
        return try RecentWorkspaceActivity(reply, request: request, hostID: host)
    }

    func session(_ replies: [BNHostMessage] = [], version: UInt32 = Limits.protocolVersion) throws -> [ReplayLine] {
        func sent(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
            .init(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
        }
        func received(_ message: BNHostMessage) throws -> ReplayLine {
            .init(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(message))
        }
        let command = try sent(.command(.with { $0.commandID = BastionID.make(); $0.readWorkspaceActivity = request.target }))
        var lines = try [
            sent(.hello(.with { $0.protocol = Limits.protocolVersion })),
            received(.with { $0.welcome.protocol = version; $0.welcome.hostID = host }),
            sent(.subscribe(.with { $0.stream = StreamName.host.name; $0.handle = 1 })),
            command
        ]
        for reply in replies { lines += [try received(reply), command] }
        return lines
    }

    func connect(_ wire: ReplayDialer) async throws -> (Connection, Int) {
        let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
        await client.start()
        return (client, try await ready91(client))
    }

    func commands(_ wire: ReplayDialer) async throws -> [BNCommand] {
        #expect(await wire.allMismatches().isEmpty)
        return try await wire.clientFramesByConnection().joined().compactMap {
            guard case .message(let packet) = try FrameCodec.decodeFromClient($0),
                  case .command(let command) = packet.body else { return nil }
            return command
        }
    }
}

@Test func a4630_activityKeepsObservationOrderAndExactOwnerAndBranchBytes() throws {
    let f = try Activity4630()
    let report = try #require(try f.report())
    #expect(report.entries == f.answer.workspaceActivity.entries)
    #expect(!report.cut && report.hostID == f.host && report.request == f.request)
    #expect(f.request.target.originSha256 == WorkspaceRunRequest.originDigest(""))
    let partial = try f.report { $0.entries = []; $0.cut = true }
    #expect(partial?.entries.isEmpty == true && partial?.cut == true)
    #expect(try f.report { $0.target.target.branch = "work/cafe\u{301}" } == nil)
    #expect(try f.report { $0.target.target.baseBranch = "base/cafe\u{301}" } == nil)
    #expect(try f.report { $0.target.target.workspaceCreatedMs += 1 } == nil)
    #expect(try f.report { $0.target.projectCreatedMs += 1 } == nil)
    #expect(try f.report { $0.target.organizationID = BastionID.make() } == nil)
    #expect(try f.report { $0.target.originSha256 = WorkspaceRunRequest.originDigest("other") } == nil)
    #expect(try f.report { $0.clearTarget() } == nil)
    var changed = f.workspace
    changed.branch = "work/cafe\u{301}"
    #expect(RecentWorkspaceActivity.Request(workspace: changed, project: f.project) != f.request)
    changed.moveID = BastionID.make()
    #expect(RecentWorkspaceActivity.Request(workspace: changed, project: f.project) == nil)
    var repo = f.project
    repo.createdMs = 0
    #expect(RecentWorkspaceActivity.Request(workspace: f.workspace, project: repo) == nil)
    repo = f.project
    repo.organizationID = "unknown"
    #expect(RecentWorkspaceActivity.Request(workspace: f.workspace, project: repo) == nil)
}

@Test func a4630_invalidOrConflictingEventsAndUnknownDataRefuseTheWholeAnswer() throws {
    let f = try Activity4630()
    #expect(try f.report { $0.entries += $0.entries } == nil)
    #expect(try f.report { $0.entries[0].eventID = "invalid" } == nil)
    #expect(try f.report { $0.entries[0].atMs = 0 } == nil)
    #expect(try f.report { $0.entries[1].atMs = .max } == nil)
    #expect(try f.report { $0.entries[0].previous = .inReview } == nil)
    #expect(try f.report { $0.entries[0].current = .unspecified } == nil)
    #expect(try f.report { $0.entries[0].previous = .UNRECOGNIZED(99) } == nil)
    #expect(try f.report { $0.entries[0].requestNumber = 4 } == nil)
    #expect(try f.report { $0.entries[1].current = .merged } == nil)
    #expect(try f.report { $0.entries[1].kind = .UNRECOGNIZED(99) } == nil)
    #expect(try f.report { $0.entries[2].requestNumber = 0 } == nil)
    #expect(try f.report { $0.entries[2].head = "wrong" } == nil)
    #expect(try f.report { $0.entries[3].head = String(repeating: "0", count: 40) } == nil)
    #expect(try f.report { $0.entries[3].head = String(repeating: "c", count: 64) } != nil)
    let unknown = try BNCommandResult(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    var badWorkspace = f.workspace
    badWorkspace.pin.unknownFields = unknown
    #expect(RecentWorkspaceActivity.Request(workspace: badWorkspace, project: f.project) == nil)
    var badProject = f.project
    badProject.settings.unknownFields = unknown
    #expect(RecentWorkspaceActivity.Request(workspace: f.workspace, project: badProject) == nil)
    #expect(try f.report { $0.unknownFields = unknown } == nil)
    #expect(try f.report { $0.target.unknownFields = unknown } == nil)
    #expect(try f.report { $0.target.target.unknownFields = unknown } == nil)
    #expect(try f.report { $0.entries[1].unknownFields = unknown } == nil)
    var bad = f.answer
    bad.unknownFields = unknown
    #expect(try RecentWorkspaceActivity(bad, request: f.request, hostID: f.host) == nil)
}

@Test func a4630_activityChecksRowCountAndTheCompleteEnvelope() throws {
    let f = try Activity4630()
    let many = (0...Limits.usageRowsMax).map { _ in
        BNWorkspaceActivityEntry.with { $0.eventID = BastionID.make(); $0.kind = .pushed; $0.atMs = 20 }
    }
    #expect(try f.report { $0.entries = many } == nil)
    #expect(try f.report { $0.entries = Array(many.dropLast()) } != nil)
    let small = try Activity4630(branch: "a")
    let width = Limits.usageReportBytes - (try small.answer.serializedData().count) + 1
    let large = try Activity4630(branch: String(repeating: "a", count: width))
    #expect(try large.answer.workspaceActivity.serializedData().count <= Limits.usageReportBytes)
    #expect(try large.answer.serializedData().count > Limits.usageReportBytes)
    #expect(try large.report() == nil)
}

@MainActor @Test func a4630_activityOnlyUsesTheReviewedConnectionAndNeverReplays() async throws {
    let f = try Activity4630()
    let unknown = try BNCommandResult(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    let replies: [BNHostMessage] = [
        .with { $0.commandResult = f.answer; $0.unknownFields = unknown },
        .with { $0.commandResult.commandID = BastionID.make(); $0.commandResult.error.code = .invalidArgument; $0.commandResult.error.message = "private" },
        .with { $0.commandResult = f.answer }
    ]
    let wire = ReplayDialer(connections: [try f.session(), try f.session(replies)])
    let (client, first) = try await f.connect(wire)
    defer { Task { await client.stop() } }
    let cancelled = Task { @MainActor in
        try await client.readWorkspaceActivity(f.request, generation: first, expectedHostID: f.host)
    }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    await #expect(throws: CommandError.self) { try await client.run(.readWorkspaceActivity(f.request.target)) }
    await #expect(throws: ConnectionError.stopped) {
        try await client.readWorkspaceActivity(f.request, generation: first, expectedHostID: "other")
    }
    #expect(try await f.commands(wire).isEmpty)
    await #expect(throws: ConnectionError.stopped) {
        try await client.readWorkspaceActivity(f.request, generation: first, expectedHostID: f.host)
    }
    let current = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.readWorkspaceActivity(f.request, generation: first, expectedHostID: f.host)
    }
    for _ in replies.dropLast() {
        do {
            _ = try await client.readWorkspaceActivity(f.request, generation: current, expectedHostID: f.host)
            Issue.record("An unverifiable response produced activity.")
        } catch let error as CommandError {
            #expect(!error.message.contains("private"))
        }
    }
    let report = try await client.readWorkspaceActivity(f.request, generation: current, expectedHostID: f.host)
    #expect(report.entries == f.answer.workspaceActivity.entries)
    let commands = try await f.commands(wire)
    #expect(commands.map(\.body) == Array(repeating: .readWorkspaceActivity(f.request.target), count: replies.count + 1))
    #expect(Set(commands.map(\.commandID)).count == commands.count)
}

@Test func a4630_activityDoesNotSendOnVersionOne() async throws {
    let f = try Activity4630()
    let wire = ReplayDialer(connections: [try f.session(version: Limits.protocolVersionMin)])
    let (client, generation) = try await f.connect(wire)
    defer { Task { await client.stop() } }
    await #expect(throws: CommandError.self) {
        try await client.readWorkspaceActivity(f.request, generation: generation, expectedHostID: f.host)
    }
    #expect(try await f.commands(wire).isEmpty)
}

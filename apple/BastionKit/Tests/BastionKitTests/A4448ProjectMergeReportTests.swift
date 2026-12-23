import Foundation
import Testing
@testable import BastionKit

private struct MergeFixture4448 {
    var organization = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.gitLoginID = BastionID.make()
        $0.createdMs = 1
    }
    var project = BNProject.with {
        $0.projectID = BastionID.make()
        $0.createdMs = 2
        $0.kind = .git
        $0.originURL = "git@github.com:Kit/Repo.git"
    }
    var from: UInt64 = 1_709_182_800_123 // 2024-02-29T05:00:00.123Z
    var through: UInt64 = 1_709_247_600_654 // 2024-02-29T23:00:00.654Z

    init() { project.organizationID = organization.organizationID }

    var target: BNReadProjectMerges? {
        ProjectMergeReport.target(project, organization, fromMs: from, throughMs: through)
    }

    func read(_ client: Connection, _ generation: Int, _ host: String) async throws -> ProjectMergeReport {
        try await client.projectMergeReport(project: project, organization: organization, fromMs: from,
                                            throughMs: through, generation: generation, expectedHostID: host)
    }
}

@Test func a4448_onlyCurrentGitProjectsWithANamedLoginCanBeRequested() throws {
    let sample = MergeFixture4448()
    let target = try #require(sample.target)
    #expect(target.projectID == sample.project.projectID && target.projectCreatedMs == sample.project.createdMs)
    #expect(target.organizationID == sample.organization.organizationID && target.organizationCreatedMs == sample.organization.createdMs)
    #expect(target.gitLoginID == sample.organization.gitLoginID && target.repo == "Kit/Repo" && target.fromMs == sample.from)
    #expect(ProjectMergeReport.repository("ssh://git@github.com/3D/app.git/") == "3D/app")
    for path in ["_owner/app", ".owner/app", "Kit/app//", "Kit/app?extra", "Kit/../app"] {
        #expect(ProjectMergeReport.repository("https://github.com/" + path) == nil)
    }
    let unknown = try BNProject(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    let invalid: [(inout MergeFixture4448) -> Void] = [
        { $0.project.projectID = "" }, { $0.project.createdMs = 0 }, { $0.project.kind = .unspecified },
        { $0.project.chief = true }, { $0.project.originURL = "https://example.org/Kit/Repo" },
        { $0.project.organizationID = BastionID.make() }, { $0.organization.gitLoginID = "" },
        { $0.project.organizationID = ""; $0.organization.organizationID = "" },
        { $0.organization.createdMs = .max }, { $0.project.unknownFields = unknown },
        { $0.organization.unknownFields = unknown }, { $0.from = 0 }, { $0.from = $0.through },
        { $0.through = 1 }, { $0.through = .max }
    ]
    for edit in invalid {
        var bad = sample
        edit(&bad)
        #expect(bad.target == nil)
    }
}

@Test func a4448_utcSearchDayAndTheExactObservationWindowAreSeparate() throws {
    let sample = MergeFixture4448()
    let target = try #require(sample.target)
    func report(_ timestamps: [String], cut: Bool) -> ProjectMergeReport? {
        let page = BNProjectMerges.with {
            $0.target = target
            $0.cut = cut
            $0.merges = timestamps.enumerated().map { index, time in
                .with { $0.number = UInt64(index + 1); $0.mergedAt = time }
            }
        }
        return ProjectMergeReport(page, target: target, throughMs: sample.through)
    }
    let start = "2024-02-29T05:00:00.123Z"
    let page = try #require(report([
        "2024-02-29T00:00:00Z", "2024-02-29T05:00:00.122Z", start, "2024-02-29T23:00:00.653Z",
        "2024-02-29T23:00:00.654Z", "2024-03-01T00:00:00Z"
    ], cut: false))
    #expect(page.count == 2 && !page.cut)
    #expect(report(["2024-02-29T05:00:00.122999999Z"], cut: false)?.count == 0)
    #expect(report(["2024-02-29T23:00:00.653999999Z"], cut: false)?.count == 1)
    for cut in [true, false] {
        let empty = try #require(report([], cut: cut))
        #expect(empty.count == 0 && empty.cut == cut)
    }
    let full = Array(repeating: start, count: Limits.prListMax)
    #expect(report(full, cut: true)?.count == full.count)
    #expect(report(full, cut: false) == nil)
    #expect(report(full + [start], cut: true) == nil)
    let base = "2024-02-29T12:00:00."
    let digits = String(repeating: "1", count: Limits.githubTimeMaxBytes - base.utf8.count - 1)
    #expect(report([base + digits + "Z"], cut: false) != nil)
    #expect(report([base + digits + "1Z"], cut: false) == nil)
    for stamp in ["", "2024-02-28T23:59:59Z", "2024-02-28T23:59:59.999999999Z",
                  "2024-02-29T12:00:00.1234xZ", "2024-02-29T12:00:00.12345Zjunk",
                  "2024-02-30T09:00:00Z", "2025-02-29T09:00:00Z",
                  "2024-02-29T24:00:00Z", "2024-02-29T10:00:00+00:00", "2024-02-29T10:00:00.Z"] {
        #expect(report([start, stamp], cut: true) == nil)
    }
}

@Test func a4448_unknownFieldsDuplicateNumbersAndChangedIdentityRejectTheEntirePage() throws {
    let sample = MergeFixture4448()
    let target = try #require(sample.target)
    let unknown = try BNProjectMerges(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    let invalid: [(inout BNProjectMerges) -> Void] = [
        { $0.clearTarget() }, { $0.target.projectID = BastionID.make() }, { $0.target.projectCreatedMs += 1 },
        { $0.target.organizationID = BastionID.make() }, { $0.target.organizationCreatedMs += 1 },
        { $0.target.gitLoginID = BastionID.make() }, { $0.target.fromMs += 1 },
        { $0.target.repo = "kit/Repo" }, { $0.target.repo = "Kit/Repo" },
        { $0.unknownFields = unknown }, { $0.target.unknownFields = unknown },
        { $0.merges[0].unknownFields = unknown }, { $0.merges[0].number = 0 },
        { page in let row = page.merges[0]; page.merges.append(row) }
    ]
    for edit in invalid {
        var page = BNProjectMerges.with {
            $0.target = target
            $0.merges = [.with { $0.number = 1; $0.mergedAt = "2024-02-29T12:00:00Z" }]
        }
        edit(&page)
        #expect(ProjectMergeReport(page, target: target, throughMs: sample.through) == nil)
    }
}

@Test(arguments: [Limits.protocolVersionMin, Limits.protocolVersion])
func a4448_privateReadNeverReplaysOrReusesAReply(_ version: UInt32) async throws {
    let sample = MergeFixture4448()
    let target = try #require(sample.target)
    let host = BastionID.make()
    let id = BastionID.make()
    func send(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
        .init(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
    }
    func receive(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
        .init(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(BNHostMessage.with { $0.body = body }))
    }
    let start = try [
        send(.hello(.with { $0.protocol = Limits.protocolVersion })),
        receive(.welcome(.with { $0.protocol = version; $0.hostID = host })),
        send(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name }))
    ]
    let read = try send(.command(.with { $0.commandID = id; $0.readProjectMerges = target }))
    let refusal = try receive(.commandResult(.with {
        $0.commandID = id
        $0.error.code = .toolFailed
        $0.error.message = "Private diagnostics"
    }))
    let wrong = try receive(.commandResult(.with { $0.commandID = id; $0.done = .init() }))
    var reply = BNCommandResult.with {
        $0.commandID = id
        $0.projectMerges.target = target
        $0.projectMerges.merges = [.with { $0.number = 2; $0.mergedAt = "2024-02-29T15:00:00Z" }]
        $0.projectMerges.cut = true
    }
    let success = try receive(.commandResult(reply))
    reply.unknownFields = try BNCommandResult(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    let unknown = try receive(.commandResult(reply))
    // Disconnect after the first request and leave the last unanswered until cancellation.
    let wire = ReplayDialer(connections: [
        start + [read], start + [read, refusal, read, wrong, read, unknown, read, success, read, read]
    ])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    func commands() async throws -> [BNCommand] {
        try await wire.clientFramesByConnection().joined().compactMap { frame in
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame),
                  case .command(let command) = packet.body else { return nil }
            return command
        }
    }
    await #expect(throws: CommandError.self) { try await client.run(.readProjectMerges(target)) }
    var bad = sample
    bad.project.chief = true
    await #expect(throws: CommandError.self) { try await bad.read(client, generation, host) }
    await #expect(throws: ConnectionError.stopped) { try await sample.read(client, generation, BastionID.make()) }
    if version != Limits.protocolVersion {
        await #expect(throws: CommandError.self) { try await sample.read(client, generation, host) }
        #expect(try await commands().isEmpty)
        return
    }
    await #expect(throws: ConnectionError.stopped) { try await sample.read(client, generation, host) }
    let next = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await sample.read(client, generation, host) }
    do {
        _ = try await sample.read(client, next, host)
        Issue.record("Unexpected acceptance of a refusal")
    } catch let error as CommandError {
        #expect(error.code == .toolFailed && error.message == "This Mac could not read GitHub merges.")
    }
    for _ in [wrong, unknown] {
        await #expect(throws: CommandError.self) { try await sample.read(client, next, host) }
    }
    let report = try await sample.read(client, next, host)
    #expect(report.count == 1 && report.cut)
    let pending = Task { try await sample.read(client, next, host) }
    let deadline = ContinuousClock.now.advanced(by: .seconds(Limits.engineStopWait))
    while try await commands().count < 6 && .now < deadline { await Task.yield() }
    pending.cancel()
    await #expect(throws: CancellationError.self) { try await pending.value }
    let sent = try await commands()
    #expect(sent.count == 6 && Set(sent.map(\.commandID)).count == sent.count)
    #expect(sent.allSatisfy { $0.body == .readProjectMerges(target) })
    #expect(await wire.allMismatches().isEmpty)
}

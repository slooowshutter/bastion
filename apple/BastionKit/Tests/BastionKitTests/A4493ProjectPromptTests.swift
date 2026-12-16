import CryptoKit
import Foundation
import Testing
@testable import BastionKit

private struct Prompt4493 {
    let host = BastionID.make()
    var owner = organization91()
    var project = BNProject.with {
        $0.projectID = BastionID.make()
        $0.kind = .git
        $0.createdMs = 42
        $0.originURL = "https://example.test/Studio/café"
    }

    init() { project.organizationID = owner.organizationID }

    var target: ProjectPromptTarget? { ProjectPromptTarget(project: project, organization: owner) }

    func session(
        _ exchanges: [(BNCommand.OneOf_Body, BNCommandResult?)], version: UInt32 = Limits.protocolVersion
    ) throws -> [ReplayLine] {
        func send(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
            .init(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
        }
        func receive(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
            .init(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(BNHostMessage.with { $0.body = body }))
        }
        var frames = try [
            send(.hello(.with { $0.protocol = Limits.protocolVersion })),
            receive(.welcome(.with { $0.protocol = version; $0.hostID = host })),
            send(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name }))
        ]
        for (body, response) in exchanges {
            let id = BastionID.make()
            frames.append(try send(.command(.with { $0.commandID = id; $0.body = body })))
            guard var response else { return frames }
            response.commandID = id
            frames.append(try receive(.commandResult(response)))
        }
        frames.append(try send(.command(.with { $0.commandID = BastionID.make(); $0.readProjectPrompt = .init() })))
        return frames
    }

    func commands(_ wire: ReplayDialer) async throws -> [BNCommand] {
        #expect(await wire.allMismatches().isEmpty)
        return try await wire.clientFramesByConnection().joined().compactMap { frame in
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame),
                  case .command(let command) = packet.body else { return nil }
            return command
        }
    }
}

@Test func a4493_projectIdentityAndExactTextLimits() throws {
    var sample = Prompt4493()
    let target = try #require(sample.target)
    let request = target.request
    #expect(request.projectID == sample.project.projectID && request.projectCreatedMs == sample.project.createdMs)
    #expect(request.organizationID == sample.owner.organizationID && request.organizationCreatedMs == sample.owner.createdMs)
    #expect(request.originSha256 == Data(SHA256.hash(data: Data(sample.project.originURL.utf8))))
    sample.project.originURL = sample.project.originURL.decomposedStringWithCanonicalMapping
    #expect(sample.target != target)
    sample.project.kind = .folder
    sample.project.originURL = ""
    #expect(sample.target?.request.originSha256 == Data(SHA256.hash(data: Data())))
    let invalid: [(inout Prompt4493) -> Void] = [
        { $0.project.kind = .unspecified }, { $0.project.chief = true }, { $0.project.createdMs = 0 },
        { $0.owner.createdMs = 0 }, { $0.owner.organizationID = BastionID.make() }, { $0.project.projectID = "" },
        { $0.owner.createdMs = .max }, { $0.project.createdMs = .max }
    ]
    for edit in invalid {
        var other = sample
        edit(&other)
        #expect(other.target == nil)
    }
    let full = String(repeating: "a", count: Limits.subagentPromptMaxBytes - "é".utf8.count) + "é"
    #expect(ProjectPromptTarget.accepts(full))
    #expect(ProjectPromptTarget.accepts(""))
    #expect(ProjectPromptTarget.accepts("\t  café\n"))
    for invalid in [full + "x", " \t\n", "x\r", "\u{0}x", "x\u{85}", "x\u{61c}", "\u{200e}x", "\u{202e}x", "x\u{2069}"] {
        #expect(!ProjectPromptTarget.accepts(invalid))
    }
}

@Test func a4493_textIsPrivateInRequestsRepliesAndTheirEnvelopes() {
    let marker = UUID().uuidString
    let write = BNSetProjectPrompt.with { $0.text = marker }
    let read = BNProjectPrompt.with { $0.text = marker }
    let command = BNCommand.with { $0.setProjectPrompt = write }
    let result = BNCommandResult.with { $0.projectPrompt = read }
    let packet = BNClientMessage.with { $0.command = command }
    let reply = BNHostMessage.with { $0.commandResult = result }
    let messages: [Any] = [write, read, command, result, packet, reply, command.body as Any, result.result as Any]
    for message in messages {
        var output = ""
        dump(message, to: &output)
        if output.contains(marker) || String(reflecting: message).contains(marker) || String(describing: message).contains(marker) {
            Issue.record("Project instructions leaked into diagnostics")
        }
    }
}

@Test func a4493_readSaveAndClearRequireExactReviewedBytesAndRevision() async throws {
    let sample = Prompt4493()
    let target = try #require(sample.target)
    let missing = BNProjectPrompt.with { $0.target = target.request }
    var saved = missing
    saved.revision = BastionID.make()
    saved.text = "\tCafé\n"
    var revised = saved
    revised.revision = BastionID.make()
    revised.text = saved.text.decomposedStringWithCanonicalMapping
    let cleared = BNProjectPrompt.with { $0.target = target.request; $0.revision = BastionID.make() }
    let get = BNCommand.OneOf_Body.readProjectPrompt(target.request)
    let set = BNCommand.OneOf_Body.setProjectPrompt(.init())
    let done = BNCommandResult.with { $0.done = .init() }
    let wire = ReplayDialer(connections: [try sample.session([
        (get, .with { $0.projectPrompt = missing }), (set, done), (get, .with { $0.projectPrompt = saved }),
        (set, done), (get, .with { $0.projectPrompt = revised }), (set, done), (get, .with { $0.projectPrompt = cleared })
    ])])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    func read() async throws -> BNProjectPrompt {
        try await client.readProjectPrompt(target, generation: generation, expectedHostID: sample.host)
    }
    func save(_ previous: BNProjectPrompt, _ text: String) async throws {
        try await client.setProjectPrompt(target, replacing: previous, text: text, generation: generation, expectedHostID: sample.host)
    }
    await #expect(throws: CommandError.self) { try await client.run(get) }
    await #expect(throws: CommandError.self) { try await client.run(set) }
    let initial = try await read()
    #expect(initial == missing)
    await #expect(throws: CommandError.self) { try await save(initial, "") }
    await #expect(throws: CommandError.self) { try await save(initial, "  ") }
    try await save(initial, saved.text)
    let current = try await read()
    #expect(current == saved)
    await #expect(throws: CommandError.self) { try await save(current, current.text) }
    try await save(current, revised.text)
    let last = try await read()
    #expect(last.text.utf8.elementsEqual(revised.text.utf8))
    try await save(last, "")
    #expect(try await read() == cleared)
    let sent = try await sample.commands(wire)
    try #require(sent.count == 7)
    #expect(Set(sent.map(\.commandID)).count == sent.count)
    #expect([sent[0].body, sent[2].body, sent[4].body, sent[6].body].allSatisfy { $0 == get })
    for (command, previous, text) in [(sent[1], missing, saved.text), (sent[3], current, revised.text), (sent[5], revised, "")] {
        let request = command.setProjectPrompt
        #expect(request.target == target.request)
        #expect(request.expectedRevision == previous.revision)
        #expect(request.text.utf8.elementsEqual(text.utf8))
    }
}

@Test func a4493_untrustedSettingsAndUncheckedAcknowledgmentsFailClosed() async throws {
    let sample = Prompt4493()
    let target = try #require(sample.target)
    let original = BNProjectPrompt.with { $0.target = target.request; $0.text = "Reviewed"; $0.revision = BastionID.make() }
    let unknown = try BNCommandResult(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    let edits: [(inout BNProjectPrompt) -> Void] = [
        { $0.clearTarget() }, { $0.target.projectID = BastionID.make() }, { $0.target.projectCreatedMs += 1 },
        { $0.target.organizationID = BastionID.make() }, { $0.target.organizationCreatedMs += 1 },
        { $0.target.originSha256 = Data() }, { $0.revision = "" }, { $0.revision = "invalid" },
        { $0.text = "\r" }, { $0.target.unknownFields = unknown }, { $0.unknownFields = unknown }
    ]
    let invalid = edits.map { edit in
        var copy = original
        edit(&copy)
        return copy
    }
    let refusal = BNCommandResult.with { $0.error.code = .failedPrecondition; $0.error.message = "untrusted" }
    var reads = invalid.map { value in BNCommandResult.with { $0.projectPrompt = value } }
    reads += [refusal, .with { $0.done = .init() }, .with { $0.projectPrompt = original; $0.unknownFields = unknown }]
    let writes: [BNCommandResult] = [
        refusal, .with { $0.projectPrompt = original }, .with { $0.done.unknownFields = unknown },
        .with { $0.done = .init(); $0.unknownFields = unknown }
    ]
    let get = BNCommand.OneOf_Body.readProjectPrompt(target.request)
    let set = BNCommand.OneOf_Body.setProjectPrompt(.init())
    let wire = ReplayDialer(connections: [try sample.session(reads.map { (get, $0) } + writes.map { (set, $0) })])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    func save(_ previous: BNProjectPrompt) async throws {
        try await client.setProjectPrompt(target, replacing: previous, text: "", generation: generation, expectedHostID: sample.host)
    }
    for previous in invalid {
        await #expect(throws: CommandError.self) { try await save(previous) }
    }
    #expect(try await sample.commands(wire).isEmpty)
    for (command, results) in [(get, reads), (set, writes)] {
        for result in results {
            do {
                if command == get {
                    _ = try await client.readProjectPrompt(target, generation: generation, expectedHostID: sample.host)
                } else {
                    try await save(original)
                }
                Issue.record("An unverified reply was accepted")
            } catch let error as CommandError {
                #expect(!error.message.contains("untrusted"))
                if case .error = result.result { #expect(error.code == .failedPrecondition) }
            }
        }
    }
    #expect(try await sample.commands(wire).count == reads.count + writes.count)
}

@Test(arguments: [Limits.protocolVersionMin, Limits.protocolVersion])
func a4493_noReplayAfterDroppingEitherCommand(_ version: UInt32) async throws {
    let sample = Prompt4493(), replacement = Prompt4493()
    let target = try #require(sample.target)
    let empty = BNProjectPrompt.with { $0.target = target.request }
    let wire = ReplayDialer(connections: [
        try sample.session([(.readProjectPrompt(target.request), nil)], version: version),
        try sample.session([(.setProjectPrompt(.init()), nil)]),
        try replacement.session([])
    ])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let first = try await ready91(client)
    func read(_ generation: Int) async throws -> BNProjectPrompt {
        try await client.readProjectPrompt(target, generation: generation, expectedHostID: sample.host)
    }
    func save(_ generation: Int) async throws {
        try await client.setProjectPrompt(target, replacing: empty, text: "New", generation: generation, expectedHostID: sample.host)
    }
    if version != Limits.protocolVersion {
        await #expect(throws: CommandError.self) { try await read(first) }
        await #expect(throws: CommandError.self) { try await save(first) }
        #expect(try await sample.commands(wire).isEmpty)
        return
    }
    await #expect(throws: ConnectionError.stopped) { try await read(first) }
    let second = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await save(first) }
    await #expect(throws: ConnectionError.stopped) { try await save(second) }
    let third = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await read(third) }
    await #expect(throws: ConnectionError.stopped) { try await save(third) }
    #expect(try await sample.commands(wire).count == 2)
}

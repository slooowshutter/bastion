import Foundation
import Testing
@testable import BastionKit

private struct Mode4510 {
    typealias Reply = BNCommandResult.OneOf_Result
    let host = BastionID.make()
    let owner: BNOrganization

    init() {
        var organization = organization91()
        organization.name = "Café"
        organization.accounts[1].name = "Codé"
        owner = organization
    }

    var request: BNReadClaudeNewChatMode {
        .with {
            $0.organizationID = owner.organizationID
            $0.organizationName = owner.name
            $0.createdMs = owner.createdMs
            $0.expectedAccounts = owner.accounts
        }
    }

    var read: BNCommand.OneOf_Body { .readClaudeNewChatMode(request) }

    func write(_ mode: String, _ revision: String) -> BNCommand.OneOf_Body {
        .setClaudeNewChatMode(.with { $0.target = request; $0.mode = mode; $0.expectedRevision = revision })
    }

    func reply(_ mode: String, _ revision: String) -> Reply {
        .claudeNewChatMode(.with { $0.target = request; $0.mode = mode; $0.revision = revision })
    }

    func target(_ client: Connection, owner: BNOrganization? = nil, hostID: String? = nil) throws -> ClaudeModeEditor.Target {
        let org = owner ?? self.owner
        let policy = try #require(ClaudePreference(org.accounts[0].name, in: [org]))
        return .init(hostID: hostID ?? host, machine: "Studio", connection: client, policy: policy, revision: 1, epoch: 1)
    }

    func session(_ steps: [(BNCommand.OneOf_Body, Reply?)], version: UInt32 = Limits.protocolVersion) throws -> [ReplayLine] {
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
        for (body, result) in steps {
            let id = BastionID.make()
            frames.append(try send(.command(.with { $0.commandID = id; $0.body = body })))
            guard let result else { return frames }
            frames.append(try receive(.commandResult(.with { $0.commandID = id; $0.result = result })))
        }
        frames.append(try send(.command(.with { $0.commandID = BastionID.make(); $0.body = read })))
        return frames
    }

    func client(_ wire: ReplayDialer) async throws -> Connection {
        let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
        await client.start()
        _ = try await ready91(client)
        return client
    }

    func sent(_ wire: ReplayDialer) async throws -> [BNCommand.OneOf_Body] {
        #expect(await wire.allMismatches().isEmpty)
        return try await wire.clientFramesByConnection().joined().compactMap { frame in
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame),
                  case .command(let command) = packet.body else { return nil }
            return command.body
        }
    }
}

@MainActor @Test func a4510_onlyCheckedExplicitChangesWithAFreshRevisionConfirm() async throws {
    let fixture = Mode4510(), editor = ClaudeModeEditor()
    let first = BastionID.make(), second = BastionID.make()
    let set = fixture.write("most-room", ""), restore = fixture.write("ordered", first)
    let wire = ReplayDialer(connections: [try fixture.session([
        (fixture.read, fixture.reply("ordered", "")),
        (set, .done(.init())), (fixture.read, fixture.reply("most-room", first)),
        (restore, .done(.init())), (fixture.read, fixture.reply("ordered", second))
    ])])
    let client = try await fixture.client(wire)
    defer { Task { await client.stop() } }
    let target = try fixture.target(client)
    await editor.select(.mostRoom, for: target) { target }
    #expect(try await fixture.sent(wire).isEmpty)
    await editor.check(target) { target }
    #expect(editor.mode(for: target) == .ordered)
    #expect(editor.message(for: target) == nil)
    await editor.select(.ordered, for: target) { target }
    await editor.select(.mostRoom, for: target) { target }
    #expect(editor.mode(for: target) == .mostRoom)
    #expect(editor.message(for: target)?.contains("Automatic") == true)
    await editor.select(.ordered, for: target) { target }
    #expect(editor.mode(for: target) == .ordered)
    #expect(editor.message(for: target)?.contains("Café on Studio") == true)
    #expect(!editor.busy)
    editor.clear()
    #expect(editor.mode(for: target) == nil && editor.message(for: target) == nil)
    #expect(try await fixture.sent(wire) == [fixture.read, set, fixture.read, restore, fixture.read])
}

@Test func a4510_noGenericRequestsOrUnverifiedModesReachTheEditor() async throws {
    let f = Mode4510(), revision = BastionID.make()
    let original = BNClaudeNewChatMode.with { $0.target = f.request; $0.mode = "most-room"; $0.revision = revision }
    let unknown = try BNClaudeNewChatMode(serializedBytes: [UInt8(0xf8), 0x07, 0x01]).unknownFields
    let invalid: [(inout BNClaudeNewChatMode) -> Void] = [
        { $0.clearTarget() }, { $0.target.organizationName = "Cafe\u{301}" }, { $0.target.expectedAccounts[1].name = "Code\u{301}" },
        { $0.target.createdMs += 1 }, { $0.target.organizationID = BastionID.make() }, { $0.target.expectedAccounts.swapAt(1, 3) },
        { $0.revision = "" }, { $0.revision = "wrong" }, { $0.mode = "auto" }, { $0.unknownFields = unknown },
        { $0.target.unknownFields = unknown }, { $0.target.expectedAccounts[0].unknownFields = unknown }
    ]
    let replies = invalid.map { edit in
        var value = original
        edit(&value)
        return value
    }
    let wire = ReplayDialer(connections: [try f.session(replies.map { (f.read, .claudeNewChatMode($0)) })])
    let client = try await f.client(wire)
    defer { Task { await client.stop() } }
    let generation = try #require(await client.chatActionGeneration)
    let policy = try f.target(client).policy
    #expect(policy.confirmation(on: "Studio").contains("turns off Automatic for new chats"))
    for body in [f.read, f.write("ordered", revision)] {
        await #expect(throws: CommandError.self) { try await client.run(body) }
    }
    for previous in replies {
        await #expect(throws: CommandError.self) {
            try await client.setClaudeNewChatMode(.ordered, for: policy, replacing: previous, generation: generation, expectedHostID: f.host)
        }
    }
    #expect(try await f.sent(wire).isEmpty)
    for _ in replies {
        await #expect(throws: CommandError.self) {
            try await client.readClaudeNewChatMode(for: policy, generation: generation, expectedHostID: f.host)
        }
    }
    #expect(try await f.sent(wire).count == replies.count)
}

@MainActor @Test func a4510_aLostOrContradictoryReadbackRequiresAnotherExplicitCheck() async throws {
    let f = Mode4510(), editor = ClaudeModeEditor(), revision = BastionID.make()
    let initial = f.reply("most-room", revision), restore = f.write("ordered", revision)
    let refused = Mode4510.Reply.error(.with { $0.code = .failedPrecondition; $0.message = "untrusted" })
    let bad = [f.reply("ordered", revision), f.reply("ordered", ""), f.reply("most-room", BastionID.make()), refused]
    var steps: [(BNCommand.OneOf_Body, Mode4510.Reply?)] = [(f.read, initial), (restore, refused)]
    for reply in bad {
        steps += [(f.read, initial), (restore, .done(.init())), (f.read, reply)]
    }
    let wire = ReplayDialer(connections: [try f.session(steps)])
    let client = try await f.client(wire)
    defer { Task { await client.stop() } }
    let target = try f.target(client)
    for _ in 0...bad.count {
        await editor.check(target) { target }
        #expect(editor.mode(for: target) == .mostRoom)
        await editor.select(.ordered, for: target) { target }
        #expect(editor.mode(for: target) == nil)
        #expect(editor.message(for: target)?.contains("untrusted") == false)
        await editor.select(.ordered, for: target) { target }
    }
    #expect(try await f.sent(wire) == steps.map(\.0))
}

@MainActor @Test func a4510_staleChoicesAndClosedVisitsCannotSubmitOrConfirm() async throws {
    let f = Mode4510(), editor = ClaudeModeEditor()
    let initial = f.reply("ordered", "")
    let wire = ReplayDialer(connections: [try f.session([(f.read, initial), (f.read, initial)])])
    let client = try await f.client(wire)
    defer { Task { await client.stop() } }
    let target = try f.target(client)
    var other = f.owner
    other.accounts[1].name = "Code\u{301}"
    let stale = try f.target(client, owner: other)
    let otherMac = try f.target(client, hostID: BastionID.make())
    await editor.check(otherMac) { otherMac }
    #expect(editor.mode(for: otherMac) == nil)
    await editor.check(target) { stale }
    #expect(try await f.sent(wire).isEmpty)
    await editor.check(target) { target }
    #expect(editor.mode(for: stale) == nil)
    await editor.select(.mostRoom, for: target) { stale }
    #expect(editor.mode(for: target) == nil)
    await editor.check(target) {
        if editor.busy { editor.clear() }
        return target
    }
    #expect(!editor.busy && editor.mode(for: target) == nil)
    await editor.check(target) { target }
    #expect(editor.mode(for: target) == .ordered)
    #expect(try await f.sent(wire) == [f.read, f.read])
}

@MainActor @Test func a4510_droppingAReadOrWriteNeverReplaysOnReconnect() async throws {
    let f = Mode4510(), editor = ClaudeModeEditor(), write = f.write("most-room", "")
    let wire = ReplayDialer(connections: [
        try f.session([(f.read, nil)]),
        try f.session([(f.read, f.reply("ordered", "")), (write, nil)]),
        try f.session([(f.read, f.reply("most-room", BastionID.make()))])
    ])
    let client = try await f.client(wire)
    defer { Task { await client.stop() } }
    let target = try f.target(client)
    await editor.check(target) { target }
    #expect(editor.mode(for: target) == nil)
    _ = try await ready91(client)
    await editor.check(target) { target }
    await editor.select(.mostRoom, for: target) { target }
    #expect(editor.mode(for: target) == nil)
    _ = try await ready91(client)
    await editor.select(.mostRoom, for: target) { target }
    #expect(try await f.sent(wire) == [f.read, f.read, write])
    await editor.check(target) { target }
    #expect(editor.mode(for: target) == .mostRoom)
    #expect(editor.message(for: target) == nil)
    #expect(try await f.sent(wire) == [f.read, f.read, write, f.read])
}

@MainActor @Test func a4510_olderHostsGetNoModeRequests() async throws {
    let f = Mode4510(), editor = ClaudeModeEditor()
    let wire = ReplayDialer(connections: [try f.session([], version: Limits.protocolVersionMin)])
    let client = try await f.client(wire)
    defer { Task { await client.stop() } }
    let target = try f.target(client)
    await editor.check(target) { target }
    #expect(editor.mode(for: target) == nil)
    #expect(editor.message(for: target) != nil)
    #expect(try await f.sent(wire).isEmpty)
}

import Foundation
import Testing
@testable import BastionKit

private typealias Reply = BNCommandResult.OneOf_Result

private actor WindowMac: TransportDialer {
    nonisolated let id = BastionID.make()
    nonisolated let version: UInt32
    nonisolated let owner: BNOrganization
    private var replies: [Reply?] = []
    private(set) var commands: [BNCommand.OneOf_Body] = []

    init(version: UInt32 = Limits.protocolVersion) {
        self.version = version
        var organization = organization91()
        organization.name = "Café"
        organization.continueAtReset = "on"
        owner = organization
    }

    nonisolated var request: BNReadResetWindow {
        .with {
            $0.organizationID = owner.organizationID
            $0.organizationName = owner.name
            $0.createdMs = owner.createdMs
            $0.expectedContinueAtReset = owner.continueAtReset
        }
    }

    nonisolated var read: BNCommand.OneOf_Body { .readResetWindow(request) }

    nonisolated func write(_ window: String, revision: String) -> BNCommand.OneOf_Body {
        .setResetWindow(.with { $0.target = request; $0.expectedRevision = revision; $0.window = window })
    }

    nonisolated func reply(_ window: String, _ revision: String) -> Reply {
        .resetWindow(.with { $0.target = request; $0.window = window; $0.revision = revision })
    }

    nonisolated func target(_ client: Connection, owner: BNOrganization? = nil, host: String? = nil,
                            visit: Int = 1) throws -> ResetWindowEditor.Target {
        let org = owner ?? self.owner
        let policy = try #require(ResetDefault(org, in: [org]))
        return .init(hostID: host ?? id, machine: "Studio", connection: client, policy: policy, revision: visit, epoch: 1)
    }

    func client(_ replies: [Reply?]) async throws -> Connection {
        self.replies = replies
        let client = Connection(dialer: self, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
        await client.start()
        _ = try await ready91(client)
        return client
    }

    func dial() -> any Transport { Wire(host: self) }

    private func receive(_ command: BNCommand) -> Reply? {
        if let body = command.body { commands.append(body) }
        guard !replies.isEmpty else {
            Issue.record("Unexpected extra request")
            return .error(.with { $0.code = .failedPrecondition })
        }
        return replies.removeFirst()
    }

    private struct Wire: Transport {
        let host: WindowMac
        let inbound = AsyncStream<Data>.makeStream()

        func receive() async throws -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }

        func close() async { inbound.continuation.finish() }

        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var answer = BNHostMessage()
            switch packet.body {
            case .hello:
                answer.welcome.protocol = host.version
                answer.welcome.hostID = host.id
            case .ping(let ping):
                answer.pong.nonce = ping.nonce
            case .command(let command):
                guard let reply = await host.receive(command) else { inbound.continuation.finish(); return }
                answer.commandResult.commandID = command.commandID
                answer.commandResult.result = reply
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(answer))
        }
    }
}

@MainActor @Test func a4593_onlyAFreshChoiceCanChangeTheCheckedWindow() async throws {
    let mac = WindowMac(), editor = ResetWindowEditor()
    let short = BastionID.make(), day = BastionID.make(), any = BastionID.make()
    let client = try await mac.client([
        mac.reply("any", ""), mac.reply("any", ""),
        .done(.init()), mac.reply("5h", short), .done(.init()), mac.reply("24h", day),
        .done(.init()), mac.reply("any", any)
    ])
    defer { Task { await client.stop() } }
    let target = try mac.target(client)
    #expect(ResetWindowEditor.Window.allCases.map(\.label) == ["5 hours", "24 hours", "Any"])
    #expect(editor.reading(for: target) == nil)
    #expect(await mac.commands.isEmpty)
    await editor.check(target) { target }
    let stale = try #require(editor.reading(for: target))
    #expect(stale.window == .any && stale.revision.isEmpty)
    editor.clear()
    await editor.check(target) { target }
    let fresh = try #require(editor.reading(for: target))
    await editor.select(.day, from: stale, for: target) { target }
    await editor.select(.any, from: fresh, for: target) { target }
    #expect(await mac.commands == [mac.read, mac.read])
    let duplicate = Task { await editor.select(.fiveHours, from: fresh, for: target) { target } }
    await editor.select(.fiveHours, from: fresh, for: target) { target }
    await duplicate.value
    let five = try #require(editor.reading(for: target))
    #expect(five.window == .fiveHours && five.revision == short)
    #expect(editor.message(for: target)?.contains("Café on Studio") == true)
    await editor.select(.day, from: five, for: target) { target }
    let longer = try #require(editor.reading(for: target))
    #expect(longer.window == .day && longer.revision == day)
    await editor.select(.any, from: longer, for: target) { target }
    #expect(editor.reading(for: target)?.revision == any)
    #expect(!editor.busy)
    let expected = [mac.read, mac.read, mac.write("5h", revision: ""), mac.read,
                    mac.write("24h", revision: short), mac.read, mac.write("any", revision: day), mac.read]
    #expect(await mac.commands == expected)
}

@MainActor @Test func a4593_wrongOrUncertainRepliesDiscardTheChoiceWithoutRetrying() async throws {
    let mac = WindowMac(), editor = ResetWindowEditor(), before = BastionID.make()
    let first = mac.reply("24h", before)
    let refusal = Reply.error(.with { $0.code = .failedPrecondition; $0.message = "private host details" })
    let unconfirmed = [mac.reply("any", before), mac.reply("any", ""), mac.reply("5h", BastionID.make()), refusal]
    var replies: [Reply?] = [first, refusal]
    for reply in unconfirmed { replies += [first, .done(.init()), reply] }
    let client = try await mac.client(replies)
    defer { Task { await client.stop() } }
    let target = try mac.target(client)
    for _ in 0...unconfirmed.count {
        await editor.check(target) { target }
        let previous = try #require(editor.reading(for: target))
        await editor.select(.any, from: previous, for: target) { target }
        #expect(editor.reading(for: target) == nil && !editor.busy)
        #expect(editor.message(for: target)?.contains("private host details") == false)
        await editor.select(.fiveHours, from: previous, for: target) { target }
    }
    let write = mac.write("any", revision: before)
    let expected = [mac.read, write] + unconfirmed.flatMap { _ in [mac.read, write, mac.read] }
    #expect(await mac.commands == expected)
}

@MainActor @Test func a4593_refusesUnverifiedTargetsAndMalformedWireValues() async throws {
    let mac = WindowMac(), editor = ResetWindowEditor()
    let unknown = try BNResetWindow(serializedBytes: [UInt8(0xf8), 0x07, 0x01]).unknownFields
    let invalid: [(inout BNResetWindow) -> Void] = [
        { $0.clearTarget() }, { $0.target.organizationID = BastionID.make() },
        { $0.target.organizationName = "Cafe\u{301}" }, { $0.target.createdMs += 1 },
        { $0.target.expectedContinueAtReset = "" }, { $0.unknownFields = unknown },
        { $0.target.unknownFields = unknown }, { $0.revision = "bad" }, { $0.revision = "" }, { $0.window = "long" }
    ]
    let replies = invalid.map { corrupt -> Reply in
        var value = BNResetWindow.with { $0.target = mac.request; $0.window = "5h"; $0.revision = BastionID.make() }
        corrupt(&value)
        return .resetWindow(value)
    }
    let client = try await mac.client(replies)
    defer { Task { await client.stop() } }
    let target = try mac.target(client)
    var owner = mac.owner
    owner.continueAtReset = "off"
    let disabled = try mac.target(client, owner: owner)
    let wrong = try mac.target(client, host: BastionID.make())
    let stale = try mac.target(client, visit: 2)
    for body in [mac.read, mac.write("5h", revision: "")] {
        await #expect(throws: CommandError.self) { try await client.run(body) }
    }
    await editor.check(disabled) { disabled }
    await editor.check(wrong) { wrong }
    await editor.check(target) { stale }
    #expect(await mac.commands.isEmpty)
    for _ in replies {
        await editor.check(target) { target }
        #expect(editor.reading(for: target) == nil)
        #expect(editor.message(for: target) != nil)
    }
    #expect(await mac.commands == Array(repeating: mac.read, count: invalid.count))
}

@MainActor @Test func a4593_obsoleteAndDisconnectedVisitsCannotWriteOrReplay() async throws {
    let mac = WindowMac(), editor = ResetWindowEditor()
    let initial = mac.reply("any", "")
    let client = try await mac.client([initial, nil, initial, nil, initial, .done(.init()), nil])
    defer { Task { await client.stop() } }
    let target = try mac.target(client)
    let next = try mac.target(client, visit: 2)
    await editor.check(target) { target }
    let checked = try #require(editor.reading(for: target))
    await editor.select(.day, from: checked, for: target) { next }
    #expect(editor.reading(for: target) == nil && editor.reading(for: next) == nil)
    await editor.check(next) { next }
    #expect(editor.reading(for: next) == nil)
    let generation = try await ready91(client)
    #expect(generation != checked.generation)
    await #expect(throws: ConnectionError.stopped) { try await client.setResetWindow(.day, replacing: checked) }
    for _ in 0..<2 {
        await editor.check(next) { next }
        let current = try #require(editor.reading(for: next))
        await editor.select(.day, from: current, for: next) { next }
        #expect(editor.reading(for: next) == nil && editor.message(for: next) != nil)
        _ = try await ready91(client)
        await editor.select(.day, from: current, for: next) { next }
    }
    let write = mac.write("24h", revision: "")
    #expect(await mac.commands == [mac.read, mac.read, mac.read, write, mac.read, write, mac.read])
}

@MainActor @Test func a4593_versionOneNeverGetsAWindowRequest() async throws {
    let mac = WindowMac(version: Limits.protocolVersionMin), editor = ResetWindowEditor()
    let client = try await mac.client([])
    defer { Task { await client.stop() } }
    let target = try mac.target(client)
    await editor.check(target) { target }
    #expect(editor.reading(for: target) == nil)
    #expect(editor.message(for: target) != nil)
    #expect(await mac.commands.isEmpty)
}

@Test func a4593_heldWaitKeepsManualRecoveryAndNeverChangesTheStoredPreference() async throws {
    let mac = WindowMac(), owner = mac.owner
    var work = WorkState()
    let project = BastionID.make(), space = BastionID.make()
    work.organizations = [owner]
    work.projects = [.with { $0.projectID = project; $0.organizationID = owner.organizationID }]
    work.workspaces = [.with { $0.workspaceID = space; $0.projectID = project; $0.name = "Desk"; $0.state = .ready }]
    let chat = BNChat.with {
        $0.chatID = BastionID.make()
        $0.workspaceID = space
        $0.account = owner.accounts[0].name
        $0.agent = "claude"
        $0.state = .limitWait
        $0.lastSeq = 2
        $0.continueAtReset = "on"
        $0.resetTooFar = true
    }
    work.chats = [chat]
    let held = try #require(UsageWait.list(in: work)?.first)
    #expect(held.automatic && held.canChange)
    #expect(held.resetTooFar && !held.canChangeRestart)
    #expect(held.detail(now: .now, timeZone: .gmt, locale: .current).hasSuffix("Waits for you, the reset is too far"))
    #expect(UsageWait.summary([held]).hasSuffix("No automatic restart is scheduled."))
    #expect(held.restartNotice(now: .now, timeZone: .gmt, locale: .current) == nil)
    let client = try await mac.client([.chat(chat)])
    defer { Task { await client.stop() } }
    let generation = try #require(await client.chatActionGeneration)
    await #expect(throws: CommandError.self) { try await held.apply(on: client, generation: generation) }
    let other = owner.accounts[2].name
    let reply = try await client.updateChat(chat, account: other, generation: generation, expectedHostID: mac.id)
    #expect(reply == chat)
    let update = BNUpdateChat.with { $0.chatID = chat.chatID; $0.account = other }
    #expect(await mac.commands == [.updateChat(update)])
    work.chats[0].continuesAtMs = 1
    #expect(!UsageWait.resetTooFar(work.chats[0]))
    #expect(UsageWait.list(in: work) == nil)
    work.chats[0].clearResetTooFar()
    let resumed = try #require(UsageWait.list(in: work)?.first)
    #expect(resumed.automatic && resumed.canChangeRestart && !resumed.resetTooFar)
    #expect(!resumed.confirmsChange(from: held))
    work.chats[0] = chat
    work.chats[0].state = .idle
    #expect(!UsageWait.resetTooFar(work.chats[0]))
}

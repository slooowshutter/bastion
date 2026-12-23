import Testing
@testable import BastionKit

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a4495_toolsCannotFollowTheSameChatToAnotherConnection(_ version: UInt32) async throws {
    let host = BastionID.make(), replacement = BastionID.make()
    let org = BastionID.make(), space = BastionID.make(), id = BastionID.make()
    let chat = "café"
    let key = "builtin:claude:Read"
    func out(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
        .init(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
    }
    func back(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
        .init(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(BNHostMessage.with { $0.body = body }))
    }
    func start(_ mac: String) throws -> [ReplayLine] {
        try [out(.hello(.with { $0.protocol = Limits.protocolVersion })),
             back(.welcome(.with { $0.protocol = version; $0.hostID = mac })),
             out(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name }))]
    }
    func reply(_ result: BNCommandResult.OneOf_Result) throws -> ReplayLine {
        try back(.commandResult(.with { $0.commandID = id; $0.result = result }))
    }
    let read = try out(.command(.with { $0.commandID = id; $0.listChatTools.chatID = chat }))
    let action = BNSetToolState.with {
        $0.organizationID = org; $0.workspaceID = space; $0.key = key; $0.state = .off
    }
    let write = try out(.command(.with { $0.commandID = id; $0.setToolState = action }))
    let list = try reply(.chatTools(.with { $0.chatID = chat }))
    let wrong = try reply(.chatTools(.with { $0.chatID = "cafe\u{301}" }))
    let denied = try reply(.error(.with { $0.code = .toolFailed; $0.message = "Private failure" }))
    let done = try reply(.done(.init()))
    let wire = ReplayDialer(connections: [
        try start(host) + [read, wrong, read, list, write, denied, write],
        try start(replacement) + [read, list, write, done, read]
    ])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    func switchOff(_ generation: Int, _ mac: String, workspace: String, state: BNToolState = .off) async throws {
        try await client.setToolState(organizationID: org, workspaceID: workspace, key: key, state: state,
                                      generation: generation, expectedHostID: mac)
    }
    let original = try await ready91(client)
    await #expect(throws: CommandError.self) {
        try await client.listChatTools(chat, generation: original, expectedHostID: host)
    }
    let first = try await client.listChatTools(chat, generation: original, expectedHostID: host)
    #expect(first.chatID.utf8.elementsEqual(chat.utf8))
    await #expect(throws: CommandError.self) { try await switchOff(original, host, workspace: "") }
    await #expect(throws: CommandError.self) { try await switchOff(original, host, workspace: space, state: .unspecified) }
    do {
        try await switchOff(original, host, workspace: space)
        Issue.record("A refused tool switch succeeded")
    } catch let failure as CommandError {
        #expect(failure.code == .toolFailed)
        #expect(!failure.message.contains("Private"))
    }
    await #expect(throws: ConnectionError.stopped) { try await switchOff(original, host, workspace: space) }
    let current = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await switchOff(original, replacement, workspace: space) }
    await #expect(throws: ConnectionError.stopped) { try await switchOff(current, host, workspace: space) }
    await #expect(throws: ConnectionError.stopped) {
        try await client.listChatTools(chat, generation: current, expectedHostID: host)
    }
    _ = try await client.listChatTools(chat, generation: current, expectedHostID: replacement)
    try await switchOff(current, replacement, workspace: space)
    let sent = try await wire.clientFramesByConnection().map { frames in
        try frames.compactMap { frame -> BNSetToolState? in
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame),
                  case .command(let command) = packet.body, case .setToolState(let request) = command.body
            else { return nil }
            return request
        }
    }
    #expect(sent == [[action, action], [action]])
    #expect(await wire.allMismatches().isEmpty)
}

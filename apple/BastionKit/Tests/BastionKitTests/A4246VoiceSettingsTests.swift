import Foundation
import Testing
@testable import BastionKit

@MainActor @Test func a4246_voiceSettingsStayOnTheSelectedConnectionAndPreserveHostReplies() async throws {
    let host = BastionID.make()
    let voice = BNVoiceSettings.with {
        $0.music = "little"
        $0.voiceID = "azure:fixture"
        $0.voiceName = "Sample"
        $0.stored = true
    }
    let save = BNCommand.OneOf_Body.setVoiceSettings(.with {
        $0.music = voice.music
        $0.voiceID = voice.voiceID
        $0.voiceName = voice.voiceName
    })
    let exchanges: [(BNCommand.OneOf_Body, BNCommandResult.OneOf_Result)] = [
        (.readVoiceSettings(.init()), .voiceSettings(voice)),
        (.listVoices(.init()), .voices(.with { $0.voices = [.with { $0.voiceID = voice.voiceID }] })),
        (save, .voiceSettings(voice)),
        (.readVoiceAgent(.init()), .voiceAgent(.init())),
        (.setVoiceAgent(.with { $0.dictation = "azure" }), .voiceAgent(.with { $0.dictation = "azure" })),
        (.setVoiceAgent(.with { $0.ears = "unknown" }), .error(.with { $0.code = .invalidArgument }))
    ]
    var frames = [ReplayLine]()
    func send(_ message: BNClientMessage) throws {
        frames.append(.init(n: frames.count, conn: 1, direction: .client, frame: try FrameCodec.encode(message)))
    }
    func answer(_ message: BNHostMessage) throws {
        frames.append(.init(n: frames.count, conn: 1, direction: .host, frame: try FrameCodec.encode(message)))
    }
    try send(.with { $0.hello.protocol = Limits.protocolVersion })
    try answer(.with { $0.welcome.protocol = Limits.protocolVersion; $0.welcome.hostID = host })
    try send(.with { $0.subscribe.handle = 1; $0.subscribe.stream = StreamName.host.name })
    let handshake = frames
    // The host received the write, but disconnected before its answer arrived.
    try send(.with { $0.command.commandID = BastionID.make(); $0.command.body = save })
    let first = frames
    frames = handshake
    for (command, result) in exchanges {
        let id = BastionID.make()
        try send(.with { $0.command.commandID = id; $0.command.body = command })
        try answer(.with { $0.commandResult.commandID = id; $0.commandResult.result = result })
    }
    try send(.with { $0.command.readVoiceSettings = .init() })
    let wire = ReplayDialer(connections: [first, frames])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let original = try await ready91(client)
    let cancelled = Task { @MainActor in
        try await client.runVoiceSettings(save, generation: original, expectedHostID: host)
    }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    await #expect(throws: ConnectionError.stopped) {
        try await client.runVoiceSettings(save, generation: original, expectedHostID: BastionID.make())
    }
    for command in [BNCommand.OneOf_Body.previewVoice(.init()), .listTalks(.init()), .listVoiceProviders(.init())] {
        await #expect(throws: CommandError.self) {
            try await client.runVoiceSettings(command, generation: original, expectedHostID: host)
        }
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.runVoiceSettings(save, generation: original, expectedHostID: host)
    }
    let current = try await ready91(client)
    #expect(current != original)
    await #expect(throws: ConnectionError.stopped) {
        try await client.runVoiceSettings(save, generation: original, expectedHostID: host)
    }
    for (command, result) in exchanges {
        let reply = try await client.runVoiceSettings(command, generation: current, expectedHostID: host)
        #expect(reply.result == result)
    }
    let requests = try await wire.clientFramesByConnection().map { frames in
        try frames.compactMap { data -> BNCommand.OneOf_Body? in
            guard case .message(let packet) = try FrameCodec.decodeFromClient(data),
                  case .command(let command) = packet.body else { return nil }
            return command.body
        }
    }
    #expect(requests == [[save], exchanges.map { $0.0 }])
    #expect(await wire.allMismatches().isEmpty)
}

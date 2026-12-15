import Foundation
import Testing
@testable import BastionKit

@MainActor @Test func a4398_aLostBuildReplyRequiresAnotherExplicitStartOnTheCurrentConnection() async throws {
    let host = BastionID.make()
    let start = BNStartBuild.with {
        $0.askID = BastionID.make()
        $0.ideaID = BastionID.make()
        $0.projectID = BastionID.make()
    }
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
    let id = BastionID.make()
    try send(.with { $0.command.commandID = id; $0.command.startBuild = start })
    let lost = frames
    try answer(.with { $0.commandResult.commandID = id; $0.commandResult.ask.askID = start.askID })
    // Keep the second connection open after the host's reply.
    try send(.with { $0.command.listAsks = .init() })
    let wire = ReplayDialer(connections: [lost, frames])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let original = try await ready91(client)
    let cancelled = Task { @MainActor in
        try await client.runReviewedBuild(start, generation: original, expectedHostID: host)
    }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    await #expect(throws: ConnectionError.stopped) {
        try await client.runReviewedBuild(start, generation: original, expectedHostID: BastionID.make())
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.runReviewedBuild(start, generation: original, expectedHostID: host)
    }
    let current = try await ready91(client)
    #expect(current != original)
    await #expect(throws: ConnectionError.stopped) {
        try await client.runReviewedBuild(start, generation: original, expectedHostID: host)
    }
    let before = await wire.clientFramesByConnection()
    #expect(before.count == 2)
    let second = try #require(before.last)
    let submitted = try second.contains { data in
        guard case .message(let packet) = try FrameCodec.decodeFromClient(data),
              case .command = packet.body else { return false }
        return true
    }
    #expect(!submitted)
    let reply = try await client.runReviewedBuild(start, generation: current, expectedHostID: host)
    #expect(reply.ask.askID == start.askID)
    let starts = try await wire.clientFramesByConnection().map { frames in
        try frames.compactMap { data -> BNStartBuild? in
            guard case .message(let packet) = try FrameCodec.decodeFromClient(data),
                  case .command(let command) = packet.body, case .startBuild(let sent) = command.body else { return nil }
            return sent
        }
    }
    #expect(starts == [[start], [start]])
    #expect(await wire.allMismatches().isEmpty)
}

import Foundation
import Testing
@testable import BastionKit

/// The host accepts a command, then drops the link before acknowledging it.
private actor WorkspaceStartHost: TransportDialer {
    private(set) var received: [String] = []

    func dial() -> any Transport { Link(host: self) }

    private func accepts(_ id: String) -> Bool {
        received.append(id)
        return received.count > 1
    }

    private struct Link: Transport {
        let host: WorkspaceStartHost
        let replies = AsyncStream<Data>.makeStream()

        func receive() async throws -> Data? {
            var stream = replies.stream.makeAsyncIterator()
            return await stream.next()
        }

        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var response = BNHostMessage()
            switch packet.body {
            case .hello:
                response.welcome.protocol = Limits.protocolVersion
            case .ping(let ping):
                response.pong.nonce = ping.nonce
            case .command(let command):
                guard await host.accepts(command.commandID) else {
                    replies.continuation.finish()
                    return
                }
                response.commandResult.commandID = command.commandID
                response.commandResult.done = BNDone()
            default:
                return
            }
            replies.continuation.yield(try FrameCodec.encode(response))
        }

        func close() async { replies.continuation.finish() }
    }

    nonisolated func connection() -> Connection {
        Connection(dialer: self, credentials: Credentials(deviceID: BastionID.make(), token: BastionID.make(), build: "test"))
    }
}

private func a3215Ready(_ connection: Connection) async {
    for await event in connection.events {
        if case .state(.ready) = event { return }
    }
}

@Test(arguments: [BNCommand.OneOf_Body.createWorkspace(BNCreateWorkspace()), .createChat(BNCreateChat()), .sendPrompt(BNSendPrompt())])
func a3215_lostResultNeverReplaysAndStaleGenerationCannotEnqueue(_ command: BNCommand.OneOf_Body) async throws {
    let host = WorkspaceStartHost()
    let connection = host.connection()
    await connection.start()
    await a3215Ready(connection)
    let generation = try #require(await connection.chatActionGeneration)
    await #expect(throws: ConnectionError.stopped) {
        try await connection.runWorkspaceStart(command, generation: generation)
    }
    await a3215Ready(connection)
    let current = try #require(await connection.chatActionGeneration)
    #expect(current != generation)
    await #expect(throws: ConnectionError.stopped) {
        try await connection.runWorkspaceStart(command, generation: generation)
    }
    await #expect(throws: CommandError.self) {
        try await connection.runWorkspaceStart(.listModels(BNListModels()), generation: current)
    }
    #expect(await host.received.count == 1)
    #expect(await connection.waitingCommands == 0)
    _ = try await connection.runWorkspaceStart(command, generation: current)
    #expect(await host.received.count == 2)
    await connection.stop()
    await #expect(throws: ConnectionError.stopped) {
        try await connection.runWorkspaceStart(command, generation: current)
    }
    #expect(await host.received.count == 2)
}

@Test func a3215_standardCreationStillReplaysTheSameCommandID() async throws {
    let host = WorkspaceStartHost()
    let connection = host.connection()
    await connection.start()
    await a3215Ready(connection)
    let id = BastionID.make()
    _ = try await connection.run(.createWorkspace(BNCreateWorkspace()), id: id)
    #expect(await host.received == [id, id])
    await connection.stop()
}

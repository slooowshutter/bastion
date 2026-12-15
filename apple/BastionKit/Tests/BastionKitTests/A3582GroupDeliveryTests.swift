import Foundation
import Testing
@testable import BastionKit

private actor GroupHost82: TransportDialer {
    private(set) var changes: [BNCommand.OneOf_Body] = []
    let version: UInt32

    init(version: UInt32 = Limits.protocolVersion) { self.version = version }

    func dial() -> any Transport { Wire(host: self) }

    private func received(_ command: BNCommand.OneOf_Body) -> Bool {
        changes.append(command)
        return changes.count > 1
    }

    private struct Wire: Transport {
        let host: GroupHost82
        let inbound = AsyncStream<Data>.makeStream()

        func receive() async throws -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }

        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var answer = BNHostMessage()
            switch packet.body {
            case .hello: answer.welcome.protocol = host.version
            case .ping(let ping): answer.pong.nonce = ping.nonce
            case .command(let command):
                guard let body = command.body, await host.received(body) else {
                    inbound.continuation.finish()
                    return
                }
                answer.commandResult.commandID = command.commandID
                answer.commandResult.done = BNDone()
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(answer))
        }

        func close() async { inbound.continuation.finish() }
    }

    nonisolated func client() -> Connection {
        Connection(dialer: self, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    }
}

private func ready82(_ connection: Connection) async throws -> Int {
    for await event in connection.events { if case .state(.ready) = event { break } }
    return try #require(await connection.chatActionGeneration)
}

@Test(arguments: [
    BNCommand.OneOf_Body.upsertWorkspaceGroup(BNUpsertWorkspaceGroup()),
    .removeWorkspaceGroup(BNRemoveWorkspaceGroup()), .setWorkspaceGroup(BNSetWorkspaceGroup()),
    .reorderWorkspaceGroups(BNReorderWorkspaceGroups())
])
func a3582_noGroupOperationReplaysOnLossOfAReply(_ change: BNCommand.OneOf_Body) async throws {
    let host = GroupHost82()
    let client = host.client()
    await client.start()
    let generation = try await ready82(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.runWorkspaceGroup(change, generation: generation)
    }
    let next = try await ready82(client)
    #expect(next != generation)
    await #expect(throws: ConnectionError.stopped) {
        try await client.runWorkspaceGroup(change, generation: generation)
    }
    await #expect(throws: CommandError.self) {
        try await client.runWorkspaceGroup(.listModels(BNListModels()), generation: next)
    }
    #expect(await host.changes == [change])
    let reply = try await client.runWorkspaceGroup(change, generation: next)
    #expect(reply == .done(BNDone()))
    #expect(await host.changes == [change, change])
    await client.stop()
}

@Test func a3582_oldHostsReceiveNoGroupChanges() async throws {
    let host = GroupHost82(version: 1)
    let client = host.client()
    await client.start()
    let generation = try await ready82(client)
    await #expect(throws: CommandError.self) {
        try await client.runWorkspaceGroup(.removeWorkspaceGroup(BNRemoveWorkspaceGroup()), generation: generation)
    }
    #expect(await host.changes.isEmpty)
    await client.stop()
}

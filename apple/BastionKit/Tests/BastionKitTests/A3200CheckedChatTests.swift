import Foundation
import Testing
@testable import BastionKit

private actor ActionDialer: TransportDialer {
    let version: UInt32
    private(set) var received: [BNCommand.OneOf_Body] = []

    init(_ version: UInt32) { self.version = version }

    func dial() -> any Transport { Link(host: self) }

    func record(_ command: BNCommand) -> Bool {
        if let body = command.body { received.append(body) }
        return received.count == 1
    }

    struct Link: Transport {
        let host: ActionDialer
        let replies = AsyncStream<Data>.makeStream()

        func receive() async throws -> Data? {
            var stream = replies.stream.makeAsyncIterator()
            return await stream.next()
        }

        func send(_ frame: Data) async throws {
            guard case .message(let request) = try FrameCodec.decodeFromClient(frame) else { return }
            var response = BNHostMessage()
            switch request.body {
            case .hello: response.welcome.protocol = host.version
            case .ping(let ping): response.pong.nonce = ping.nonce
            case .command(let command):
                // Drop only the first reply. An unsafe replay would succeed on the next link.
                if await host.record(command) { replies.continuation.finish(); return }
                response.commandResult.commandID = command.commandID
                response.commandResult.done = BNDone()
            default: return
            }
            replies.continuation.yield(try FrameCodec.encode(response))
        }

        func close() async { replies.continuation.finish() }
    }

    nonisolated func connect() async -> Connection {
        let connection = Connection(dialer: self, credentials: Credentials(deviceID: BastionID.make(), token: BastionID.make(), build: "test"))
        await connection.start()
        await waitReady(connection)
        return connection
    }
}

private func waitReady(_ connection: Connection) async {
    for await event in connection.events {
        if case .state(.ready) = event { return }
    }
}

@Test func a3200_lostChatActionNeverReplaysAndAnotherGenerationCannotSendTheOldAction() async throws {
    let host = ActionDialer(Limits.protocolVersion)
    let connection = await host.connect()
    let generation = try #require(await connection.chatActionGeneration)
    var action = BNCheckedChatAction()
    action.expected.chatID = "lead"
    action.expected.lastSeq = 10
    action.interrupt.chatID = "lead"
    await #expect(throws: ConnectionError.stopped) {
        try await connection.checkedChatAction(action, generation: generation)
    }
    await waitReady(connection)
    let next = try #require(await connection.chatActionGeneration)
    #expect(next != generation)
    await #expect(throws: ConnectionError.stopped) {
        try await connection.checkedChatAction(action, generation: generation)
    }
    var retry = BNCheckedChatAction()
    retry.expected.chatID = "other"
    retry.retry.chatID = "other"
    try await connection.checkedChatAction(retry, generation: next)
    #expect(await host.received == [.checkedChatAction(action), .checkedChatAction(retry)])
    #expect(await connection.waitingCommands == 0)
    await connection.stop()
    #expect(await connection.chatActionGeneration == nil)
    await #expect(throws: ConnectionError.stopped) {
        try await connection.checkedChatAction(retry, generation: next)
    }
}

@Test func a3200_olderProtocolDoesNotReceiveADashboardAction() async throws {
    let host = ActionDialer(Limits.protocolVersionMin)
    let connection = await host.connect()
    let generation = try #require(await connection.chatActionGeneration)
    await #expect(throws: CommandError.self) {
        try await connection.checkedChatAction(BNCheckedChatAction(), generation: generation)
    }
    #expect(await host.received.isEmpty)
    await connection.stop()
}

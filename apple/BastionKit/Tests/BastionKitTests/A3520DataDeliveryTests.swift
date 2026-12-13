import Foundation
import Testing

@testable import BastionKit

/// Hold every reply on the first link. The replacement link answers everything.
/// Only delivery IDs are retained, never the contents of a query.
private actor A3520Host: TransportDialer {
    private struct Link: Transport {
        let host: A3520Host
        let first: Bool
        let frames = AsyncStream<Data>.makeStream()

        func send(_ frame: Data) async throws {
            guard case .message(let request) = try FrameCodec.decodeFromClient(frame) else { return }
            var reply = BNHostMessage()
            switch request.body {
            case .hello:
                reply.welcome.protocol = Limits.protocolVersion
            case .ping(let ping):
                reply.pong.nonce = ping.nonce
            case .command(let command):
                await host.received(command.commandID)
                guard !first else { return }
                reply.commandResult.commandID = command.commandID
                switch command.body {
                case .runDataQuery: reply.commandResult.dataResult = BNDataResult()
                case .listDataConnections: reply.commandResult.dataConnections = BNDataConnectionList()
                default: reply.commandResult.done = BNDone()
                }
            default: return
            }
            frames.continuation.yield(try FrameCodec.encode(reply))
        }

        func receive() async throws -> Data? {
            var messages = frames.stream.makeAsyncIterator()
            return await messages.next()
        }

        func close() async { frames.continuation.finish() }
    }

    nonisolated let arrivals = AsyncStream<String>.makeStream()
    private var first: AsyncStream<Data>.Continuation?
    private(set) var ids: [String] = []

    func dial() -> any Transport {
        let link = Link(host: self, first: first == nil)
        if first == nil { first = link.frames.continuation }
        return link
    }

    private func received(_ id: String) {
        ids.append(id)
        arrivals.continuation.yield(id)
    }

    func disconnect() { first?.finish() }

    nonisolated func client() -> Connection {
        Connection(dialer: self, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "test"))
    }
}

private func a3520Connect(_ connection: Connection) async {
    await connection.start()
    for await event in connection.events {
        if case .state(.ready) = event { return }
    }
}

@Test func a3520_reconnectReplaysOnlyReadsInTheirOriginalOrder() async throws {
    let host = A3520Host()
    let client = host.client()
    await a3520Connect(client)
    let query = BNRunDataQuery.with { $0.runID = BastionID.make(); $0.sql = "SELECT 1" }
    let stop = BNStopDataRun.with { $0.runID = query.runID }
    let read = BNCommand.OneOf_Body.listDataConnections(BNListDataConnections())
    let commands: [BNCommand.OneOf_Body] = [read, .runDataQuery(query), .stopDataRun(stop), read]
    let ids = commands.map { _ in BastionID.make() }
    var arrivals = host.arrivals.stream.makeAsyncIterator()
    var calls: [Task<BNCommandResult, any Error>] = []
    for (command, id) in zip(commands, ids) {
        calls.append(Task { try await client.run(command, id: id) })
        #expect(await arrivals.next() == id)
    }
    await host.disconnect()
    await #expect(throws: ConnectionError.stopped) { try await calls[1].value }
    await #expect(throws: ConnectionError.stopped) { try await calls[2].value }
    #expect(try await calls[0].value.commandID == ids[0])
    #expect(try await calls[3].value.commandID == ids[3])
    #expect(await host.ids == ids + [ids[0], ids[3]])
    #expect(await client.waitingCommands == 0)
    _ = try await client.runDataQuery(query)
    try await client.stopDataRun(stop)
    #expect(await host.ids.count == ids.count + 4)
    await client.stop()
}

@Test func a3520_offlineCommandsFailImmediatelyAndCallerCancellationCleansUp() async throws {
    let host = A3520Host()
    let client = host.client()
    let query = BNRunDataQuery.with { $0.runID = BastionID.make(); $0.sql = "SELECT 1" }
    let stop = BNStopDataRun.with { $0.runID = query.runID }
    await #expect(throws: ConnectionError.stopped) { try await client.runDataQuery(query) }
    await #expect(throws: ConnectionError.stopped) { try await client.stopDataRun(stop) }
    #expect(await client.waitingCommands == 0)
    await a3520Connect(client)
    var arrivals = host.arrivals.stream.makeAsyncIterator()
    for command in [BNCommand.OneOf_Body.runDataQuery(query), .stopDataRun(stop)] {
        let id = BastionID.make()
        let waiting = Task { try await client.run(command, id: id) }
        #expect(await arrivals.next() == id)
        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
        #expect(await client.waitingCommands == 0)
    }
    #expect(await host.ids.count == 2)
    await client.stop()
}

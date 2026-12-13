import Foundation
import Testing

@testable import BastionKit

/// A lost reply can mean the host already saved the key. Record only command IDs.
private actor VaultHost: TransportDialer {
    private struct Link: Transport {
        let host: VaultHost
        let replies = AsyncStream<Data>.makeStream()
        let reply: Bool

        func send(_ frame: Data) async throws {
            guard case .message(let message) = try FrameCodec.decodeFromClient(frame) else { return }
            var answer = BNHostMessage()
            switch message.body {
            case .hello:
                answer.welcome.protocol = Limits.protocolVersion
            case .command(let command):
                await host.received(command.commandID)
                guard reply else { return }
                answer.commandResult.commandID = command.commandID
                answer.commandResult.done = BNDone()
            case .ping(let ping):
                answer.pong.nonce = ping.nonce
            default: return
            }
            replies.continuation.yield(try FrameCodec.encode(answer))
        }

        func receive() async throws -> Data? {
            var frames = replies.stream.makeAsyncIterator()
            return await frames.next()
        }

        func close() async { replies.continuation.finish() }
    }

    nonisolated let arrivals = AsyncStream<String>.makeStream()
    private var first: AsyncStream<Data>.Continuation?
    private(set) var ids: [String] = []

    func dial() -> any Transport {
        let link = Link(host: self, reply: first != nil)
        if first == nil { first = link.replies.continuation }
        return link
    }

    func cut() { first?.finish() }

    private func received(_ id: String) {
        ids.append(id)
        arrivals.continuation.yield(id)
    }

    nonisolated func connection() -> Connection {
        Connection(dialer: self, credentials: Credentials(deviceID: BastionID.make(), token: BastionID.make(), build: "test"))
    }
}

private func writes(_ marker: String) -> [BNCommand.OneOf_Body] {
    var key = BNSetVaultKey()
    key.value = marker
    var pool = BNChangeVaultPool()
    pool.checked.save = key
    var provider = BNSetVoiceProvider()
    provider.key = marker
    return [
        .setVaultKey(key), .removeVaultKey(BNRemoveVaultKey()), .changeVaultPool(pool),
        .setVoiceProvider(provider), .removeVoiceProvider(BNRemoveVoiceProvider()),
    ]
}

private func ready(_ connection: Connection) async {
    await connection.start()
    for await event in connection.events {
        if case .state(.ready) = event { return }
    }
}

@Test func a3188_lostVaultWritesAreNeverReplayedAndReadsKeepTheirIDsAndOrder() async throws {
    let host = VaultHost()
    let connection = host.connection()
    let marker = BastionID.make()
    await ready(connection)
    var arrivals = host.arrivals.stream.makeAsyncIterator()
    var ids: [String] = []
    let commands = [.listVault(BNListVault())] + writes(marker) + [.listVoiceProviders(BNListVoiceProviders())]
    var calls: [Task<BNCommandResult, any Error>] = []
    for command in commands {
        let id = BastionID.make()
        ids.append(id)
        calls.append(Task { try await connection.run(command, id: id) })
        #expect(await arrivals.next() == id)
    }
    await host.cut()
    for (index, call) in calls.enumerated() {
        if index == 0 || index == calls.count - 1 {
            #expect(try await call.value.commandID == ids[index])
        } else {
            do {
                _ = try await call.value
                Issue.record("A write with a lost reply must fail")
            } catch {
                let message = String(describing: error)
                #expect(message.contains("confirmed"))
                #expect(message.contains("Refresh the Vault"))
                let leaked = message.contains(marker)
                #expect(!leaked)
            }
        }
    }
    #expect(await host.ids == ids + [ids[0], ids[ids.count - 1]])
    for command in writes(marker) {
        let id = BastionID.make()
        #expect(try await connection.run(command, id: id).commandID == id)
    }
    #expect(await connection.waitingCommands == 0)
    await connection.stop()
}

@Test func a3188_offlineWritesNeverWaitAndCancellationAndStopFinishEachWaiterOnce() async {
    let host = VaultHost()
    let connection = host.connection()
    let commands = writes(BastionID.make())
    for command in commands {
        do {
            _ = try await connection.run(command)
            Issue.record("An offline write must be refused")
        } catch {
            #expect(String(describing: error).contains("offline"))
        }
    }
    #expect(await connection.waitingCommands == 0)
    await ready(connection)
    var arrivals = host.arrivals.stream.makeAsyncIterator()
    let cancelled = Task { try await connection.run(commands[0]) }
    _ = await arrivals.next()
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    let stopped = Task { try await connection.run(commands[1]) }
    _ = await arrivals.next()
    await connection.stop()
    await #expect(throws: ConnectionError.stopped) { try await stopped.value }
    #expect(await connection.waitingCommands == 0)
    #expect(await host.ids.count == 2)
}

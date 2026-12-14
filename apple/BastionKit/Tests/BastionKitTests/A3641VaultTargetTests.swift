import Foundation
import Testing
@testable import BastionKit

private actor VaultTarget41: TransportDialer {
    let identity = "café"
    let version: UInt32
    private(set) var received = 0

    init(version: UInt32 = Limits.protocolVersion) { self.version = version }
    func dial() -> any Transport { Wire(host: self) }
    private func record() { received += 1 }

    private struct Wire: Transport {
        let host: VaultTarget41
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
                answer.welcome.hostID = host.identity
            case .ping(let ping): answer.pong.nonce = ping.nonce
            case .command(let command):
                await host.record()
                if case .removeVaultKey = command.body {
                    inbound.continuation.finish()
                    return
                }
                answer.commandResult.commandID = command.commandID
                answer.commandResult.done = BNDone()
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(answer))
        }
    }
}

@Test func a3641_onlyThePinnedWelcomeCanReceiveVaultCommands() async throws {
    let host = VaultTarget41()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    let generation = try await ready91(client)
    let setup = BNChangeVaultPool.with { $0.configureElevenlabs = .init() }
    for id in ["", " ", "other", "cafe\u{301}"] {
        await #expect(throws: ConnectionError.stopped) {
            try await client.runVaultCommand(.setVoiceProvider(.init()), generation: generation, expectedHostID: id)
        }
    }
    for body: BNCommand.OneOf_Body in [.changeVaultPool(setup), .readMachineHealth(.init())] {
        await #expect(throws: CommandError.self) {
            try await client.runVaultCommand(body, generation: generation, expectedHostID: host.identity)
        }
    }
    #expect(await host.received == 0)
    _ = try await client.runVaultCommand(.changeVaultPool(setup), generation: generation, expectedHostID: nil)
    _ = try await client.runVaultCommand(.listVoiceProviders(.init()), generation: generation, expectedHostID: host.identity)
    _ = try await client.runVaultCommand(.readXAccount(.init()), generation: generation, expectedHostID: host.identity)
    #expect(await host.received == 3)
    await client.stop()
}

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a3641_aDroppedWriteCannotFollowTheConnection(_ version: UInt32) async throws {
    let host = VaultTarget41(version: version)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    let original = try await ready91(client)
    if version == 1 {
        await #expect(throws: CommandError.self) {
            try await client.runVaultCommand(.listVault(.init()), generation: original, expectedHostID: nil)
        }
        #expect(await host.received == 0)
    } else {
        do {
            _ = try await client.runVaultCommand(.removeVaultKey(.init()), generation: original, expectedHostID: host.identity)
            Issue.record("An unconfirmed write completed")
        } catch {
            #expect(String(describing: error).contains("before the machine confirmed"))
        }
        let fresh = try await ready91(client)
        await #expect(throws: ConnectionError.stopped) {
            try await client.runVaultCommand(.changeVaultPool(.init()), generation: original, expectedHostID: host.identity)
        }
        _ = try await client.runVaultCommand(.listVault(.init()), generation: fresh, expectedHostID: host.identity)
        #expect(await host.received == 2)
    }
    await client.stop()
}

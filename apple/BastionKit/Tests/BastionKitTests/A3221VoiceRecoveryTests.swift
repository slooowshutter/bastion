import Foundation
import Testing
@testable import BastionKit

private actor VoiceRecoveryHost: TransportDialer {
    private(set) var changes = 0

    func dial() -> any Transport { Link(host: self) }

    private func receiveSetup() -> Bool {
        changes += 1
        return changes > 1
    }

    private struct Link: Transport {
        let host: VoiceRecoveryHost
        let frames = AsyncStream<Data>.makeStream()

        func send(_ frame: Data) async throws {
            guard case .message(let request) = try FrameCodec.decodeFromClient(frame) else { return }
            var answer = BNHostMessage()
            switch request.body {
            case .hello:
                answer.welcome.protocol = Limits.protocolVersion
            case .command(let command):
                if case .changeVaultPool(let pool) = command.body, case .configureElevenlabs = pool.action {
                    if !(await host.receiveSetup()) { return frames.continuation.finish() }
                }
                answer.commandResult.commandID = command.commandID
                answer.commandResult.vault = BNVault()
            case .ping(let ping):
                answer.pong.nonce = ping.nonce
            default: return
            }
            frames.continuation.yield(try FrameCodec.encode(answer))
        }

        func receive() async throws -> Data? {
            var reader = frames.stream.makeAsyncIterator()
            return await reader.next()
        }

        func close() async { frames.continuation.finish() }
    }
}

@Test func a3221_lostSetupReplyRequiresRefreshWithoutReplayingEitherValue() async throws {
    let host = VoiceRecoveryHost()
    let connection = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: BastionID.make(), build: "test"))
    let agent = BastionID.make()
    let key = BastionID.make()
    let setup = BNChangeVaultPool.with {
        $0.providerID = "elevenlabs"
        $0.configureElevenlabs.settings.agentID = agent
        $0.configureElevenlabs.settings.apiKey = key
    }
    await connection.start()
    for await event in connection.events {
        if case .state(.ready) = event { break }
    }
    do {
        _ = try await connection.run(.changeVaultPool(setup))
        Issue.record("A lost setup reply must be reported")
    } catch {
        let message = String(describing: error)
        let exposed = message.contains(agent) || message.contains(key)
        #expect(!exposed && message.contains("Refresh the Vault"))
    }
    _ = try await connection.run(.listVault(BNListVault()))
    #expect(await host.changes == 1)
    await connection.stop()
}

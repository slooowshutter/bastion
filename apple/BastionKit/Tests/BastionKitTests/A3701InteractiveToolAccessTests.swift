import Foundation
import Testing
@testable import BastionKit

private actor ManualAccessHost: TransportDialer {
    let version: UInt32
    private(set) var requests: [String] = []

    init(_ version: UInt32) { self.version = version }
    func dial() -> any Transport { Wire(host: self) }

    private func received(_ chat: String) -> Int {
        requests.append(chat)
        return requests.count
    }

    private struct Wire: Transport {
        let host: ManualAccessHost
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
            case .hello: answer.welcome.protocol = host.version
            case .ping(let ping): answer.pong.nonce = ping.nonce
            case .command(let command):
                guard case .listChatTools(let request) = command.body else {
                    Issue.record("Unexpected tool command")
                    inbound.continuation.finish()
                    return
                }
                let index = await host.received(request.chatID)
                if index == 1 { inbound.continuation.finish(); return }
                answer.commandResult.commandID = command.commandID
                switch request.chatID {
                case "refuse":
                    answer.commandResult.error.code = .failedPrecondition
                    answer.commandResult.error.message = "unexpected host detail"
                case "wrong":
                    answer.commandResult.chatTools.chatID = "elsewhere"
                default:
                    answer.commandResult.chatTools.chatID = request.chatID
                    answer.commandResult.chatTools.builtinKnown = true
                }
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(answer))
        }
    }
}

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a3701_explicitToolCheckCannotFollowAReconnect(_ version: UInt32) async throws {
    let host = ManualAccessHost(version)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    let first = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.checkToolAccess(chatID: "bad id", generation: first)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.checkToolAccess(chatID: "dropped", generation: first)
    }
    let fresh = try await ready91(client)
    #expect(first != fresh)
    await #expect(throws: ConnectionError.stopped) {
        try await client.checkToolAccess(chatID: "stale", generation: first)
    }
    await #expect(throws: CommandError.self) {
        try await client.checkToolAccess(chatID: "wrong", generation: fresh)
    }
    await #expect(throws: CommandError(code: .failedPrecondition, message: "The host could not check tool access.")) {
        try await client.checkToolAccess(chatID: "refuse", generation: fresh)
    }
    let result = try await client.checkToolAccess(chatID: "retry", generation: fresh)
    #expect(result.rows.isEmpty && !result.incomplete)
    #expect(await host.requests == ["dropped", "wrong", "refuse", "retry"])
    await client.stop()
}

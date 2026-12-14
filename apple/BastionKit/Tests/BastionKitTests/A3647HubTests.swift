import Foundation
import Testing
@testable import BastionKit

private actor Hub47: TransportDialer {
    let identity = "café"
    let server = BastionID.make()
    let flow = BastionID.make()
    enum Reply: Sendable { case ordinary, wrong, refused, malformed, dropped }
    private var mode: Reply = .ordinary
    private(set) var received: [String] = []
    func dial() -> any Transport { Wire(host: self) }
    func answer(_ mode: Reply) { self.mode = mode }
    private func respond(_ command: BNCommand) -> BNCommandResult? {
        var result = BNCommandResult()
        result.commandID = command.commandID
        switch command.body {
        case .beginMcpLogin(let request):
            received.append("begin")
            result.mcpLogin.flowID = mode == .malformed ? "unknown" : flow
            if request.serverID == server { result.mcpLogin.authorizeURL = "https://example.invalid/login" }
        case .finishMcpLogin(let request):
            received.append("finish")
            result.mcpServer.serverID = request.flowID == flow ? request.serverID : ""
        case .reconnectMcpServer(let request):
            received.append("reconnect")
            result.mcpServer.serverID = mode == .wrong ? BastionID.make() : request.serverID
        default:
            received.append("unrelated")
        }
        switch mode {
        case .dropped: return nil
        case .refused: result.error.code = .failedPrecondition
        case .wrong: if case .beginMcpLogin = command.body { result.done = BNDone() }
        default: break
        }
        return result
    }

    private struct Wire: Transport {
        let host: Hub47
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
                answer.welcome.protocol = Limits.protocolVersion
                answer.welcome.hostID = host.identity
            case .ping(let ping): answer.pong.nonce = ping.nonce
            case .command(let command):
                guard let result = await host.respond(command) else {
                    inbound.continuation.finish()
                    return
                }
                answer.commandResult = result
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(answer))
        }
    }

    nonisolated var begin: BNCommand.OneOf_Body {
        .beginMcpLogin(.with { $0.serverID = server; $0.redirectPort = UInt32(UInt16.max) })
    }

    nonisolated var retry: BNCommand.OneOf_Body {
        .reconnectMcpServer(.with { $0.serverID = server })
    }
}

@Test func a3647_hubActionsAreBoundToOneMacAndOneGeneration() async throws {
    let host = Hub47()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    let generation = try await ready91(client)
    for pin in ["", " ", "different", "cafe\u{301}"] {
        await #expect(throws: ConnectionError.stopped) {
            try await client.runHubCommand(host.begin, generation: generation, expectedHostID: pin)
        }
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.runHubCommand(host.retry, generation: generation - 1, expectedHostID: nil)
    }
    for body: BNCommand.OneOf_Body in [
        .reconnectMcpServer(.init()), .removeMcpServer(.with { $0.serverID = host.server }),
        .beginMcpLogin(.with { $0.serverID = host.server }),
        .beginMcpLogin(.with { $0.serverID = host.server; $0.redirectPort = UInt32(UInt16.max) + 1 }),
        .finishMcpLogin(.with { $0.serverID = host.server })
    ] {
        await #expect(throws: CommandError.self) {
            try await client.runHubCommand(body, generation: generation, expectedHostID: nil)
        }
    }
    #expect(await host.received.isEmpty)
    let login = try await client.runHubCommand(host.begin, generation: generation, expectedHostID: host.identity)
    guard case .mcpLogin(let start) = login else { Issue.record("No login"); await client.stop(); return }
    #expect(start.flowID == host.flow)
    let finish = BNFinishMcpLogin.with { $0.serverID = host.server; $0.flowID = start.flowID }
    for body: BNCommand.OneOf_Body in [.finishMcpLogin(finish), host.retry] {
        let reply = try await client.runHubCommand(body, generation: generation, expectedHostID: host.identity)
        guard case .mcpServer(let item) = reply else { Issue.record("No server"); continue }
        #expect(item.serverID == host.server)
    }
    #expect(await host.received == ["begin", "finish", "reconnect"])
    await client.stop()
}

@Test func a3647_wrongReplyRefusalAndDroppedCommandsDoNotConfirmAHubAction() async throws {
    let host = Hub47()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    let generation = try await ready91(client)
    for (mode, body): (Hub47.Reply, BNCommand.OneOf_Body) in [
        (.malformed, host.begin), (.wrong, host.begin), (.wrong, host.retry), (.refused, host.retry)
    ] {
        await host.answer(mode)
        await #expect(throws: CommandError.self) {
            try await client.runHubCommand(body, generation: generation, expectedHostID: host.identity)
        }
    }
    await host.answer(.dropped)
    await #expect(throws: (any Error).self) {
        try await client.runHubCommand(host.retry, generation: generation, expectedHostID: nil)
    }
    let fresh = try await ready91(client)
    #expect(fresh != generation)
    await host.answer(.ordinary)
    _ = try await client.runHubCommand(host.begin, generation: fresh, expectedHostID: nil)
    #expect(await host.received == ["begin", "begin", "reconnect", "reconnect", "reconnect", "begin"])
    await client.stop()
}

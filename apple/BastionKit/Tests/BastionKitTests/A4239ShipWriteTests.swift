import Foundation
import Testing
@testable import BastionKit

private actor ShipWire4239: TransportDialer {
    let identity = BastionID.make()
    private(set) var writes: [BNCommand.OneOf_Body] = []

    func dial() -> any Transport { Wire(host: self) }

    private func answer(_ body: BNCommand.OneOf_Body) -> BNCommandResult.OneOf_Result? {
        writes.append(body)
        switch writes.count {
        case 1: return .error(.with { $0.code = .failedPrecondition })
        case 2: return .done(.init())
        case 3: return .pullRequest(.with { $0.number = 1 })
        default: return nil
        }
    }

    private struct Wire: Transport {
        let host: ShipWire4239
        let inbound = AsyncStream<Data>.makeStream()

        func receive() async -> Data? {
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
                guard let body = command.body, let reply = await host.answer(body) else {
                    inbound.continuation.finish()
                    return
                }
                answer.commandResult.commandID = command.commandID
                answer.commandResult.result = reply
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(answer))
        }
    }
}

@Test func a4239_onlyWritesOnTheConnectionThatReviewedTheBranch() async throws {
    let host = ShipWire4239()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let id = BastionID.make()
    let push = BNCommand.OneOf_Body.pushBranch(.with { $0.workspaceID = id })
    let confirmed = BNCommand.OneOf_Body.pushBranch(.with { $0.workspaceID = id; $0.force = true })
    let create = BNCommand.OneOf_Body.createPullRequest(.with { $0.workspaceID = id; $0.title = "Review"; $0.draft = true })
    func send(_ body: BNCommand.OneOf_Body) async throws {
        try await client.runShipWrite(body, generation: generation, expectedHostID: host.identity)
    }
    await #expect(throws: CommandError.self) { try await send(.listTerminals(.init())) }
    await #expect(throws: ConnectionError.self) {
        try await client.runShipWrite(push, generation: generation, expectedHostID: BastionID.make())
    }
    #expect(await host.writes.isEmpty)
    do {
        try await send(push)
        Issue.record("Expected an origin refusal")
    } catch let error as CommandError {
        #expect(error.code == .failedPrecondition)
    }
    try await send(confirmed)
    try await send(create)
    await #expect(throws: ConnectionError.self) { try await send(confirmed) }
    let next = try await ready91(client)
    #expect(next != generation)
    await #expect(throws: ConnectionError.self) { try await send(create) }
    #expect(await host.writes == [push, confirmed, create, confirmed])
}

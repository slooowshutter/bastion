import Foundation
import Testing
@testable import BastionKit

@Test func a3925_onlyASavedIdeaOnASupportingHostCanBeOffered() throws {
    let legacy = "10000000-0000-1000-8000-10000000000a"
    let request = try #require(BNDeleteIdea(savedID: legacy, createdMs: 21, editedMs: 0))
    #expect(request.ideaID == legacy && request.createdMs == 21 && request.editedMs == 0)
    for value in ["", "invalid", legacy.uppercased(), legacy + " ", legacy + "\u{0}"] {
        #expect(BNDeleteIdea(savedID: value, createdMs: 21, editedMs: 0) == nil)
    }
    #expect(BNDeleteIdea(savedID: legacy, createdMs: 0, editedMs: 0) == nil)
    #expect(BNDeleteIdea(savedID: legacy, createdMs: 21, editedMs: -1) == nil)
    var state = WorkState()
    #expect(!state.supportsIdeaDeletion)
    var reset = BNHostMessage()
    reset.resumeReset.host.snapshot.supportsIdeaDeletion = true
    WorkStore.reduce(&state, reset)
    #expect(state.supportsIdeaDeletion)
    reset.resumeReset.host.snapshot = BNHostSnapshot()
    WorkStore.reduce(&state, reset)
    #expect(!state.supportsIdeaDeletion)
}

private actor DeleteHost25: TransportDialer {
    let id = BastionID.make()
    private(set) var changes: [BNDeleteIdea] = []
    func dial() -> any Transport { Wire(host: self) }

    private func receive(_ request: BNDeleteIdea) -> Int {
        changes.append(request)
        return changes.count
    }

    private struct Wire: Transport {
        let host: DeleteHost25
        let inbound = AsyncStream<Data>.makeStream()
        func receive() async -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }
        func close() async { inbound.continuation.finish() }
        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var reply = BNHostMessage()
            switch packet.body {
            case .hello:
                reply.welcome.protocol = Limits.protocolVersion
                reply.welcome.hostID = host.id
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                guard case .deleteIdea(let request) = command.body else {
                    Issue.record("Unexpected idea command")
                    inbound.continuation.finish()
                    return
                }
                reply.commandResult.commandID = command.commandID
                switch await host.receive(request) {
                case 1:
                    inbound.continuation.finish()
                    return
                case 2:
                    reply.commandResult.error.code = .failedPrecondition
                    reply.commandResult.error.message = "Private host diagnostic"
                case 3: reply.commandResult.ideas = BNIdeaList()
                default: reply.commandResult.done = BNDone()
                }
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test func a3925_deleteIsBoundToOneConnectionAndNeverReplays() async throws {
    let host = DeleteHost25()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let request = try #require(BNDeleteIdea(savedID: BastionID.make(), createdMs: 21, editedMs: 25))
    func send(_ number: Int) async throws {
        try await client.deleteIdea(request, generation: number, expectedHostID: host.id)
    }
    await #expect(throws: CommandError.self) { try await client.run(.deleteIdea(request)) }
    await #expect(throws: ConnectionError.stopped) {
        try await client.deleteIdea(request, generation: generation, expectedHostID: BastionID.make())
    }
    await #expect(throws: CommandError.self) {
        try await client.deleteIdea(BNDeleteIdea(), generation: generation, expectedHostID: host.id)
    }
    #expect(await host.changes.isEmpty)
    await #expect(throws: ConnectionError.stopped) { try await send(generation) }
    let next = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await send(generation) }
    #expect(await host.changes == [request])
    do {
        try await send(next)
        Issue.record("Refusal reported as success")
    } catch let error as CommandError {
        #expect(error.code == .failedPrecondition && !error.message.contains("Private host diagnostic"))
    }
    await #expect(throws: CommandError.self) { try await send(next) }
    try await send(next)
    #expect(await host.changes == Array(repeating: request, count: 4))
}

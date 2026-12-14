import Foundation
import Testing
@testable import BastionKit

private func sample68() -> BNChat {
    BNChat.with {
        $0.chatID = BastionID.make()
        $0.workspaceID = BastionID.make()
        $0.createdMs = 10
        $0.lastSeq = 19
    }
}

@Test func a3868_exactEchoAndOneSafeLineAreRequired() throws {
    let chat = sample68()
    let target = try #require(BNChatPreview.request(for: chat))
    let safe = BNChatPreview.with {
        $0.target = target
        $0.replySeq = chat.lastSeq
        $0.line = "Checked the café menu."
    }
    #expect(try safe.verifiedLine(for: target) == safe.line)
    let empty = BNChatPreview.with { $0.target = target }
    #expect(try empty.verifiedLine(for: target) == nil)
    var limit = safe
    limit.line = String(repeating: "a", count: Limits.titleMaxBytes)
    #expect(try limit.verifiedLine(for: target) == limit.line)
    let mutations: [(inout BNChatPreview) -> Void] = [
        { $0.clearTarget() }, { $0.target.throughSeq -= 1 }, { $0.target.chatCreatedMs += 1 },
        { $0.target.chatID = BastionID.make() }, { $0.target.workspaceID = BastionID.make() },
        { $0.replySeq = 0 }, { $0.replySeq += 1 }, { $0.line = "" }, { $0.line = "  " },
        { $0.line += "\nSecond line" }, { $0.line += "\u{202e}" }, { $0.line = "See https://example.invalid" },
        { $0.line = "Authorization: unavailable" }, { $0.line = "www.example.invalid" },
        { $0.line = String(repeating: "é", count: Limits.titleMaxBytes) }
    ]
    for mutate in mutations {
        var changed = safe
        mutate(&changed)
        #expect(throws: CommandError.self) { try changed.verifiedLine(for: target) }
    }
    var invalid = chat
    invalid.lastSeq = 0
    #expect(BNChatPreview.request(for: invalid) == nil)
    invalid.lastSeq = UInt64.max
    #expect(BNChatPreview.request(for: invalid) == nil)
    invalid.lastSeq = chat.lastSeq
    invalid.createdMs = 0
    #expect(BNChatPreview.request(for: invalid) == nil)
}

private actor ReplyHost68: TransportDialer {
    let host = BastionID.make()
    private(set) var requests = [BNReadChatPreview]()
    func dial() -> any Transport { Wire(host: self) }

    private func answer(_ command: BNCommand) -> BNCommandResult? {
        guard case .readChatPreview(let request) = command.body else {
            Issue.record("Unexpected fallback command")
            return nil
        }
        requests.append(request)
        var reply = BNCommandResult()
        reply.commandID = command.commandID
        switch requests.count {
        case 1:
            reply.error.code = .failedPrecondition
            reply.error.message = "Private host details"
        case 2:
            return nil
        default:
            reply.chatPreview.target = request
            reply.chatPreview.replySeq = request.throughSeq
            reply.chatPreview.line = "Review complete"
        }
        return reply
    }

    private struct Wire: Transport {
        let host: ReplyHost68
        let inbound = AsyncStream<Data>.makeStream()
        func receive() async -> Data? {
            var next = inbound.stream.makeAsyncIterator()
            return await next.next()
        }
        func close() async { inbound.continuation.finish() }
        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var reply = BNHostMessage()
            switch packet.body {
            case .hello:
                reply.welcome.protocol = Limits.protocolVersion
                reply.welcome.hostID = host.host
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                guard let answer = await host.answer(command) else { return inbound.continuation.finish() }
                reply.commandResult = answer
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test func a3868_noWatchReplayOrPrivateMessageWhenAPreviewFails() async throws {
    let wire = ReplyHost68()
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let chat = sample68()
    let request = try #require(BNChatPreview.request(for: chat))
    func read(_ epoch: Int) async throws -> String? {
        try await client.chatPreview(chat, generation: epoch, expectedHostID: wire.host)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.chatPreview(chat, generation: generation, expectedHostID: BastionID.make())
    }
    #expect(await wire.requests.isEmpty)
    do {
        _ = try await read(generation)
        Issue.record("Refused preview was accepted")
    } catch let error as CommandError {
        #expect(error.code == .failedPrecondition && !error.message.contains("Private"))
    }
    await #expect(throws: ConnectionError.stopped) { try await read(generation) }
    let next = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await read(generation) }
    #expect(await wire.requests == [request, request])
    #expect(try await read(next) == "Review complete")
    #expect(await wire.requests == [request, request, request])
}

import Foundation
import Testing
@testable import BastionKit

/// One script across all links. After the script ends every command gets an
/// acknowledgement, so an accidental replay on the next link is observable.
private actor A3527Host: TransportDialer {
    enum Reply: Sendable {
        case answer(BNCommandResult.OneOf_Result?)
        case drop
        case hold
    }

    private let replies: [Reply]
    private(set) var received: [BNCommand] = []
    nonisolated let held = AsyncStream<(String, AsyncStream<Data>.Continuation)>.makeStream()

    init(_ replies: [Reply]) { self.replies = replies }

    nonisolated func client() -> Connection {
        Connection(dialer: self, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "test"))
    }

    func dial() -> any Transport { Link(host: self) }

    private func receive(_ command: BNCommand) -> Reply {
        let index = received.count
        received.append(command)
        if replies.indices.contains(index) { return replies[index] }
        return .answer(.prompt(.with {
            $0.promptID = command.sendPrompt.promptID
            $0.state = .accepted
        }))
    }

    private struct Link: Transport {
        let host: A3527Host
        let frames = AsyncStream<Data>.makeStream()

        func send(_ frame: Data) async throws {
            guard case .message(let request) = try FrameCodec.decodeFromClient(frame) else { return }
            var response = BNHostMessage()
            switch request.body {
            case .hello: response.welcome.protocol = Limits.protocolVersion
            case .ping(let ping): response.pong.nonce = ping.nonce
            case .command(let command):
                switch await host.receive(command) {
                case .drop:
                    frames.continuation.finish()
                    return
                case .hold:
                    host.held.continuation.yield((command.commandID, frames.continuation))
                    return
                case .answer(let result):
                    response.commandResult.commandID = command.commandID
                    response.commandResult.result = result
                }
            default: return
            }
            frames.continuation.yield(try FrameCodec.encode(response))
        }

        func receive() async throws -> Data? {
            var iterator = frames.stream.makeAsyncIterator()
            return await iterator.next()
        }

        func close() async { frames.continuation.finish() }
    }
}

private func a3527Generation(_ client: Connection) async throws -> Int {
    for await event in client.events {
        if case .state(.ready) = event { break }
    }
    return try #require(await client.chatActionGeneration)
}

private func a3527Prompt() -> BNSendPrompt {
    .with {
        $0.chatID = BastionID.make()
        $0.promptID = BastionID.make()
        $0.blocks = [.with { $0.text = "Propose a fix and draft reply in this chat." }]
    }
}

@Test(arguments: [BNPromptState.accepted, .delivered, .cancelled, .unspecified, .UNRECOGNIZED(99)])
func a3527_exactPromptAndMatchingHostStateReachTheirDestinations(_ state: BNPromptState) async throws {
    let prompt = a3527Prompt()
    let status = BNPromptStatus.with {
        $0.promptID = prompt.promptID
        $0.state = state
        if state == .delivered { $0.turnID = BastionID.make() }
    }
    let host = A3527Host([.answer(.prompt(status))])
    let client = host.client()
    await client.start()
    let generation = try await a3527Generation(client)
    #expect(await host.received.isEmpty)
    let reply = try await client.sendReviewPrompt(prompt, generation: generation)
    #expect(reply == status)
    let commands = await host.received
    #expect(commands.map(\.body) == [.sendPrompt(prompt)])
    let command = try #require(commands.first)
    #expect(BastionID.isValid(command.commandID) && command.commandID != prompt.promptID)
    #expect(await client.waitingCommands == 0)
    await client.stop()
}

@Test func a3527_refusalsKeepTheirCauseAndUnrelatedAcknowledgementsFail() async throws {
    let refusal = BNError.with { $0.code = .failedPrecondition; $0.message = "This chat is busy." }
    let other = BNPromptStatus.with { $0.promptID = BastionID.make(); $0.state = .accepted }
    let invalid: [A3527Host.Reply] = [.answer(.prompt(other)), .answer(.done(BNDone())), .answer(nil)]
    let host = A3527Host([.answer(.error(refusal))] + invalid)
    let client = host.client()
    await client.start()
    let generation = try await a3527Generation(client)
    await #expect(throws: CommandError(code: refusal.code, message: refusal.message)) {
        try await client.sendReviewPrompt(a3527Prompt(), generation: generation)
    }
    for _ in invalid {
        await #expect(throws: CommandError.self) {
            try await client.sendReviewPrompt(a3527Prompt(), generation: generation)
        }
    }
    let commands = await host.received
    #expect(commands.count == invalid.count + 1 && Set(commands.map(\.commandID)).count == commands.count)
    #expect(await client.waitingCommands == 0)
    await client.stop()
}

@Test func a3527_lostResponseNeverReplaysAndTheOldGenerationCannotSend() async throws {
    let host = A3527Host([.drop])
    let client = host.client()
    let lost = a3527Prompt()
    await #expect(throws: ConnectionError.stopped) {
        try await client.sendReviewPrompt(lost, generation: 0)
    }
    await client.start()
    let original = try await a3527Generation(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.sendReviewPrompt(lost, generation: original)
    }
    let current = try await a3527Generation(client)
    #expect(current != original)
    await #expect(throws: ConnectionError.stopped) {
        try await client.sendReviewPrompt(lost, generation: original)
    }
    let fresh = a3527Prompt()
    let reply = try await client.sendReviewPrompt(fresh, generation: current)
    #expect(reply.state == .accepted && reply.promptID == fresh.promptID)
    await client.stop()
    await #expect(throws: ConnectionError.stopped) {
        try await client.sendReviewPrompt(fresh, generation: current)
    }
    #expect(await host.received.map(\.body) == [.sendPrompt(lost), .sendPrompt(fresh)])
    #expect(await client.waitingCommands == 0)
}

@Test func a3527_cancellationDropsTheWaiterAndALateReplyCannotConfirmTheNextPrompt() async throws {
    let host = A3527Host([.hold])
    let client = host.client()
    await client.start()
    let generation = try await a3527Generation(client)
    let cancelled = a3527Prompt()
    let waiting = Task { try await client.sendReviewPrompt(cancelled, generation: generation) }
    var pending = host.held.stream.makeAsyncIterator()
    let (id, frames) = try #require(await pending.next())
    waiting.cancel()
    await #expect(throws: CancellationError.self) { try await waiting.value }
    #expect(await client.waitingCommands == 0)

    var late = BNHostMessage()
    late.commandResult.commandID = id
    late.commandResult.prompt.promptID = cancelled.promptID
    late.commandResult.prompt.state = .accepted
    frames.yield(try FrameCodec.encode(late))
    frames.finish()
    let next = try await a3527Generation(client)
    let fresh = a3527Prompt()
    let reply = try await client.sendReviewPrompt(fresh, generation: next)
    #expect(reply.promptID == fresh.promptID)
    #expect(await host.received.map(\.body) == [.sendPrompt(cancelled), .sendPrompt(fresh)])
    #expect(await client.waitingCommands == 0)
    await client.stop()
}

@Test func a3527_cancellingBeforeEnqueueSendsNothingAndOrdinaryChatStillReplays() async throws {
    let host = A3527Host([.drop])
    let client = host.client()
    await client.start()
    let generation = try await a3527Generation(client)
    let gate = AsyncStream<Void>.makeStream()
    let dismissed = Task {
        var iterator = gate.stream.makeAsyncIterator()
        _ = await iterator.next()
        return try await client.sendReviewPrompt(a3527Prompt(), generation: generation)
    }
    dismissed.cancel()
    gate.continuation.finish()
    await #expect(throws: CancellationError.self) { try await dismissed.value }
    #expect(await client.waitingCommands == 0)
    #expect(await host.received.isEmpty)

    let ordinary = a3527Prompt()
    let status = try await client.sendPrompt(ordinary.blocks, to: ordinary.chatID, promptID: ordinary.promptID)
    let commands = await host.received
    #expect(status.promptID == ordinary.promptID && status.state == .accepted)
    #expect(commands.map(\.body) == [.sendPrompt(ordinary), .sendPrompt(ordinary)])
    #expect(commands.first?.commandID == commands.last?.commandID)
    #expect(await client.waitingCommands == 0)
    await client.stop()
}

import Foundation
import Testing
@testable import BastionKit

/// Lose one reply. Every subsequent command receives an acknowledgement, including an accidental replay.
private actor A3561Host: TransportDialer {
    private(set) var received: [BNCommand] = []
    private func loseReply(_ command: BNCommand) -> Bool {
        received.append(command)
        return received.count == 1
    }

    nonisolated func client() -> Connection {
        Connection(dialer: self, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    }

    func dial() -> any Transport { Link(host: self) }

    private struct Link: Transport {
        let host: A3561Host
        let replies = AsyncStream<Data>.makeStream()

        func receive() async throws -> Data? {
            var stream = replies.stream.makeAsyncIterator()
            return await stream.next()
        }

        func close() async { replies.continuation.finish() }

        func send(_ frame: Data) async throws {
            guard case .message(let request) = try FrameCodec.decodeFromClient(frame) else { return }
            var message = BNHostMessage()
            switch request.body {
            case .hello: message.welcome.protocol = Limits.protocolVersion
            case .ping(let ping): message.pong.nonce = ping.nonce
            case .command(let command):
                if await host.loseReply(command) { replies.continuation.finish(); return }
                message.commandResult.commandID = command.commandID
                switch command.body {
                case .uploadAttachment(let part):
                    message.commandResult.upload.complete = true
                    message.commandResult.upload.received = UInt64(part.data.count)
                    message.commandResult.upload.path = ".context/attachments/\(part.uploadID)/\(part.name)"
                case .sendPrompt(let prompt):
                    message.commandResult.prompt.promptID = prompt.promptID
                    message.commandResult.prompt.state = .accepted
                default: message.commandResult.done = BNDone()
                }
            default: return
            }
            replies.continuation.yield(try FrameCodec.encode(message))
        }
    }
}

private func a3561Ready(_ client: Connection) async throws -> Int {
    for await event in client.events {
        if case .state(.ready) = event { break }
    }
    return try #require(await client.chatActionGeneration)
}

private let a3561Part = BNUploadAttachment.with {
    $0.workspaceID = BastionID.make()
    $0.uploadID = BastionID.make()
    $0.name = "selection.md"
    $0.data = Data("a".utf8)
    $0.totalBytes = UInt64($0.data.count)
    $0.last = true
}

@Test func a3561_noUploadReplayOrOldApprovalAcrossSessions() async throws {
    let host = A3561Host(), client = host.client()
    await client.start()
    let epoch = try await a3561Ready(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.uploadDataAttachment(a3561Part, generation: epoch)
    }
    let fresh = try await a3561Ready(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.uploadDataAttachment(a3561Part, generation: epoch)
    }
    #expect(await host.received.count == 1)
    #expect(try await client.uploadDataAttachment(a3561Part, generation: fresh).complete)
    #expect(await host.received.count == 2)
    await client.stop()
}

@Test func a3561_ordinaryUploadStillRetriesTheSameCommand() async throws {
    let host = A3561Host(), client = host.client()
    await client.start()
    _ = try await a3561Ready(client)
    #expect(try await client.uploadAttachment(a3561Part).complete)
    let commands = await host.received
    try #require(commands.count == 2)
    #expect(commands[0] == commands[1])
    await client.stop()
}

@MainActor @Test func a3561_onlyAnExplicitSendOnTheApprovedLinkCanDeliverADataChip() async throws {
    let host = A3561Host(), client = host.client()
    await client.start()
    let epoch = try await a3561Ready(client)
    let model = ChatModel(chatID: BastionID.make(), connection: client)
    let blocks = [BNPromptBlock.with { $0.attachment.path = ".context/attachments/\(a3561Part.uploadID)/selection.md" }]
    for link in [host.client(), client] {
        do {
            try await model.sendWithDataAttachment(blocks, promptID: BastionID.make(), steer: false, on: link, generation: epoch)
            Issue.record("An unconfirmed or wrong-link prompt succeeded")
        } catch ConnectionError.stopped {}
        #expect(model.state.queue.isEmpty)
    }
    let fresh = try await a3561Ready(client)
    do {
        try await model.sendWithDataAttachment(blocks, promptID: BastionID.make(), steer: false, on: client, generation: epoch)
        Issue.record("An expired prompt was sent")
    } catch ConnectionError.stopped {}
    #expect(await host.received.count == 1)
    let id = BastionID.make()
    try await model.sendWithDataAttachment(blocks, promptID: id, steer: false, on: client, generation: fresh)
    let commands = await host.received
    try #require(commands.count == 2)
    #expect(commands[1].sendPrompt.chatID == model.chatID && commands[1].sendPrompt.promptID == id)
    #expect(commands[1].sendPrompt.blocks == blocks)
    await client.stop()
}

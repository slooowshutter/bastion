import Foundation
import Testing
@testable import BastionKit

private actor A3733Wire: TransportDialer, Transport {
    private let replies = AsyncStream<Data>.makeStream()
    private var handle: UInt32 = 0
    private(set) var answers: [BNAnswerApproval] = []

    func dial() -> any Transport { self }
    func close() { replies.continuation.finish() }
    func receive() async -> Data? {
        var next = replies.stream.makeAsyncIterator()
        return await next.next()
    }

    func send(_ frame: Data) throws {
        guard case .message(let request) = try FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch request.body {
        case .hello:
            reply.welcome.protocol = Limits.protocolVersion
            reply.welcome.hostID = "paired"
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let sub) where sub.stream == "session:chat":
            handle = sub.handle
            reply.resumeReset.handle = handle
            reply.resumeReset.reason = .first
            reply.resumeReset.epoch = 1
            reply.resumeReset.session.seq = 1
            reply.resumeReset.session.chat.chatID = "chat"
            reply.resumeReset.session.chat.lastSeq = 2
        case .command(let command):
            if case .answerApproval(let answer) = command.body { answers.append(answer) }
            reply.commandResult.commandID = command.commandID
            reply.commandResult.done = BNDone()
        default: return
        }
        replies.continuation.yield(try FrameCodec.encode(reply))
    }

    func completeReplay() throws {
        var message = BNHostMessage()
        message.sessionEvent.handle = handle
        message.sessionEvent.event.seq = 2
        message.sessionEvent.event.body = .approvalRequested(.with { $0.requestID = "ask" })
        replies.continuation.yield(try FrameCodec.encode(message))
    }
}

@Test func a3733_onlyTheCurrentPairedStreamAtTheDisplayedCursorCanReceiveAnAnswer() async throws {
    let host = A3733Wire()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    @Sendable func answer(_ sequence: UInt64) async throws {
        try await client.answerApproval("ask", in: "chat", decision: .deny, generation: generation, sequence: sequence)
    }
    await #expect(throws: ConnectionError.stopped) { try await answer(1) }
    var events = client.chatEvents.makeAsyncIterator()
    await client.watchChat("chat")
    guard case .catchingUp("chat", true)? = await events.next(), case .reset("chat", _)? = await events.next() else {
        Issue.record("Expected an incomplete session reset")
        return
    }
    await #expect(throws: ConnectionError.stopped) { try await answer(1) }
    try await host.completeReplay()
    guard case .event("chat", _)? = await events.next(), case .catchingUp("chat", false)? = await events.next() else {
        Issue.record("Expected the session to finish replaying")
        return
    }
    await #expect(throws: ConnectionError.stopped) { try await answer(1) }
    await #expect(throws: ConnectionError.stopped) { try await answer(3) }
    await client.setDeviceTool(DeviceToolSwitches(), name: "test", expectedHostID: "different")
    await #expect(throws: ConnectionError.stopped) { try await answer(2) }
    #expect(await host.answers.isEmpty)
    await client.setDeviceTool(DeviceToolSwitches(), name: "test", expectedHostID: "paired")
    try await answer(2)
    await client.unwatchChat("chat")
    await #expect(throws: ConnectionError.stopped) { try await answer(2) }
    let answers = await host.answers
    #expect(answers.count == 1)
    #expect(answers.first?.requestID == "ask" && answers.first?.chatID == "chat" && answers.first?.decision == .deny)
}

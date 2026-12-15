import Foundation
import Testing
@testable import BastionKit

private actor FollowHost26: TransportDialer {
    let version: UInt32
    private(set) var received: [BNAnswerApproval] = []
    init(_ version: UInt32) { self.version = version }
    func dial() -> any Transport { Wire(host: self) }
    func record(_ answer: BNAnswerApproval) { received.append(answer) }

    private struct Wire: Transport {
        let host: FollowHost26
        let inbound = AsyncStream<Data>.makeStream()
        func receive() async throws -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }
        func close() async { inbound.continuation.finish() }
        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var reply = BNHostMessage()
            switch packet.body {
            case .hello: reply.welcome.protocol = host.version
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                guard case .answerApproval(let answer) = command.body else {
                    Issue.record("Only approval answers are expected")
                    inbound.continuation.finish()
                    return
                }
                await host.record(answer)
                reply.commandResult.commandID = command.commandID
                switch answer.requestID {
                case "lost": inbound.continuation.finish(); return
                case "wrong": reply.commandResult.phoneAlerts = BNPhoneAlerts()
                case "rejected":
                    reply.commandResult.error.code = .failedPrecondition
                    reply.commandResult.error.message = "unsafe host detail"
                default: reply.commandResult.done = BNDone()
                }
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a3726_followedApprovalRequiresTheExactWatchGeneration(_ version: UInt32) async throws {
    let host = FollowHost26(version)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let first = try await ready91(client)
    let chat = BastionID.make()
    for invalid in [BNApprovalOption.unspecified, .UNRECOGNIZED(100)] {
        await #expect(throws: CommandError.self) {
            try await client.answerApproval("request", in: chat, decision: invalid, generation: first)
        }
    }
    await #expect(throws: CommandError.self) {
        try await client.answerApproval("", in: chat, decision: .allowOnce, generation: first)
    }
    await #expect(throws: CommandError.self) {
        try await client.answerApproval("request", in: "", decision: .deny, generation: first)
    }
    #expect(await host.received.isEmpty)
    let choice = "once-e\u{301}"
    try await client.answerApproval("hub-17", in: chat, decision: .allowOnce, choiceID: choice, generation: first)
    let sent = try #require(await host.received.first)
    #expect(sent.choiceID.utf8.elementsEqual(choice.utf8))
    #expect(sent.chatID == chat && sent.requestID == "hub-17" && sent.decision == .allowOnce && sent.message.isEmpty)
    await #expect(throws: CommandError.self) {
        try await client.answerApproval("wrong", in: chat, decision: .deny, generation: first)
    }
    await #expect(throws: CommandError(code: .failedPrecondition, message: "The Mac could not confirm the answer. Check the chat.")) {
        try await client.answerApproval("rejected", in: chat, decision: .denyAndStop, generation: first)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.answerApproval("lost", in: chat, decision: .allowOnce, generation: first)
    }
    let next = try await ready91(client)
    #expect(next != first)
    await #expect(throws: ConnectionError.stopped) {
        try await client.answerApproval("old", in: chat, decision: .allowOnce, generation: first)
    }
    try await client.answerApproval("new", in: chat, decision: .deny, generation: next)
    let answers = await host.received
    #expect(answers.map(\.requestID) == ["hub-17", "wrong", "rejected", "lost", "new"])
    #expect(answers.last?.decision == .deny && answers.last?.choiceID == "")
}

import Foundation
import Testing
@testable import BastionKit

private actor ReviewHost31: TransportDialer {
    let id = BastionID.make()
    let version: UInt32
    private(set) var submissions: [BNAnswerCurrentTest] = []

    init(_ version: UInt32) { self.version = version }
    func dial() -> any Transport { Wire(host: self) }

    private func answer(_ command: BNCommand) -> BNCommandResult? {
        guard case .answerCurrentTest(let value) = command.body else {
            Issue.record("Unexpected fallback command")
            return nil
        }
        submissions.append(value)
        var reply = BNCommandResult()
        reply.commandID = command.commandID
        switch submissions.count {
        case 1: reply.done = BNDone()
        case 2: reply.phoneAlerts = BNPhoneAlerts()
        case 3:
            reply.error.code = .failedPrecondition
            reply.error.message = "unsafe host detail"
        case 4: return nil
        default: Issue.record("Replayed test answer")
        }
        return reply
    }

    private struct Wire: Transport {
        let host: ReviewHost31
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
            case .hello:
                reply.welcome.protocol = host.version
                reply.welcome.hostID = host.id
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                guard let answer = await host.answer(command) else {
                    inbound.continuation.finish()
                    return
                }
                reply.commandResult = answer
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a3731_onlySubmitTheDisplayedTestOnceOnTheExpectedHost(_ version: UInt32) async throws {
    let host = ReviewHost31(version)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    var request = BNAnswerCurrentTest()
    request.projectID = BastionID.make()
    request.branch = "feature"
    request.workspaceCreatedMs = 7
    request.progressUpdatedMs = 15
    request.answer.workspaceID = BastionID.make()
    request.answer.answer = .doesNotWork
    request.answer.itemID = "café"
    request.answer.note = "Looks blank"
    request.expectedItem.id = request.answer.itemID
    request.expectedItem.title = "Summary"
    request.expectedItem.steps = ["Start", "Open"]
    request.expectedItem.answer = .open
    func send(_ value: BNAnswerCurrentTest) async throws {
        try await client.answerCurrentTest(value, generation: generation, expectedHostID: host.id)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.answerCurrentTest(request, generation: generation, expectedHostID: "different")
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.answerCurrentTest(request, generation: generation - 1, expectedHostID: host.id)
    }
    if version == 1 {
        await #expect(throws: CommandError.self) { try await send(request) }
        #expect(await host.submissions.isEmpty)
        return
    }
    var changed = request
    changed.answer.itemID = "cafe\u{301}"
    await #expect(throws: CommandError.self) { try await send(changed) }
    changed = request
    changed.answer.answer = .later
    await #expect(throws: CommandError.self) { try await send(changed) }
    changed.clearExpectedItem()
    changed.answer.note = ""
    await #expect(throws: CommandError.self) { try await send(changed) }
    let copy = request
    let cancelled = Task {
        while !Task.isCancelled { await Task.yield() }
        try await client.answerCurrentTest(copy, generation: generation, expectedHostID: host.id)
    }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(await host.submissions.isEmpty)
    try await send(request)
    #expect(await host.submissions == [request])
    await #expect(throws: CommandError.self) { try await send(request) }
    await #expect(throws: CommandError(code: .failedPrecondition,
        message: "Check the latest test on this Mac before trying again.")) { try await send(request) }
    await #expect(throws: ConnectionError.stopped) { try await send(request) }
    let fresh = try await ready91(client)
    #expect(fresh != generation)
    await #expect(throws: ConnectionError.stopped) { try await send(request) }
    #expect(await host.submissions.count == 4)
}

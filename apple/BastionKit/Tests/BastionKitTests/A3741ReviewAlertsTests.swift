import Foundation
import Testing

@testable import BastionKit

private actor ReviewAlertsHost41: TransportDialer {
    let id = BastionID.make()
    let version: UInt32
    private var replies: [BNCommandResult?]
    private(set) var requests: [BNCommand.OneOf_Body] = []

    init(version: UInt32, replies: [BNCommandResult?]) {
        self.version = version
        self.replies = replies
    }

    func dial() -> any Transport { Wire(host: self) }

    private func answer(_ command: BNCommand) -> BNCommandResult? {
        guard let body = command.body, BastionID.isValid(command.commandID), !replies.isEmpty else {
            Issue.record("Unexpected or replayed command")
            return nil
        }
        requests.append(body)
        var reply = replies.removeFirst()
        reply?.commandID = command.commandID
        return reply
    }

    private struct Wire: Transport {
        let host: ReviewAlertsHost41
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
                guard let answer = await host.answer(command) else { inbound.continuation.finish(); return }
                reply.commandResult = answer
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a3741_reviewPreferencesAreExplicitAndCannotFollowAReconnect(_ version: UInt32) async throws {
    let off = BNReviewAlerts()
    var enabled = off
    enabled.readyToMerge = true
    enabled.revision = BastionID.make()
    var saved = off
    saved.revision = BastionID.make()
    let host = ReviewAlertsHost41(version: version, replies: [
        .with { $0.reviewAlerts = off }, .with { $0.done = BNDone() },
        .with { $0.reviewAlerts = enabled }, .with { $0.done = BNDone() },
        .with { $0.reviewAlerts = saved },
        .with { $0.error.code = .failedPrecondition; $0.error.message = "Untrusted host text" },
        nil, .with { $0.reviewAlerts = saved }
    ])
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let read = { try await client.reviewAlerts(generation: generation, expectedHostID: host.id) }
    func save(_ change: BNChangeReviewAlerts) async throws {
        try await client.changeReviewAlerts(change, generation: generation, expectedHostID: host.id)
    }
    var optIn = BNChangeReviewAlerts()
    optIn.readyToMerge = true
    await #expect(throws: CommandError.self) { try await save(optIn) }
    optIn.merged = false
    await #expect(throws: ConnectionError.stopped) {
        try await client.changeReviewAlerts(optIn, generation: generation, expectedHostID: "different")
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.reviewAlerts(generation: generation - 1, expectedHostID: host.id)
    }
    if version != Limits.protocolVersion {
        await #expect(throws: CommandError.self) { try await read() }
        await #expect(throws: CommandError.self) { try await save(optIn) }
    }
    #expect(await host.requests.isEmpty)
    guard version == Limits.protocolVersion else { return }

    #expect(try await read() == off)
    try await save(optIn)
    #expect(try await read() == enabled)
    var optOut = BNChangeReviewAlerts()
    optOut.expectedRevision = enabled.revision
    optOut.merged = false
    await #expect(throws: CommandError.self) { try await save(optOut) }
    optOut.readyToMerge = false
    try await save(optOut)
    #expect(try await read() == saved)
    await #expect(throws: CommandError(code: .failedPrecondition,
        message: "Check the pull request alerts on this Mac before trying again.")) { try await save(optOut) }
    var merged = optOut
    merged.expectedRevision = saved.revision
    merged.merged = true
    await #expect(throws: ConnectionError.stopped) { try await save(merged) }
    let next = try await ready91(client)
    #expect(next != generation)
    await #expect(throws: ConnectionError.stopped) { try await save(merged) }
    #expect(try await client.reviewAlerts(generation: next, expectedHostID: host.id) == saved)
    let inspect = BNCommand.OneOf_Body.readReviewAlerts(.init())
    #expect(await host.requests == [
        inspect, .changeReviewAlerts(optIn), inspect, .changeReviewAlerts(optOut), inspect, .changeReviewAlerts(optOut),
        .changeReviewAlerts(merged), inspect
    ])
}

@Test func a3741_incompleteRepliesAndUnknownFieldsCannotConfirmAnOptIn() async throws {
    let future = Data([0x20, 1])
    var unknown = try BNReviewAlerts(serializedBytes: future)
    unknown.revision = BastionID.make()
    let receipt = try BNDone(serializedBytes: future)
    let host = ReviewAlertsHost41(version: Limits.protocolVersion, replies: [
        .with { $0.phoneAlerts = BNPhoneAlerts() }, .with { $0.reviewAlerts.readyToMerge = true },
        .with { $0.reviewAlerts.merged = true }, .with { $0.reviewAlerts.revision = "invalid" },
        .with { $0.reviewAlerts = unknown }, .with { $0.reviewAlerts = BNReviewAlerts() }, .with { $0.done = receipt }
    ])
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    func save(_ change: BNChangeReviewAlerts) async throws {
        try await client.changeReviewAlerts(change, generation: generation, expectedHostID: host.id)
    }
    var change = BNChangeReviewAlerts()
    change.readyToMerge = false
    change.merged = true
    let extra = try BNChangeReviewAlerts(serializedBytes: try change.serializedData() + future)
    await #expect(throws: CommandError.self) { try await save(extra) }
    var invalid = change
    invalid.expectedRevision = "invalid"
    await #expect(throws: CommandError.self) { try await save(invalid) }
    let gate = AsyncStream<Void>.makeStream()
    let cancelled = Task { [change] in
        for await _ in gate.stream { break }
        try await client.changeReviewAlerts(change, generation: generation, expectedHostID: host.id)
    }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(await host.requests.isEmpty)
    for _ in 0..<5 {
        await #expect(throws: CommandError.self) {
            try await client.reviewAlerts(generation: generation, expectedHostID: host.id)
        }
    }
    await #expect(throws: CommandError.self) { try await save(change) }
    await #expect(throws: CommandError.self) { try await save(change) }
    #expect(await host.requests.count == 7)
}

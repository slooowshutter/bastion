import Foundation
import Testing
@testable import BastionKit

private func slowLog68() -> BNRedisSlowLog {
    BNRedisSlowLog.with {
        $0.target.workspaceID = BastionID.make()
        $0.target.workspaceCreatedMs = 8
        $0.target.sourceID = BastionID.make()
        $0.entries = [
            .with { $0.id = UInt64(Int64.max); $0.durationUs = UInt64(Int64.max) },
            .with { $0.id = 1; $0.unixSeconds = UInt64(Int64.max) },
            BNRedisSlowEntry()
        ]
    }
}

@Test func a4668_zeroEmptyAndMaximumPageAreDistinctAndIDsOrderTheReading() throws {
    var log = slowLog68()
    let target = log.target
    #expect(try log.confirms(target))
    log.entries = []
    #expect(try log.confirms(target))
    log.entries = (1...Limits.dataPageRows).reversed().map { index in .with { $0.id = UInt64(index) } }
    #expect(try log.confirms(target))
    log.entries.append(BNRedisSlowEntry())
    #expect(try !log.confirms(target))
}

@Test func a4668_rejectsMalformedTimingRowsAndSubstitutedTargetsInFull() throws {
    let log = slowLog68()
    let invalid: [(inout BNRedisSlowLog) -> Void] = [
        { $0.clearTarget() }, { $0.target.workspaceID = BastionID.make() },
        { $0.target.workspaceCreatedMs += 1 }, { $0.target.sourceID = BastionID.make() },
        { $0.entries[0].id += 1 }, { $0.entries[1].unixSeconds += 1 }, { $0.entries[0].durationUs += 1 },
        { $0.entries[2].id = 1 }, { $0.entries.swapAt(1, 2) }
    ]
    for change in invalid {
        var changed = log
        change(&changed)
        #expect(try !changed.confirms(log.target))
    }
    let extra = Data([0x80, 0x01, 0x01])
    var changed = try BNRedisSlowLog(serializedBytes: log.serializedData() + extra)
    #expect(try !changed.confirms(log.target))
    changed = log
    changed.target = try BNRedisTarget(serializedBytes: log.target.serializedData() + extra)
    #expect(try !changed.confirms(log.target))
    #expect(try !changed.confirms(changed.target))
    changed = log
    changed.entries[2] = try BNRedisSlowEntry(serializedBytes: extra)
    #expect(try !changed.confirms(log.target))
}

@Test func a4668_explicitRequestsDropLateRepliesAndNeverReplayOnAnotherMac() async throws {
    let log = slowLog68()
    let target = log.target
    let empty = BNRedisSlowLog.with { $0.target = target }
    let first = BastionID.make()
    let second = BastionID.make()
    let command = BNCommand.OneOf_Body.readRedisSlowLog(target)
    func send(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
        ReplayLine(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
    }
    func receive(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
        ReplayLine(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(BNHostMessage.with { $0.body = body }))
    }
    func reply(_ body: BNCommandResult.OneOf_Result) throws -> ReplayLine {
        try receive(.commandResult(.with { $0.commandID = BastionID.make(); $0.result = body }))
    }
    let hello = try send(.hello(.with { $0.protocol = Limits.protocolVersion }))
    let welcome = try receive(.welcome(.with { $0.protocol = Limits.protocolVersion; $0.hostID = first }))
    let replacement = try receive(.welcome(.with { $0.protocol = Limits.protocolVersion; $0.hostID = second }))
    let subscribe = try send(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name }))
    let read = try send(.command(.with { $0.commandID = BastionID.make(); $0.body = command }))
    let full = try reply(.redisSlowLog(log))
    let none = try reply(.redisSlowLog(empty))
    var changed = log
    changed.target.sourceID = BastionID.make()
    let stale = try reply(.redisSlowLog(changed))
    changed = log
    changed.entries.reverse()
    let reversed = try reply(.redisSlowLog(changed))
    changed = log
    changed.entries[2].id = 1
    let duplicate = try reply(.redisSlowLog(changed))
    changed.entries = (0...Limits.dataPageRows).reversed().map { index in .with { $0.id = UInt64(index) } }
    let oversized = try reply(.redisSlowLog(changed))
    let unrelated = try reply(.redisServerFacts(.with { $0.target = target; $0.usedBytes = 0 }))
    let unknown = try BNCommandResult(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    let unexpected = try receive(.commandResult(.with { $0.redisSlowLog = log; $0.unknownFields = unknown }))
    let envelope = BNHostMessage.with { $0.commandResult.redisSlowLog = log; $0.unknownFields = unknown }
    let extra = ReplayLine(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(envelope))
    let invalidReplies = [stale, reversed, duplicate, oversized, unrelated, unexpected, extra]
    let denied = try reply(.error(.with { $0.code = .toolFailed; $0.message = "Private diagnostic" }))

    // Release the cancelled read's rows just before the empty reply, then drop the next request.
    let wire = ReplayDialer(connections: [
        [hello, welcome, subscribe, read, read, full, none, read],
        [hello, replacement, subscribe] + invalidReplies.flatMap { [read, $0] } + [read, denied, read, full, read]
    ])
    func sent() async throws -> [[BNCommand.OneOf_Body]] {
        let frames = await wire.clientFramesByConnection()
        return try frames.map { link in
            try link.compactMap { frame -> BNCommand.OneOf_Body? in
                guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return nil }
                return packet.command.body
            }
        }
    }
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    await #expect(throws: CommandError.self) { try await client.run(command) }
    var invalid = target
    invalid.workspaceCreatedMs = 0
    await #expect(throws: CommandError.self) {
        try await client.readRedisSlowLog(invalid, generation: generation, expectedHostID: first)
    }
    let cancelled = Task { try await client.readRedisSlowLog(target, generation: generation, expectedHostID: first) }
    defer { cancelled.cancel() }
    let deadline = ContinuousClock.now.advanced(by: .seconds(Limits.engineStopWait))
    while try await sent() == [[]] && .now < deadline { await Task.yield() }
    let beforeCancellation = try await sent()
    try #require(beforeCancellation == [[command]])
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    let next = try await client.readRedisSlowLog(target, generation: generation, expectedHostID: first)
    #expect(next == empty)
    await #expect(throws: ConnectionError.stopped) {
        try await client.readRedisSlowLog(target, generation: generation, expectedHostID: first)
    }

    let fresh = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.readRedisSlowLog(target, generation: generation, expectedHostID: second)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.readRedisSlowLog(target, generation: fresh, expectedHostID: first)
    }
    for _ in invalidReplies {
        await #expect(throws: Connection.otherKind) {
            try await client.readRedisSlowLog(target, generation: fresh, expectedHostID: second)
        }
    }
    do {
        _ = try await client.readRedisSlowLog(target, generation: fresh, expectedHostID: second)
        Issue.record("A refused timing request returned a log")
    } catch let error as CommandError {
        #expect(error.code == .toolFailed && !error.message.contains("Private diagnostic"))
    }
    let result = try await client.readRedisSlowLog(target, generation: fresh, expectedHostID: second)
    #expect(result == log)
    let requests = try await sent()
    let afterReconnect = Array(repeating: command, count: invalidReplies.count + 2)
    #expect(requests == [[command, command, command], afterReconnect])
    #expect(await wire.allMismatches() == [])
}

import Foundation
import Testing
@testable import BastionKit

private func serverFacts20() -> BNRedisServerFacts {
    var facts = BNRedisServerFacts()
    facts.target.workspaceID = BastionID.make()
    facts.target.workspaceCreatedMs = 7
    facts.target.sourceID = BastionID.make()
    facts.valkeyVersion = "1.0.\(UInt64.max)"
    facts.usedBytes = .max
    facts.peakBytes = .max
    facts.limitBytes = 1
    facts.hits = .max
    facts.misses = .max
    facts.connectedClients = 1
    facts.clientLimit = 1
    facts.blockedClients = 0
    facts.databases = [.with { $0.keys = 1 }, .with {
        $0.database = .max
        $0.keys = .max
        $0.expiring = .max
        $0.averageTtlMs = .max
    }]
    return facts
}

@Test func a4020_unreportedValuesAreDistinctFromZeroAndTheFullUnsignedRangeSurvives() throws {
    let target = serverFacts20().target
    var facts = BNRedisServerFacts()
    facts.target = target
    #expect(try !facts.confirms(target))
    facts.limitBytes = 0
    #expect(try facts.confirms(target))
    #expect(facts.hasLimitBytes && !facts.hasUsedBytes)
    facts.clearLimitBytes()
    facts.commandsPerSecond = 0
    #expect(try facts.confirms(target))
    facts.clearCommandsPerSecond()
    facts.uptimeSeconds = 0
    #expect(try facts.confirms(target))
    facts.clearUptimeSeconds()
    facts.redisVersion = "0.0.0"
    #expect(try facts.confirms(target))
    facts.redisVersion = ""
    for policy in ["noeviction", "allkeys-lru", "allkeys-lfu", "allkeys-random",
                   "volatile-lru", "volatile-lfu", "volatile-random", "volatile-ttl"] {
        facts.evictionPolicy = policy
        #expect(try facts.confirms(target))
    }
    facts.evictionPolicy = ""
    facts.databases = (0..<Limits.dataSchemaObjectsMax).map { index in .with { $0.database = UInt64(index) } }
    #expect(try facts.confirms(target))
    facts.databases.append(.with { $0.database = .max })
    #expect(try !facts.confirms(target))
}

@Test func a4020_rejectsNoncanonicalVersionsAndUntrustedPoliciesEvenAlongsideGoodFacts() throws {
    let facts = serverFacts20()
    for version in ["1.2", "1.2.3.4", "1..2", "1.2.3.", "01.2.3", "1.-1.3", "1.2.+3", "1.2.３",
                    "1.2.18446744073709551616", "1.2.3\n", "1.2.3\u{202e}", "1.2.3-beta"] {
        var changed = facts
        changed.valkeyVersion = version
        #expect(try !changed.confirms(facts.target))
        changed.valkeyVersion = ""
        changed.redisVersion = version
        #expect(try !changed.confirms(facts.target))
    }
    for policy in ["allkeys", "NOEVICTION", "unknown", "volatile-ttl\0", "noeviction\r\n"] {
        var changed = facts
        changed.evictionPolicy = policy
        #expect(try !changed.confirms(facts.target))
    }
}

@Test func a4020_rejectsContradictionsDuplicateDatabasesAndChangedSource() throws {
    let facts = serverFacts20()
    #expect(try facts.confirms(facts.target))
    let bad: [(inout BNRedisServerFacts) -> Void] = [
        { $0.clearTarget() }, { $0.target.workspaceID = BastionID.make() },
        { $0.target.workspaceCreatedMs += 1 }, { $0.target.sourceID = BastionID.make() },
        { $0.peakBytes -= 1 }, { $0.blockedClients = 2; $0.clearClientLimit() }, { $0.clientLimit = 0 },
        { $0.clearConnectedClients(); $0.blockedClients = 2 },
        { $0.databases[0].expiring = 2 }, { $0.databases[0].averageTtlMs = 1 },
        { $0.databases[1].averageTtlMs = 0 }, { $0.databases[1].database = 0 },
        { $0.databases.swapAt(0, 1) }, { $0.redisVersion = String(repeating: "1", count: Limits.dataResultBytes) }
    ]
    for change in bad {
        var changed = facts
        change(&changed)
        #expect(try !changed.confirms(facts.target))
    }
    let unknown = Data([0x80, 0x01, 0x01])
    var changed = try BNRedisServerFacts(serializedBytes: facts.serializedData() + unknown)
    #expect(try !changed.confirms(facts.target))
    changed = facts
    changed.databases[0] = try BNRedisDatabaseFacts(serializedBytes: facts.databases[0].serializedData() + unknown)
    #expect(try !changed.confirms(facts.target))
    let target = try BNRedisTarget(serializedBytes: facts.target.serializedData() + unknown)
    #expect(!target.validRedisRequest)
}

@Test func a4020_onlyTheCurrentMacReceivesAnExplicitReadAndDisconnectNeverReplaysIt() async throws {
    let facts = serverFacts20()
    let target = facts.target
    let original = BastionID.make()
    let replacement = BastionID.make()
    let id = BastionID.make()
    var stale = facts
    stale.target.sourceID = BastionID.make()
    func fromClient(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
        let frame = try FrameCodec.encode(BNClientMessage.with { $0.body = body })
        return ReplayLine(n: 1, conn: 1, direction: .client, frame: frame)
    }
    func fromHost(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
        let frame = try FrameCodec.encode(BNHostMessage.with { $0.body = body })
        return ReplayLine(n: 2, conn: 1, direction: .host, frame: frame)
    }
    let hello = try fromClient(.hello(.with { $0.protocol = Limits.protocolVersion }))
    let welcome = try fromHost(.welcome(.with { $0.protocol = Limits.protocolVersion; $0.hostID = original }))
    let next = try fromHost(.welcome(.with { $0.protocol = Limits.protocolVersion; $0.hostID = replacement }))
    let subscribe = try fromClient(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name }))
    let read = try fromClient(.command(.with { $0.commandID = id; $0.readRedisServer = target }))
    let wrong = try fromHost(.commandResult(.with { $0.commandID = id; $0.redisServerFacts = stale }))
    let refusal = try fromHost(.commandResult(.with {
        $0.commandID = id
        $0.error.code = .toolFailed
        $0.error.message = "Private diagnostic"
    }))
    let success = try fromHost(.commandResult(.with { $0.commandID = id; $0.redisServerFacts = facts }))
    // The first link drops immediately after the request. Leave the second open.
    let wire = ReplayDialer(connections: [[hello, welcome, subscribe, read],
                                          [hello, next, subscribe, read, wrong, read, refusal, read, success, read]])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    await #expect(throws: CommandError.self) { try await client.run(.readRedisServer(target)) }
    var invalid = target
    invalid.workspaceCreatedMs = 0
    await #expect(throws: CommandError.self) {
        try await client.readRedisServer(invalid, generation: generation, expectedHostID: original)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.readRedisServer(target, generation: generation, expectedHostID: original)
    }
    let fresh = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.readRedisServer(target, generation: generation, expectedHostID: replacement)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.readRedisServer(target, generation: fresh, expectedHostID: original)
    }
    await #expect(throws: CommandError.self) {
        try await client.readRedisServer(target, generation: fresh, expectedHostID: replacement)
    }
    do {
        _ = try await client.readRedisServer(target, generation: fresh, expectedHostID: replacement)
        Issue.record("The server read ignored a refusal")
    } catch let error as CommandError {
        #expect(error.code == .toolFailed && !error.message.contains("Private diagnostic"))
    }
    let result = try await client.readRedisServer(target, generation: fresh, expectedHostID: replacement)
    #expect(result == facts)
    let frames = await wire.clientFramesByConnection()
    let commands = try frames.map { link in
        try link.compactMap { frame -> BNCommand.OneOf_Body? in
            guard case .message(let message) = try FrameCodec.decodeFromClient(frame) else { return nil }
            return message.command.body
        }
    }
    let command = BNCommand.OneOf_Body.readRedisServer(target)
    #expect(commands == [[command], [command, command, command]])
    #expect(await wire.allMismatches() == [])
}

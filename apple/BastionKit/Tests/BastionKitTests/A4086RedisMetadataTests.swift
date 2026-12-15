import Foundation
import Testing
@testable import BastionKit

private func measured86() -> BNRedisMetadata {
    var batch = BNRedisMetadata()
    batch.request.target.workspaceID = BastionID.make()
    batch.request.target.workspaceCreatedMs = 7
    batch.request.target.sourceID = BastionID.make()
    batch.request.keys = [Data([0, 0xff]), Data(), Data([0])]
    batch.rows = [
        .with { $0.kind = "hash"; $0.ttlMs = 0; $0.memoryBytes = 0 },
        .with { $0.kind = "string"; $0.ttlMs = -1 },
        .with { $0.kind = "none"; $0.ttlMs = -2 },
    ]
    return batch
}

@Test func a4086_sizesAndLifetimesBelongOnlyToTheExactOrderedBatch() throws {
    let batch = measured86()
    let sent = batch.request
    #expect(try batch.confirms(sent))
    #expect(batch.rows[0].hasMemoryBytes && !batch.rows[1].hasMemoryBytes)
    let corruptions: [(inout BNRedisMetadata) -> Void] = [
        { $0.request.keys.reverse() }, { $0.request.target.sourceID = BastionID.make() },
        { $0.rows.removeLast() }, { $0.rows[1].kind = "a\nb" }, { $0.rows[1].kind = "" },
        { $0.rows[1].memoryBytes = .max }, { $0.rows[1].ttlMs = -2 },
        { $0.rows[0].clearTtlMs() }, { $0.rows[2].memoryBytes = 0 }, { $0.rows[2].ttlMs = -1 },
    ]
    for corrupt in corruptions {
        var changed = batch
        corrupt(&changed)
        #expect(try !changed.confirms(sent))
    }
}

@Test func a4086_rejectsExcessiveOrDuplicateKeysAndBoundsTheWholeReply() throws {
    var batch = measured86()
    var request = batch.request
    request.keys = []
    #expect(try !request.validRedisRequest)
    request.keys = [Data(), Data()]
    #expect(try !request.validRedisRequest)
    request.keys = [Data(repeating: 0, count: Limits.dataCellMaxBytes + 1)]
    #expect(try !request.validRedisRequest)
    let distinct = (0...Limits.dataPageRows).map { Data(String($0).utf8) }
    request.keys = distinct
    #expect(try !request.validRedisRequest)
    request.keys.removeLast()
    #expect(try request.validRedisRequest)
    batch.request = request
    batch.rows = Array(repeating: .with {
        $0.kind = String(repeating: "a", count: Limits.dataCellMaxBytes)
        $0.ttlMs = -1
    }, count: request.keys.count)
    #expect(try !batch.confirms(request))
    request.keys = request.keys.map { $0 + Data(repeating: 0, count: Limits.dataCellMaxBytes - $0.count) }
    #expect(try !request.validRedisRequest)
}

@Test func a4086_privateReadChecksBindingAndRejectsAnUnrelatedReply() async throws {
    let batch = measured86()
    let request = batch.request
    let host = BastionID.make()
    let id = BastionID.make()
    func out(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
        ReplayLine(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
    }
    func back(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
        ReplayLine(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(BNHostMessage.with { $0.body = body }))
    }
    let hello = try out(.hello(.with { $0.protocol = Limits.protocolVersion }))
    let welcome = try back(.welcome(.with { $0.protocol = Limits.protocolVersion; $0.hostID = host }))
    let subscribe = try out(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name }))
    let read = try out(.command(.with { $0.commandID = id; $0.readRedisMetadata = request }))
    let stale = try back(.commandResult(.with {
        $0.commandID = id
        $0.redisMetadata = batch
        $0.redisMetadata.request.keys.reverse()
    }))
    let reply = try back(.commandResult(.with { $0.commandID = id; $0.redisMetadata = batch }))
    let wire = ReplayDialer(connections: [[hello, welcome, subscribe, read, stale, read, reply, read]])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    await #expect(throws: CommandError.self) { try await client.run(.readRedisMetadata(request)) }
    await #expect(throws: ConnectionError.stopped) {
        try await client.readRedisMetadata(request, generation: generation, expectedHostID: BastionID.make())
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.readRedisMetadata(request, generation: generation + 1, expectedHostID: host)
    }
    await #expect(throws: CommandError.self) {
        try await client.readRedisMetadata(request, generation: generation, expectedHostID: host)
    }
    let result = try await client.readRedisMetadata(request, generation: generation, expectedHostID: host)
    #expect(result == batch)
    #expect(await wire.allMismatches() == [])
}

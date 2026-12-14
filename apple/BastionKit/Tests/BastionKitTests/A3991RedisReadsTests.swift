import Foundation
import Testing
@testable import BastionKit

private struct RedisSample {
    let list = BNListRedisSources.with {
        $0.workspaceID = BastionID.make()
        $0.workspaceCreatedMs = 7
    }
    let source = BNRedisSource.with {
        $0.sourceID = BastionID.make()
        $0.host = "localhost"
        $0.port = UInt32(Limits.redisDefaultPort)
        $0.source.path = ".env"
        $0.source.key = "CACHE"
        $0.tag = .local
    }
    var sources: BNRedisSources {
        .with {
            $0.workspaceID = list.workspaceID
            $0.workspaceCreatedMs = list.workspaceCreatedMs
            $0.sources = [source]
        }
    }
    var scan: BNScanRedis {
        .with {
            $0.target.workspaceID = list.workspaceID
            $0.target.workspaceCreatedMs = list.workspaceCreatedMs
            $0.target.sourceID = source.sourceID
            $0.pattern = "café:*"
            $0.kind = "string"
        }
    }
    var batch: BNRedisBatch {
        .with {
            $0.request = scan
            $0.databaseSize = 0
            $0.nextCursor = .max
            $0.keys = [Data(), Data([0, 0xff]), Data()]
        }
    }
    var read: BNReadRedisKey {
        .with {
            $0.target = scan.target
            $0.key = Data([0, 0xff])
        }
    }
    var key: BNRedisKey {
        .with {
            $0.request = read
            $0.kind = "string"
            $0.ttlMs = -1
            $0.memoryBytes = 0
            $0.value = Data()
        }
    }
}

private actor RedisHost: TransportDialer {
    enum Step: Sendable {
        case answer(BNCommandResult.OneOf_Result)
        case hold, lost
    }

    let id = BastionID.make()
    let replacement = BastionID.make()
    let held = AsyncStream<Void>.makeStream()
    private let version: UInt32
    private var steps: [Step]
    private var first = true
    private var ids = Set<String>()
    private(set) var sent = [BNCommand.OneOf_Body]()

    init(_ steps: [Step], version: UInt32 = Limits.protocolVersion) {
        self.steps = steps
        self.version = version
    }

    func dial() -> any Transport {
        defer { first = false }
        return Wire(host: self, id: first ? id : replacement)
    }

    private func answer(_ command: BNCommand) -> Step {
        guard ids.insert(command.commandID).inserted, let body = command.body, !steps.isEmpty else {
            Issue.record("Unexpected or replayed Redis read")
            return .lost
        }
        sent.append(body)
        let step = steps.removeFirst()
        if case .hold = step { held.continuation.yield(()) }
        return step
    }

    private struct Wire: Transport {
        let host: RedisHost
        let id: String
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
                reply.welcome.protocol = host.version
                reply.welcome.hostID = id
            case .ping(let ping):
                reply.pong.nonce = ping.nonce
            case .command(let command):
                switch await host.answer(command) {
                case .answer(let body):
                    reply.commandResult.commandID = command.commandID
                    reply.commandResult.result = body
                case .hold: return
                case .lost:
                    inbound.continuation.finish()
                    return
                }
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }

    nonisolated func client() -> Connection {
        Connection(dialer: self, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    }
}

@Test func a3991_onlyExplicitBoundRequestsWithExactTargetsAndBinaryKeys() async throws {
    let sample = RedisSample()
    var empty = sample.key
    empty.request.key = Data()
    empty.value = Data([0xff, 0])
    let host = RedisHost([
        .answer(.redisSources(sample.sources)), .answer(.redisBatch(sample.batch)),
        .answer(.redisKey(sample.key)), .answer(.redisKey(empty))
    ])
    let client = host.client()
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let commands: [BNCommand.OneOf_Body] = [
        .listRedisSources(sample.list), .scanRedis(sample.scan), .readRedisKey(sample.read), .readRedisKey(empty.request)
    ]
    for command in commands {
        await #expect(throws: CommandError.self) { try await client.run(command) }
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.listRedisSources(sample.list, generation: generation, expectedHostID: BastionID.make())
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.scanRedis(sample.scan, generation: generation + 1, expectedHostID: host.id)
    }
    var bad = sample.list
    bad.workspaceCreatedMs = 0
    await #expect(throws: CommandError.self) {
        try await client.listRedisSources(bad, generation: generation, expectedHostID: host.id)
    }
    let invalid: [(inout BNScanRedis) -> Void] = [
        { $0.clearTarget() }, { $0.target.workspaceID = "unknown" }, { $0.target.sourceID = "" },
        { $0.pattern = "" }, { $0.pattern = "abc\r\n" }, { $0.pattern = String(repeating: "ø", count: Limits.dataFilterValueMaxBytes) },
        { $0.kind = "unknown" }
    ]
    for change in invalid {
        var request = sample.scan
        change(&request)
        await #expect(throws: CommandError.self) { try await client.scanRedis(request, generation: generation, expectedHostID: host.id) }
    }
    var tooLong = sample.read
    tooLong.key = Data(count: Limits.dataCellMaxBytes + 1)
    await #expect(throws: CommandError.self) {
        try await client.readRedisKey(tooLong, generation: generation, expectedHostID: host.id)
    }
    #expect(await host.sent.isEmpty)
    let listed = try await client.listRedisSources(sample.list, generation: generation, expectedHostID: host.id)
    #expect(listed.sources.count == 1)
    #expect(await host.sent.count == 1)
    let batch = try await client.scanRedis(sample.scan, generation: generation, expectedHostID: host.id)
    #expect(batch.hasDatabaseSize && batch.databaseSize == 0 && batch.nextCursor == .max)
    #expect(batch.keys == sample.batch.keys)
    let result = try await client.readRedisKey(sample.read, generation: generation, expectedHostID: host.id)
    #expect(result.hasValue && result.value.isEmpty && result.hasMemoryBytes && result.memoryBytes == 0)
    let binary = try await client.readRedisKey(empty.request, generation: generation, expectedHostID: host.id)
    #expect(binary.value == empty.value)
    let exact = await host.sent == commands
    #expect(exact)
}

@Test func a3991_cancellationLossReplacementAndRefusalNeverResendOrShowDiagnostics() async throws {
    let sample = RedisSample()
    var refusal = BNError()
    refusal.code = .toolFailed
    refusal.message = "Private diagnostic"
    let host = RedisHost([.hold, .lost, .answer(.error(refusal)), .answer(.done(BNDone())), .answer(.redisSources(sample.sources))])
    let client = host.client()
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let read = Task { try await client.scanRedis(sample.scan, generation: generation, expectedHostID: host.id) }
    var events = host.held.stream.makeAsyncIterator()
    _ = await events.next()
    read.cancel()
    await #expect(throws: CancellationError.self) { try await read.value }
    await #expect(throws: ConnectionError.stopped) {
        try await client.readRedisKey(sample.read, generation: generation, expectedHostID: host.id)
    }
    let next = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.scanRedis(sample.scan, generation: next, expectedHostID: host.id)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.scanRedis(sample.scan, generation: generation, expectedHostID: host.replacement)
    }
    #expect(await host.sent.count == 2)
    do {
        _ = try await client.readRedisKey(sample.read, generation: next, expectedHostID: host.replacement)
        Issue.record("A Redis refusal was accepted")
    } catch let error as CommandError {
        #expect(error.code == .toolFailed && !error.message.contains("Private diagnostic"))
    }
    await #expect(throws: CommandError.self) {
        try await client.listRedisSources(sample.list, generation: next, expectedHostID: host.replacement)
    }
    _ = try await client.listRedisSources(sample.list, generation: next, expectedHostID: host.replacement)
    #expect(await host.sent.count == 5)
}

@Test func a3991_anOlderProtocolCannotReceiveARead() async throws {
    let host = RedisHost([], version: 1)
    let client = host.client()
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    await #expect(throws: CommandError.self) {
        try await client.listRedisSources(RedisSample().list, generation: generation, expectedHostID: host.id)
    }
    #expect(await host.sent.isEmpty)
}

@Test func a3991_checkEverySourceAndKeepOriginsInFileOrder() throws {
    let sample = RedisSample()
    var valid = sample.sources
    valid.cut = true
    var remote = sample.source
    remote.sourceID = BastionID.make()
    remote.source.key = "OTHER"
    remote.host = "cache.example"
    remote.tag = .remote
    remote.tls = true
    var production = remote
    production.sourceID = BastionID.make()
    production.source.path = "service/.env.Production"
    production.host = "2001:db8::1"
    production.tag = .production
    valid.sources += [remote, production]
    #expect(try valid.confirms(sample.list))
    valid.sources.reverse()
    #expect(try !valid.confirms(sample.list))
    var duplicate = sample.sources
    duplicate.sources.append(sample.source)
    #expect(try !duplicate.confirms(sample.list))
    duplicate.sources[1].sourceID = BastionID.make()
    #expect(try !duplicate.confirms(sample.list))
    duplicate.sources[1].sourceID = sample.source.sourceID
    duplicate.sources[1].source.key = "OTHER"
    #expect(try !duplicate.confirms(sample.list))

    let unsafe: [(inout BNRedisSource) -> Void] = [
        { $0.sourceID = "unknown" }, { $0.port = 0 }, { $0.port = UInt32.max }, { $0.clearSource() },
        { $0.source.path = "../.env" }, { $0.source.path = ".git/.env" }, { $0.source.path = "/.env" },
        { $0.source.path = "app//.env" }, { $0.source.path = ".env.user@host" }, { $0.source.path = "service/.env.example" },
        { $0.source.path = "redis://cache.example/.env" }, { $0.source.path = ".env.\u{202e}hidden" },
        { $0.source.key = "1URL" }, { $0.source.key = "CACHE=a" }, { $0.source.key = "" },
        { $0.source.key = "PROD_URL" }, { $0.host = "user@cache.example" },
        { $0.host = "localhost" }, { $0.host = "[::1]" }, { $0.host = "bad_host" },
        { $0.host = "127.0.0.999" }, { $0.host = "127.0.0.2"; $0.tls = false },
        { $0.host = "a..example" }, { $0.host = "-bad.example" }, { $0.host = "https://cache.example" },
        { $0.host = String(repeating: "a", count: Limits.sshNameMax) }, { $0.tag = .unspecified },
        { $0.tag = .production }, { $0.tls = false }
    ]
    for change in unsafe {
        var list = sample.sources
        list.sources[0] = remote
        change(&list.sources[0])
        #expect(try !list.confirms(sample.list))
    }
    var large = sample.sources
    large.sources = (0...Limits.dataConnectionsMax).map { index in
        var item = sample.source
        item.sourceID = BastionID.make()
        item.source.key = "CACHE\(index)"
        return item
    }
    #expect(try !large.confirms(sample.list))
}

@Test func a3991_staleWorkspaceCanonicalPatternAndWrongBinaryKeyFailOnTheWire() async throws {
    let sample = RedisSample()
    var list = sample.sources
    list.workspaceCreatedMs += 1
    var batch = sample.batch
    batch.request.pattern = "cafe\u{301}:*"
    #expect(batch.request.pattern == sample.scan.pattern)
    var key = sample.key
    key.request.key.append(0)
    let host = RedisHost([.answer(.redisSources(list)), .answer(.redisBatch(batch)), .answer(.redisKey(key))])
    let client = host.client()
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    await #expect(throws: CommandError.self) {
        try await client.listRedisSources(sample.list, generation: generation, expectedHostID: host.id)
    }
    await #expect(throws: CommandError.self) {
        try await client.scanRedis(sample.scan, generation: generation, expectedHostID: host.id)
    }
    await #expect(throws: CommandError.self) {
        try await client.readRedisKey(sample.read, generation: generation, expectedHostID: host.id)
    }
    #expect(await host.sent.count == 3)
}

@Test func a3991_batchCapsAndStringAndMissingValuePresence() throws {
    let sample = RedisSample()
    var batch = sample.batch
    batch.request.cursor = 1
    #expect(try !batch.confirms(batch.request))
    batch.clearDatabaseSize()
    batch.keys = []
    #expect(try batch.confirms(batch.request))
    batch.keys = Array(repeating: Data(), count: Limits.dataSchemaObjectsMax + 1)
    #expect(try !batch.confirms(batch.request))
    batch.keys = [Data(count: Limits.dataResultBytes)]
    #expect(try !batch.confirms(batch.request))
    batch.keys = [Data(count: Limits.dataCellMaxBytes + 1)]
    #expect(try batch.confirms(batch.request))
    batch.request.target.sourceID = BastionID.make()
    #expect(try !batch.confirms(sample.scan))

    var key = sample.key
    key.cut = true
    #expect(try !key.confirms(sample.read))
    key.value = Data(count: Limits.dataCellFullMaxBytes)
    #expect(try key.confirms(sample.read))
    key.value.append(0)
    #expect(try !key.confirms(sample.read))
    key = sample.key
    key.clearTtlMs()
    #expect(try !key.confirms(sample.read))
    key.ttlMs = -2
    #expect(try !key.confirms(sample.read))
    key.kind = "none"
    #expect(try !key.confirms(sample.read))
    key.clearValue()
    #expect(try !key.confirms(sample.read))
    key.clearMemoryBytes()
    #expect(try key.confirms(sample.read))
    key.ttlMs = -1
    #expect(try !key.confirms(sample.read))
    key.kind = "string"
    #expect(try !key.confirms(sample.read))
    key.kind = "hash"
    #expect(try key.confirms(sample.read))
    key.kind = "custom-type"
    #expect(try key.confirms(sample.read))
    key.value = Data()
    #expect(try !key.confirms(sample.read))
    key.clearValue()
    key.kind = "type\r\n"
    #expect(try !key.confirms(sample.read))
}

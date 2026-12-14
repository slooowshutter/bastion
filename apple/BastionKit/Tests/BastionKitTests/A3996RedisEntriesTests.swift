import Foundation
import Testing
@testable import BastionKit

private func collection96(_ kind: String = "list", _ cursor: UInt64 = 0, reverse: Bool = false) -> BNReadRedisEntries {
    .with {
        $0.source.target.workspaceID = BastionID.make()
        $0.source.target.workspaceCreatedMs = 7
        $0.source.target.sourceID = BastionID.make()
        $0.source.key = Data([0, 0xff])
        $0.kind = kind
        $0.cursor = cursor
        $0.reverse = reverse
    }
}

private func redisPage(_ request: BNReadRedisEntries, count: UInt64 = 1) -> BNRedisEntries {
    .with {
        $0.request = request
        $0.count = count
        $0.entries = [BNRedisEntry()]
    }
}

@Test func a3996_sparseScansAndBinaryFieldsAreIndependentOfReportedCount() throws {
    for kind in ["hash", "set"] {
        let request = collection96(kind, .max)
        var page = redisPage(request)
        page.nextCursor = .max - 1
        page.entries = []
        #expect(try page.confirms(request))
        var member = BNRedisEntry()
        member.value = Data([0xff, 0])
        if kind == "hash" { member.field = Data() }
        page.entries = Array(repeating: member, count: Limits.dataSchemaObjectsMax)
        #expect(try page.confirms(request))
        page.entries.append(member)
        #expect(try !page.confirms(request))
        page.entries = [member]
        if kind == "hash" {
            page.entries[0].field = Data([0, 0xff])
            #expect(try page.confirms(request))
            page.entries[0].clearField()
        } else {
            page.entries[0].field = Data()
        }
        #expect(try !page.confirms(request))
        page.entries = [member]
        page.entries[0].score = "0"
        #expect(try !page.confirms(request))
        page.entries = [member]
        page.entries[0].value = Data(count: Limits.dataResultBytes)
        #expect(try !page.confirms(request))
        page.entries = [member]
        page.count = 0
        #expect(try !page.confirms(request))
        page.count = .max
        #expect(try !page.confirms(request))
    }
}

@Test func a3996_rangeLengthAndCursorAreExactInBothDirections() throws {
    for kind in ["list", "zset"] {
        for reverse in [false, true] {
            var member = BNRedisEntry()
            if kind == "zset" { member.score = "-0.012e+2" }
            let size = UInt64(Limits.dataPageRows)
            let first = collection96(kind, reverse: reverse)
            var page = redisPage(first, count: size + 1)
            page.entries = Array(repeating: member, count: Limits.dataPageRows)
            #expect(try !page.confirms(first))
            page.nextCursor = size
            #expect(try page.confirms(first))
            page.entries.append(member)
            #expect(try !page.confirms(first))
            page.entries = [member]
            #expect(try !page.confirms(first))
            let last = collection96(kind, UInt64(Int64.max) - 1, reverse: reverse)
            page.request = last
            page.count = UInt64(Int64.max)
            #expect(try !page.confirms(last))
            page.nextCursor = 0
            #expect(try page.confirms(last))
            page.entries[0].field = Data()
            #expect(try !page.confirms(last))
            page.entries = [member]
            page.count -= 1
            #expect(try !page.confirms(last))
        }
    }
}

@Test func a3996_sortedSetAcceptsOnlyRedisDecimalAndInfinityScores() throws {
    let request = collection96("zset")
    var page = redisPage(request)
    #expect(try !page.confirms(request))
    for score in ["0", "-2.25", "2e+3", "1.25E-60", "inf", "+inf", "-inf"] {
        page.entries[0].score = score
        #expect(try page.confirms(request))
    }
    for score in ["", " 3", "2.3\n", "NaN", "0x1p2", "1e999", "infinity", "1,23", "1.2.3", "−1", "3e"] {
        page.entries[0].score = score
        #expect(try !page.confirms(request))
    }
    page.request.kind = "list"
    page.entries[0].score = "0"
    #expect(try !page.confirms(page.request))
}

private actor CollectionHost: TransportDialer {
    enum Reply: Sendable {
        case page(BNRedisEntries)
        case hold, lost
    }

    let id = BastionID.make()
    let waiting = AsyncStream<Void>.makeStream()
    private(set) var sent = [BNReadRedisEntries]()
    private var replies: [Reply]

    init(_ replies: [Reply]) { self.replies = replies }

    func dial() -> any Transport { Wire(host: self) }

    private func answer(_ body: BNCommand.OneOf_Body?) -> Reply {
        guard case .readRedisEntries(let read) = body, !replies.isEmpty else {
            Issue.record("Unexpected or replayed Redis read")
            return .lost
        }
        sent.append(read)
        let step = replies.removeFirst()
        if case .hold = step { waiting.continuation.yield(()) }
        return step
    }

    private struct Wire: Transport {
        let host: CollectionHost
        let inbound = AsyncStream<Data>.makeStream()

        func receive() async -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }

        func close() async { inbound.continuation.finish() }

        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var reply = BNHostMessage()
            switch packet.body {
            case .hello:
                reply.welcome.protocol = Limits.protocolVersion
                reply.welcome.hostID = host.id
            case .ping(let ping):
                reply.pong.nonce = ping.nonce
            case .command(let command):
                switch await host.answer(command.body) {
                case .hold: return
                case .lost: inbound.continuation.finish(); return
                case .page(let page):
                    reply.commandResult.commandID = command.commandID
                    reply.commandResult.redisEntries = page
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

@Test func a3996_onlyBoundSelectionCanSendAndInterruptedReadsNeverReplay() async throws {
    let request = collection96("list", reverse: true)
    let page = redisPage(request)
    let host = CollectionHost([.hold, .lost, .page(page)])
    let client = host.client()
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    await #expect(throws: CommandError.self) { try await client.run(.readRedisEntries(request)) }
    await #expect(throws: ConnectionError.stopped) {
        try await client.readRedisEntries(request, generation: generation, expectedHostID: BastionID.make())
    }
    var large = request
    large.source.key = Data(count: Limits.dataCellMaxBytes + 1)
    var missing = request
    missing.clearSource()
    let invalid = [large, missing, collection96("string"), collection96("set", reverse: true),
                   collection96("hash", reverse: true), collection96("list", .max), collection96("zset", UInt64(Int64.max))]
    for value in invalid {
        await #expect(throws: CommandError.self) {
            try await client.readRedisEntries(value, generation: generation, expectedHostID: host.id)
        }
    }
    #expect(await host.sent.isEmpty)
    let waiting = Task {
        try await client.readRedisEntries(request, generation: generation, expectedHostID: host.id)
    }
    var events = host.waiting.stream.makeAsyncIterator()
    _ = await events.next()
    waiting.cancel()
    await #expect(throws: CancellationError.self) { try await waiting.value }
    await #expect(throws: ConnectionError.stopped) {
        try await client.readRedisEntries(request, generation: generation, expectedHostID: host.id)
    }
    let fresh = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.readRedisEntries(request, generation: generation, expectedHostID: host.id)
    }
    let received = try await client.readRedisEntries(request, generation: fresh, expectedHostID: host.id)
    #expect(received == page)
    let sent = await host.sent
    #expect(sent == [request, request, request])
}

@Test func a3996_rejectsStaleSourcesAndIncompleteEchoesOnTheWire() async throws {
    let request = collection96("set", .max)
    let edits: [(inout BNRedisEntries) -> Void] = [
        { $0.clearRequest() }, { $0.request.source.target.workspaceID = BastionID.make() },
        { $0.request.source.target.sourceID = BastionID.make() }, { $0.request.source.target.workspaceCreatedMs += 1 },
        { $0.request.source.key.append(0) }, { $0.request.kind = "hash" },
        { $0.request.cursor -= 1 }, { $0.request.reverse = true }, { $0.entries[0].field = Data() }
    ]
    var valid = redisPage(request)
    valid.entries[0].value = Data([0, 0xff])
    var steps = edits.map { edit -> CollectionHost.Reply in
        var reply = valid
        edit(&reply)
        return .page(reply)
    }
    steps.append(.page(valid))
    let host = CollectionHost(steps)
    let client = host.client()
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    for _ in edits {
        await #expect(throws: CommandError.self) {
            try await client.readRedisEntries(request, generation: generation, expectedHostID: host.id)
        }
    }
    let result = try await client.readRedisEntries(request, generation: generation, expectedHostID: host.id)
    #expect(result == valid)
}

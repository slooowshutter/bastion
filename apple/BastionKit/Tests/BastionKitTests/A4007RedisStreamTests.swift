import Foundation
import Testing
@testable import BastionKit

private func streamPage07() -> BNRedisStreamPage {
    var page = BNRedisStreamPage()
    page.request.source.target.workspaceID = BastionID.make()
    page.request.source.target.workspaceCreatedMs = 7
    page.request.source.target.sourceID = BastionID.make()
    page.request.source.key = Data([0, 0xff])
    var group = BNRedisStreamGroup()
    group.lastDelivered = .init()
    page.groups.append(group)
    group.name = Data([0, 0xff])
    group.lag = 0
    group.pending = UInt64(Int64.max)
    group.lastDelivered.sequence = .max
    page.groups.append(group)
    var entry = BNRedisStreamEntry()
    entry.id.milliseconds = .max
    entry.id.sequence = .max
    entry.fields = [BNRedisStreamField(), .with { $0.value = Data([0xff]) },
                    .with { $0.name = Data([0, 0xff]); $0.value = Data([0]) }]
    page.entries.append(entry)
    entry.id.sequence -= 1
    page.entries.append(entry)
    entry.id.milliseconds = 0
    entry.id.sequence = 1
    page.entries.append(entry)
    return page
}

@Test func a4007_exactStreamGroupsAllowEmptyNamesAndDistinguishUnknownLag() throws {
    let page = streamPage07()
    let request = page.request
    #expect(try page.confirms(request))
    #expect(!page.groups[0].hasLag && page.groups[1].hasLag)
    var empty = page
    empty.entries = []
    #expect(try empty.confirms(request))
    let bad: [(inout BNRedisStreamPage) -> Void] = [
        { $0.clearRequest() }, { $0.request.source.key.append(0) },
        { $0.request.source.target.workspaceCreatedMs += 1 }, { $0.request.source.target.sourceID = BastionID.make() },
        { $0.groups[1].name = Data() }, { $0.groups[0].clearLastDelivered() },
        { $0.groups[1].consumers = .max }, { $0.groups[1].pending = .max }, { $0.groups[1].lag = .max },
        { $0.entries[0].clearID() }, { $0.entries[2].id.sequence = 0 },
        { $0.entries[1].fields = [] }, { $0.entries[0].id.sequence -= 1 },
        { $0.entries.swapAt(1, 2) }, { $0.entries[0].fields[1].value = Data(count: Limits.dataResultBytes) }
    ]
    for change in bad {
        var changed = page
        change(&changed)
        #expect(try !changed.confirms(request))
    }
}

@Test func a4007_continuationRequiresStrictlyOlderEntriesAndNoGroups() throws {
    var page = streamPage07()
    page.request.before = page.entries.removeFirst().id
    #expect(try !page.confirms(page.request))
    page.groups.removeAll()
    #expect(try page.confirms(page.request))
    page.request.before.sequence -= 1
    #expect(try !page.confirms(page.request))
    page.request.before.milliseconds -= 1
    #expect(try !page.confirms(page.request))
    page.entries.removeAll()
    #expect(try page.confirms(page.request))
    page.request.before = .init()
    #expect(!page.request.validRedisRequest)
    page.request.before.sequence = 1
    #expect(try page.confirms(page.request))
    page.request.source.key = Data(count: Limits.dataCellMaxBytes + 1)
    #expect(!page.request.validRedisRequest)
    page.request.clearSource()
    #expect(!page.request.validRedisRequest)
}

@Test func a4007_enforceGroupEntryAndTotalFieldLimitsWithoutLosingDuplicateFields() throws {
    var page = streamPage07()
    let request = page.request
    page.groups = (0..<Limits.dataSchemaObjectsMax).map { index in
        .with { $0.name = Data(String(index).utf8); $0.lastDelivered = .init() }
    }
    #expect(try page.confirms(request))
    page.groups.append(.with { $0.lastDelivered = .init() })
    #expect(try !page.confirms(request))
    page.groups.removeAll()
    page.entries = (1...Limits.dataPageRows).reversed().map { index in
        .with { $0.id.milliseconds = UInt64(index); $0.fields = [BNRedisStreamField()] }
    }
    #expect(try page.confirms(request))
    page.entries.append(.with { $0.id.sequence = 1; $0.fields = [BNRedisStreamField()] })
    #expect(try !page.confirms(request))
    page.entries = Array(page.entries.prefix(2))
    page.entries[0].fields = Array(repeating: BNRedisStreamField(), count: Limits.dataSchemaObjectsMax - 1)
    #expect(try page.confirms(request))
    page.entries[1].fields.append(BNRedisStreamField())
    #expect(try !page.confirms(request))
}

@Test func a4007_lostStreamPageIsNotReplayedAndOnlyCurrentMacMayReadExactBinaryData() async throws {
    let page = streamPage07()
    let request = page.request
    let host = BastionID.make()
    let id = BastionID.make()
    var stale = page
    stale.request.source.key = Data()
    func clientLine(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
        let frame = try FrameCodec.encode(BNClientMessage.with { $0.body = body })
        return ReplayLine(n: 1, conn: 1, direction: .client, frame: frame)
    }
    func hostLine(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
        let frame = try FrameCodec.encode(BNHostMessage.with { $0.body = body })
        return ReplayLine(n: 2, conn: 1, direction: .host, frame: frame)
    }
    let hello = try clientLine(.hello(.with { $0.protocol = Limits.protocolVersion }))
    let welcome = try hostLine(.welcome(.with { $0.protocol = Limits.protocolVersion; $0.hostID = host }))
    let subscribe = try clientLine(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name }))
    let read = try clientLine(.command(.with { $0.commandID = id; $0.readRedisStream = request }))
    let wrong = try hostLine(.commandResult(.with { $0.commandID = id; $0.redisStreamPage = stale }))
    let correct = try hostLine(.commandResult(.with { $0.commandID = id; $0.redisStreamPage = page }))
    // First connection ends on receipt of the command. The last unused
    // request keeps the second connection open until the test stops it.
    let wire = ReplayDialer(connections: [[hello, welcome, subscribe, read],
                                          [hello, welcome, subscribe, read, wrong, read, correct, read]])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    await #expect(throws: CommandError.self) { try await client.run(.readRedisStream(request)) }
    await #expect(throws: ConnectionError.stopped) {
        try await client.readRedisStream(request, generation: generation, expectedHostID: BastionID.make())
    }
    var zero = request
    zero.before = .init()
    await #expect(throws: CommandError.self) {
        try await client.readRedisStream(zero, generation: generation, expectedHostID: host)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.readRedisStream(request, generation: generation, expectedHostID: host)
    }
    let fresh = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.readRedisStream(request, generation: generation, expectedHostID: host)
    }
    await #expect(throws: CommandError.self) {
        try await client.readRedisStream(request, generation: fresh, expectedHostID: host)
    }
    let result = try await client.readRedisStream(request, generation: fresh, expectedHostID: host)
    #expect(result == page)
    let frames = await wire.clientFramesByConnection()
    let commands = try frames.map { link in
        try link.compactMap { frame -> BNCommand.OneOf_Body? in
            guard case .message(let message) = try FrameCodec.decodeFromClient(frame) else { return nil }
            return message.command.body
        }
    }
    #expect(commands == [[.readRedisStream(request)], [.readRedisStream(request), .readRedisStream(request)]])
    let mismatches = await wire.allMismatches()
    #expect(mismatches == [])
}

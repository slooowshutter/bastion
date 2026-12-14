import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

// A923's in-memory host normally omits its host ID. Advertise the pinned
// identity in its welcome while leaving command handling and reconnects intact.
private struct A3992Dialer: TransportDialer {
    let host: A923Host
    let id: String

    func dial() async throws -> any Transport {
        Link(host: host, id: id, number: await host.accept())
    }

    private struct Link: Transport {
        let host: A923Host
        let id: String
        let number: Int

        func send(_ frame: Data) async throws { try await host.received(number, frame) }
        func close() async { await host.cut(number) }

        func receive() async throws -> Data? {
            guard let frame = await host.next(number) else { return nil }
            if case .message(var message) = try FrameCodec.decodeFromHost(frame), case .welcome = message.body {
                message.welcome.hostID = id
                return try FrameCodec.encode(message)
            }
            return frame
        }
    }
}

private struct A3992Fixture: Sendable {
    let wire = A923Host()
    let hostID = BastionID.make()
    let space = BNWorkspace.with { $0.workspaceID = BastionID.make(); $0.createdMs = 10; $0.state = .ready }
    let source = BastionID.make()
    let other = BastionID.make()
    let binary = Data([0, 0xff, 0x80])
    let large = Data(repeating: 1, count: Limits.dataCellMaxBytes + 1)

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        func item(_ id: String, _ key: String) -> BNRedisSource {
            .with {
                $0.sourceID = id; $0.source.path = ".env.local"; $0.source.key = key
                $0.host = "localhost"; $0.port = UInt32(Limits.redisDefaultPort); $0.tag = .local
            }
        }
        switch command.body {
        case .listRedisSources:
            return .redisSources(.with {
                $0.workspaceID = space.workspaceID; $0.workspaceCreatedMs = space.createdMs
                $0.cut = true; $0.sources = [item(source, "FIRST"), item(other, "SECOND")]
            })
        case .scanRedis(let scan):
            return .redisBatch(.with {
                $0.request = scan
                switch scan.cursor {
                case 0:
                    $0.databaseSize = 1; $0.nextCursor = 7
                    $0.keys = [binary, Data(), binary, large]
                case 7: $0.nextCursor = 9
                default: $0.keys = [Data(), Data("é".utf8), Data("e\u{301}".utf8)]
                }
            })
        case .readRedisKey(let key):
            return .redisKey(.with {
                $0.request = key; $0.kind = "string"; $0.value = key.key; $0.ttlMs = -1
            })
        default: return nil
        }
    }

    @MainActor func visit(_ test: @MainActor (RedisBrowserModel, Connection) async throws -> Void) async throws {
        await wire.set(answer: answer)
        var timing = ConnectionTiming.standard
        timing.reconnectDelays = [0]
        let connection = Connection(dialer: A3992Dialer(host: wire, id: hostID),
                                    credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"),
                                    timing: timing)
        await connection.start()
        do {
            try await a923Until("a verified connection") { await connection.chatActionGeneration != nil }
            let model = RedisBrowserModel(workspace: space, connection: connection, expectedHostID: hostID, current: { true })
            #expect(!model.busy && !model.canRun && !model.discovered)
            #expect(await wire.commands.isEmpty)
            model.discover(revision: model.revision)
            try await a923Until("discovery") { !model.busy }
            try #require(model.discovered && model.cut && model.sources.count == 2 && model.error == nil)
            #expect(model.selected == nil && !model.canRun)
            model.select(source, revision: model.revision)
            #expect(model.selected?.sourceID == source && model.canRun && !model.canNext)
            #expect(await wire.commands.count == 1)
            try await test(model, connection)
            model.close()
        } catch {
            await connection.stop()
            throw error
        }
        await connection.stop()
    }
}

@MainActor @Test func a3992_explicitScanPreservesRawKeyOrderAcrossEmptyPagesAndNeverGuessesCompletion() async throws {
    let fixture = A3992Fixture()
    try await fixture.visit { model, _ in
        let filter = model.revision
        model.setPattern("s", revision: filter)
        model.setPattern(" session ", revision: filter)
        #expect(model.match == "*session*" && model.revision == filter)
        model.setKind("string", revision: filter)
        model.run(revision: filter)
        #expect(!model.busy && model.keys.isEmpty)
        #expect(await fixture.wire.commands.count == 1)
        let first = model.revision
        model.run(revision: first)
        model.run(revision: first)
        try await a923Until("the first scan") { !model.busy }
        let query = try #require(await fixture.wire.commands.last?.command.scanRedis)
        #expect(query.pattern == "*session*" && query.kind == "string" && query.cursor == 0)
        #expect(query.target.sourceID == fixture.source && query.target.workspaceID == fixture.space.workspaceID)
        #expect(model.keys == [fixture.binary, Data(), fixture.large])
        #expect(model.canNext && model.databaseSize == 1)
        model.open(fixture.large, revision: model.revision)
        model.open(Data([5]), revision: model.revision)
        #expect(!model.busy && model.detail == nil && !model.canOpen(fixture.large))
        for key in [fixture.binary, Data()] {
            let time = Date()
            model.open(key, revision: model.revision)
            try await a923Until("a selected binary or empty key") { !model.busy }
            let result = try #require(model.detail)
            let at = try #require(model.detailReadAt)
            #expect(result.request.key == key && result.hasValue && result.value == key)
            #expect(at >= time && at <= Date())
            model.closeDetail(revision: model.revision)
            #expect(model.detail == nil && model.detailReadAt == nil)
        }
        let previous = model.revision
        model.next(revision: previous)
        try await a923Until("an empty page") { !model.busy }
        #expect(model.canNext && model.keys.count == 3 && model.databaseSize == 1)
        model.next(revision: previous)
        #expect(!model.busy)
        model.next(revision: model.revision)
        try await a923Until("the final page") { !model.busy }
        #expect(model.keys == [fixture.binary, Data(), fixture.large, Data("é".utf8), Data("e\u{301}".utf8)])
        #expect(!model.canNext && model.progress?.contains("Scan complete") == true)
        let commands = await fixture.wire.commands.map(\.command)
        #expect(commands.count == 6)
        #expect(commands.compactMap { command -> UInt64? in
            if case .scanRedis(let scan) = command.body { return scan.cursor }
            return nil
        } == [0, 7, 9])
        model.close()
        #expect(model.sources.isEmpty && model.keys.isEmpty && model.pattern.isEmpty && model.selected == nil)
    }
}

@MainActor @Test func a3992_filtersStopAndReplacementDiscardHeldReadsAndRefuseStaleButtons() async throws {
    let fixture = A3992Fixture()
    try await fixture.visit { model, _ in
        let key = fixture.binary
        for pattern in ["*", "a?b", "[ab]", "é", "e\u{301}"] {
            model.setPattern(pattern, revision: model.revision)
            #expect(model.keys.isEmpty && model.detail == nil && !model.canNext)
            let sent = await fixture.wire.commands.count
            let revision = model.revision
            model.run(revision: revision)
            try await a923Until("a fresh scan") { !model.busy }
            #expect(model.canOpen(key) && model.canNext)
            #expect(await fixture.wire.commands.count == sent + 1)
            let actual = await fixture.wire.commands.last?.command.scanRedis.pattern
            #expect(actual?.utf8.elementsEqual(model.match.utf8) == true)
        }
        let count = await fixture.wire.commands.count
        model.setPattern("bad\n", revision: model.revision)
        model.run(revision: model.revision)
        #expect(!model.busy && model.error != nil && model.keys.isEmpty)
        model.setPattern(String(repeating: "a", count: Limits.dataFilterValueMaxBytes), revision: model.revision)
        #expect(!model.canRun && model.error != nil)
        model.setPattern("", revision: model.revision)
        model.setKind("unknown", revision: model.revision)
        #expect(!model.canRun && model.error != nil)
        model.setKind("", revision: model.revision)
        #expect(model.match == "*" && model.canRun)
        #expect(await fixture.wire.commands.count == count)
        for action in ["filter", "type", "stop", "source"] {
            model.run(revision: model.revision)
            try await a923Until("the scan before a delayed key") { !model.busy }
            await fixture.wire.hold { _ in true }
            let before = await fixture.wire.commands.count
            let old = model.revision
            model.open(key, revision: old)
            try await a923Until("held key") { await fixture.wire.commands.count == before + 1 }
            switch action {
            case "filter": model.setPattern("changed", revision: model.revision)
            case "type": model.setKind("hash", revision: model.revision)
            case "stop": model.stop(revision: model.revision)
            default: model.select(fixture.other, revision: model.revision)
            }
            #expect(!model.busy && model.keys.isEmpty && model.detail == nil && model.databaseSize == nil)
            await fixture.wire.release()
            model.open(key, revision: old)
            #expect(!model.busy && model.detailReadAt == nil && !model.canNext)
        }
        #expect(model.selected?.sourceID == fixture.other && model.pattern.isEmpty && model.kind.isEmpty)
        model.run(revision: model.revision)
        try await a923Until("the new source") { !model.busy }
        #expect(await fixture.wire.commands.last?.command.scanRedis.target.sourceID == fixture.other)
        #expect(model.detail == nil && model.detailReadAt == nil)
    }
}

@MainActor @Test func a3992_disconnectedOrLostVisitsCannotReuseResultsOrReplay() async throws {
    let fixture = A3992Fixture()
    try await fixture.visit { model, connection in
        let owner = Shared(true)
        let second = RedisBrowserModel(workspace: fixture.space, connection: connection, expectedHostID: fixture.hostID,
                                       current: { owner.value })
        await fixture.wire.hold { _ in true }
        second.discover(revision: second.revision)
        try await a923Until("held discovery") { await fixture.wire.commands.count == 2 }
        owner.change { $0 = false }
        await fixture.wire.release()
        try await a923Until("discarded discovery") { !second.busy }
        #expect(!second.discovered && second.sources.isEmpty && second.error != nil)
        owner.change { $0 = true }
        second.discover(revision: second.revision)
        #expect(!second.busy)
        model.run(revision: model.revision)
        try await a923Until("keys") { !model.busy }
        try #require(!model.keys.isEmpty)
        let generation = try #require(await connection.chatActionGeneration)
        await fixture.wire.cut(1)
        try await a923Until("same host, different generation") {
            guard let next = await connection.chatActionGeneration else { return false }
            return next != generation
        }
        let previous = model.revision
        model.validate()
        try await a923Until("the old keys are gone") { model.keys.isEmpty }
        model.next(revision: previous)
        model.discover(revision: model.revision)
        #expect(!model.busy && model.error != nil && model.sources.isEmpty && model.selected == nil)
        #expect(await fixture.wire.commands.count == 3)
    }
}

@MainActor @Test func a3992_repeatedCursorsAndRefusalsNeverMislabelOrLeakKeys() async throws {
    let fixture = A3992Fixture()
    try await fixture.visit { model, _ in
        model.run(revision: model.revision)
        try await a923Until("first page") { !model.busy }
        let keys = model.keys
        await fixture.wire.set { command in
            .redisBatch(.with { $0.request = command.scanRedis; $0.nextCursor = 7; $0.keys = [Data([8])] })
        }
        model.next(revision: model.revision)
        try await a923Until("invalid cursor") { !model.busy }
        #expect(!model.canNext && model.keys == keys && model.error?.contains("cursor") == true)
        await fixture.wire.set { _ in a35Error(.failedPrecondition, "untrusted diagnostic") }
        model.open(fixture.binary, revision: model.revision)
        try await a923Until("a refused source") { !model.busy }
        let error = try #require(model.error)
        #expect(!error.contains("untrusted") && model.sources.isEmpty && model.keys.isEmpty && model.detail == nil)
    }
}

@MainActor @Test func a3992_countsOnlyUniqueBytesAndStopsBeforeAnOversizedBatch() async throws {
    let fixture = A3992Fixture()
    try await fixture.visit { model, _ in
        let full = (0..<Limits.dataSchemaObjectsMax).map { Data(String($0).utf8) }
        await fixture.wire.set { command in
            .redisBatch(.with { $0.request = command.scanRedis; $0.nextCursor = 5; $0.keys = full })
        }
        model.run(revision: model.revision)
        try await a923Until("the key count limit") { !model.busy }
        #expect(!model.canNext && model.keys == full && model.progress?.contains("limit") == true)
        let half = Limits.dataResultBytes / 2
        let first = Data(repeating: 1, count: half)
        let more = Data(repeating: 2, count: half)
        await fixture.wire.set { command in
            .redisBatch(.with {
                $0.request = command.scanRedis
                switch command.scanRedis.cursor {
                case 0: $0.nextCursor = 1; $0.keys = [first]
                case 1: $0.nextCursor = 2; $0.keys = [first, Data([3])]
                default: $0.keys = [Data([4]), more]
                }
            })
        }
        model.run(revision: model.revision)
        try await a923Until("a large key") { !model.busy }
        try #require(model.canNext && model.keys == [first])
        model.next(revision: model.revision)
        try await a923Until("a duplicate large key") { !model.busy }
        try #require(model.canNext && model.keys == [first, Data([3])])
        model.next(revision: model.revision)
        try await a923Until("the key byte limit") { !model.busy }
        #expect(!model.canNext && model.keys == [first, Data([3])])
        #expect(model.progress?.contains("key bytes") == true)
    }
}

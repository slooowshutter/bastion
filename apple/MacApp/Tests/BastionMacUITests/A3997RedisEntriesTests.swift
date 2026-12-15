import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

// Share the verified key selection with the mounted detail tests.
struct A3997Fixture: TransportDialer {
    let kind: String
    let wire = A923Host()
    let hostID = BastionID.make()
    let space = BNWorkspace.with { $0.workspaceID = BastionID.make(); $0.createdMs = 10; $0.state = .ready }
    let source = BastionID.make()
    let key = Data([0, 0xff])

    func dial() async throws -> any Transport {
        Link(host: wire, id: hostID, number: await wire.accept())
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

    private func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .listRedisSources:
            return .redisSources(.with {
                $0.workspaceID = space.workspaceID; $0.workspaceCreatedMs = space.createdMs
                $0.sources = [.with {
                    $0.sourceID = source; $0.source.path = ".env.local"; $0.source.key = "CACHE"
                    $0.host = "localhost"; $0.port = UInt32(Limits.redisDefaultPort); $0.tag = .local
                }]
            })
        case .scanRedis(let scan):
            return .redisBatch(.with { $0.request = scan; $0.keys = [key] })
        case .readRedisKey(let request):
            return .redisKey(.with {
                $0.request = request; $0.kind = kind; $0.ttlMs = -1
                if kind == "string" { $0.value = Data() }
            })
        default: return nil
        }
    }

    @MainActor func visit(
        current: @escaping @MainActor () -> Bool = { true },
        _ test: @MainActor (RedisBrowserModel, Connection) async throws -> Void
    ) async throws {
        await wire.set(answer: answer)
        var timing = ConnectionTiming.standard
        timing.reconnectDelays = [0]
        let connection = Connection(dialer: self, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"),
                                    timing: timing)
        await connection.start()
        do {
            try await a923Until("a verified connection") { await connection.chatActionGeneration != nil }
            let model = RedisBrowserModel(workspace: space, connection: connection, expectedHostID: hostID, current: current)
            defer { model.close() }
            model.discover(revision: model.revision)
            try await a923Until("source discovery") { !model.busy }
            model.select(source, revision: model.revision)
            model.run(revision: model.revision)
            try await a923Until("keys") { !model.busy }
            model.open(key, revision: model.revision)
            try await a923Until("key detail") { !model.busy }
            try #require(model.detail?.kind == kind && model.entries.isEmpty && model.entryCount == nil)
            try #require(await wire.commands.count == 3)
            try await test(model, connection)
        } catch {
            await connection.stop()
            throw error
        }
        await connection.stop()
    }
}

private func a3997Page(
    _ command: BNCommand, count: UInt64, next: UInt64 = 0, entries: [BNRedisEntry] = []
) -> BNCommandResult.OneOf_Result {
    .redisEntries(.with {
        $0.request = command.readRedisEntries
        $0.count = count
        $0.nextCursor = next
        $0.entries = entries
    })
}

@MainActor @Test func a3997_scansKeepFirstRawFieldsAndMembersOverExplicitSparsePages() async throws {
    for kind in ["hash", "set"] {
        let f = A3997Fixture(kind: kind)
        let first = BNRedisEntry.with {
            if kind == "hash" { $0.field = Data() }
            $0.value = Data()
        }
        let repeated = BNRedisEntry.with {
            if kind == "hash" { $0.field = Data(); $0.value = Data([1]) }
        }
        let last = BNRedisEntry.with {
            if kind == "hash" { $0.field = f.key }
            $0.value = f.key
        }
        try await f.visit { model, _ in
            await f.wire.set { command in
                switch command.readRedisEntries.cursor {
                case 0: a3997Page(command, count: 2, next: 7, entries: [first, repeated])
                case 7: a3997Page(command, count: 2, next: 9)
                default: a3997Page(command, count: 2, entries: [repeated, last])
                }
            }
            let start = model.revision
            model.setReverse(true, revision: start)
            #expect(!model.reverse && model.canReadEntries && !model.canReadMoreEntries)
            model.readEntries(revision: start)
            model.readEntries(revision: start)
            try await a923Until("first page") { !model.busy }
            try #require(model.canReadMoreEntries && model.entryCount == 2 && model.entries == [first])
            model.moreEntries(revision: model.revision)
            try await a923Until("sparse page") { !model.busy }
            try #require(model.canReadMoreEntries && model.entries == [first])
            model.moreEntries(revision: model.revision)
            try await a923Until("last page") { !model.busy }
            #expect(!model.canReadMoreEntries && model.entries == [first, last])
            #expect(model.entryProgress?.contains("Repeated") == true)
            #expect(model.entryProgress?.contains("Live data") == true)
            let reads = await f.wire.commands.dropFirst(3).map { $0.command.readRedisEntries }
            #expect(reads.map(\.cursor) == [0, 7, 9])
            #expect(reads.allSatisfy { $0.source == model.detail?.request && $0.kind == kind && !$0.reverse })
        }
    }
}

@MainActor @Test func a3997_listAndSortedSetRetainRanksAndRequireFreshReadsAfterReversing() async throws {
    for kind in ["list", "zset"] {
        let f = A3997Fixture(kind: kind)
        let rows = (0...Limits.dataPageRows).map { i in
            BNRedisEntry.with {
                if kind == "zset" {
                    $0.value = Data(String(i).utf8)
                    $0.score = i == 0 ? "-inf" : i == Limits.dataPageRows ? "+inf" : String(i)
                } else if i == 0 {
                    $0.value = f.key
                }
            }
        }
        try await f.visit { model, _ in
            await f.wire.set { command in
                let read = command.readRedisEntries
                let ordered = read.reverse ? Array(rows.reversed()) : rows
                if read.cursor == 0 {
                    return a3997Page(command, count: UInt64(rows.count), next: UInt64(Limits.dataPageRows),
                                     entries: Array(ordered.prefix(Limits.dataPageRows)))
                }
                return a3997Page(command, count: UInt64(rows.count), entries: Array(ordered.suffix(1)))
            }
            model.readEntries(revision: model.revision)
            try await a923Until("ordered page") { !model.busy }
            try #require(model.canReadMoreEntries && model.entries == Array(rows.dropLast()))
            let previous = model.revision
            model.setReverse(true, revision: previous)
            model.moreEntries(revision: previous)
            #expect(model.reverse && model.entries.isEmpty && model.entryCount == nil && !model.busy)
            #expect(await f.wire.commands.count == 4)
            model.readEntries(revision: model.revision)
            try await a923Until("reverse page") { !model.busy }
            try #require(model.canReadMoreEntries)
            model.moreEntries(revision: model.revision)
            try await a923Until("last offset") { !model.busy }
            #expect(model.entries == Array(rows.reversed()) && !model.canReadMoreEntries)
            model.closeDetail(revision: model.revision)
            #expect(!model.reverse && model.entries.isEmpty && model.entryProgress == nil)
        }
    }
}

@MainActor @Test func a3997_heldRepliesNeverRepopulateAStoppedReversedClosedOrRetiredVisit() async throws {
    let owner = Shared(true)
    let f = A3997Fixture(kind: "list")
    try await f.visit(current: { owner.value }) { model, _ in
        await f.wire.set { command in
            let row = BNRedisEntry.with { $0.value = Data([command.readRedisEntries.reverse ? 1 : 0]) }
            return a3997Page(command, count: 1, entries: [row])
        }
        await f.wire.hold { _ in true }
        model.readEntries(revision: model.revision)
        try await a923Until("held forward page") { await f.wire.commands.count == 4 }
        model.setReverse(true, revision: model.revision)
        #expect(!model.busy && model.canReadEntries && model.reverse)
        model.readEntries(revision: model.revision)
        try await a923Until("held reverse page") { await f.wire.commands.count == 5 }
        model.stop(revision: model.revision)
        #expect(model.error != nil && model.entries.isEmpty && model.canReadEntries)
        await f.wire.release()
        model.readEntries(revision: model.revision)
        try await a923Until("fresh reply after stop") { !model.busy }
        #expect(model.entries.map(\.value) == [Data([1])] && model.error == nil)
        await f.wire.hold { _ in true }
        model.readEntries(revision: model.revision)
        try await a923Until("held page on close") { await f.wire.commands.count == 7 }
        let stale = model.revision
        model.closeDetail(revision: stale)
        await f.wire.release()
        model.readEntries(revision: stale)
        #expect(!model.busy && model.entries.isEmpty && model.detail == nil && model.keys == [f.key])
        #expect(!model.canReadEntries && !model.reverse)
    }
    let lost = A3997Fixture(kind: "set")
    try await lost.visit(current: { owner.value }) { model, _ in
        await lost.wire.set { a3997Page($0, count: 1, entries: [BNRedisEntry()]) }
        await lost.wire.hold { _ in true }
        model.readEntries(revision: model.revision)
        try await a923Until("held page on owner change") { await lost.wire.commands.count == 4 }
        owner.change { $0 = false }
        await lost.wire.release()
        try await a923Until("retirement") { !model.busy }
        #expect(model.error != nil && model.selected == nil && model.entries.isEmpty && model.detail == nil)
    }
}

@MainActor @Test func a3997_pageErrorsKeepRetryCursorButAnExpiredKeyOrLostConnectionInvalidatesIt() async throws {
    let f = A3997Fixture(kind: "set")
    try await f.visit { model, _ in
        await f.wire.set { a3997Page($0, count: 2, next: 7, entries: [BNRedisEntry()]) }
        model.readEntries(revision: model.revision)
        try await a923Until("first page") { !model.busy }
        await f.wire.set { _ in a35Error(.toolFailed, "untrusted diagnostic") }
        model.moreEntries(revision: model.revision)
        try await a923Until("transient failure") { !model.busy }
        try #require(model.canReadMoreEntries && model.entries.count == 1)
        #expect(model.error?.contains("untrusted") == false)
        await f.wire.set { _ in a35Error(.limitExceeded, "untrusted diagnostic") }
        model.moreEntries(revision: model.revision)
        try await a923Until("explicit retry") { !model.busy }
        let reads = await f.wire.commands.dropFirst(3).map { $0.command.readRedisEntries.cursor }
        #expect(reads == [0, 7, 7])
        #expect(model.entries.count == 1 && !model.canReadMoreEntries)
        #expect(model.entryProgress?.contains("limit") == true)
        await f.wire.set { _ in a35Error(.failedPrecondition, "untrusted diagnostic") }
        model.readEntries(revision: model.revision)
        try await a923Until("expired key") { !model.busy }
        #expect(model.detail == nil && model.entries.isEmpty && !model.canReadEntries)
        #expect(model.error?.contains("untrusted") == false)
    }
    let disconnected = A3997Fixture(kind: "hash")
    try await disconnected.visit { model, connection in
        let generation = try #require(await connection.chatActionGeneration)
        await disconnected.wire.hold { _ in true }
        model.readEntries(revision: model.revision)
        try await a923Until("held page") { await disconnected.wire.commands.count == 4 }
        await disconnected.wire.cut(1)
        try await a923Until("a new generation") {
            guard let next = await connection.chatActionGeneration else { return false }
            return generation != next && !model.busy
        }
        #expect(model.detail == nil && !model.canReadEntries && model.error != nil)
        #expect(await disconnected.wire.commands.count == 4)
    }
}

@MainActor @Test func a3997_scanCyclesMissingItemsAndChangingTotalsCannotClaimCompletion() async throws {
    let f = A3997Fixture(kind: "set")
    try await f.visit { model, _ in
        await f.wire.set { command in
            let cursor = command.readRedisEntries.cursor
            return a3997Page(command, count: 2, next: cursor == 7 ? 8 : 7)
        }
        model.readEntries(revision: model.revision)
        try await a923Until("sparse start") { !model.busy }
        for _ in 0..<2 {
            model.moreEntries(revision: model.revision)
            try await a923Until("sparse loop") { !model.busy }
        }
        #expect(!model.canReadMoreEntries && model.entryProgress?.contains("cursor") == true)
        await f.wire.set { a3997Page($0, count: 2, entries: [BNRedisEntry()]) }
        model.readEntries(revision: model.revision)
        try await a923Until("missing item") { !model.busy }
        #expect(!model.canReadMoreEntries && model.entryProgress?.contains("Incomplete") == true)
        await f.wire.set { command in
            if command.readRedisEntries.cursor == 0 {
                return a3997Page(command, count: 2, next: 7, entries: [BNRedisEntry()])
            }
            return a3997Page(command, count: 3)
        }
        model.readEntries(revision: model.revision)
        try await a923Until("before count change") { !model.busy }
        model.moreEntries(revision: model.revision)
        try await a923Until("after count change") { !model.busy }
        #expect(model.error?.contains("changed") == true && model.entries.isEmpty)
        #expect(model.canReadEntries && !model.canReadMoreEntries && model.entryCount == nil)
    }
}

@MainActor @Test func a3997_retentionCapsStopWholePagesAndScopeChangesClearEntries() async throws {
    let f = A3997Fixture(kind: "hash")
    try await f.visit { model, _ in
        let full = (0..<Limits.dataSchemaObjectsMax).map { i in BNRedisEntry.with { $0.field = Data(String(i).utf8) } }
        await f.wire.set { a3997Page($0, count: UInt64(full.count + 1), next: 4, entries: full) }
        model.readEntries(revision: model.revision)
        try await a923Until("entry cap") { !model.busy }
        #expect(model.entries == full && !model.canReadMoreEntries && model.entryProgress?.contains("limit") == true)
        let half = Data(repeating: 8, count: Limits.dataResultBytes / 2)
        let first = BNRedisEntry.with { $0.field = half }
        let small = BNRedisEntry.with { $0.field = Data([1]) }
        let last = BNRedisEntry.with { $0.field = Data(); $0.value = half }
        await f.wire.set { command in
            if command.readRedisEntries.cursor == 0 {
                return a3997Page(command, count: 3, next: 8, entries: [first])
            }
            return a3997Page(command, count: 3, entries: [small, last])
        }
        model.readEntries(revision: model.revision)
        try await a923Until("large field") { !model.busy }
        model.moreEntries(revision: model.revision)
        try await a923Until("large value") { !model.busy }
        #expect(model.entries == [first] && !model.canReadMoreEntries && model.entryProgress?.contains("byte limit") == true)
        let previous = model.revision
        model.select("", revision: previous)
        model.readEntries(revision: previous)
        #expect(model.entries.isEmpty && model.detail == nil && model.entryCount == nil && !model.busy)
        #expect(await f.wire.commands.count == 6)
    }
}

import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

private func a4008Entry(_ ms: UInt64, _ sequence: UInt64, fields: [BNRedisStreamField] = [.init()]) -> BNRedisStreamEntry {
    .with {
        $0.id.milliseconds = ms
        $0.id.sequence = sequence
        $0.fields = fields
    }
}

private func a4008Page(_ command: BNCommand, groups: [BNRedisStreamGroup] = [], entries: [BNRedisStreamEntry] = []) -> BNCommandResult.OneOf_Result {
    .redisStreamPage(.with {
        $0.request = command.readRedisStream
        $0.groups = groups
        $0.entries = entries
    })
}

private let newest4008 = (0..<Limits.dataPageRows).map { a4008Entry(.max, UInt64.max - UInt64($0)) }

@MainActor @Test func a4008_newestAndOlderAreExplicitAndKeepUnsignedIDsAndEveryRawFieldInOrder() async throws {
    let f = A3997Fixture(kind: "stream")
    let group = BNRedisStreamGroup.with {
        $0.name = Data([0, 0xff])
        $0.pending = 1
        $0.lastDelivered = .init()
    }
    let old = a4008Entry(0, 1, fields: [.init(), .with { $0.value = group.name }, .init()])
    try await f.visit { model, _ in
        await f.wire.set { command in
            if !command.readRedisStream.hasBefore {
                return a4008Page(command, groups: [group], entries: newest4008)
            }
            return a4008Page(command, entries: [old])
        }
        let first = model.revision
        #expect(!model.streamRead && model.canReadStream && !model.canReadMoreStream && !model.canReadEntries)
        model.readStream(revision: first)
        model.readStream(revision: first)
        try await a923Until("newest entries") { !model.busy }
        try #require(model.streamRead && model.streamGroups == [group] && model.streamEntries == newest4008)
        #expect(model.canReadMoreStream && model.streamProgress?.contains("Live data") == true)
        model.moreStream(revision: first)
        #expect(await f.wire.commands.count == 4)
        model.moreStream(revision: model.revision)
        try await a923Until("one older entry") { !model.busy }
        #expect(model.streamEntries == newest4008 + [old] && model.streamGroups == [group])
        #expect(!model.canReadMoreStream && model.canReadStream)
        let reads = await f.wire.commands.dropFirst(3).map { $0.command.readRedisStream }
        try #require(reads.count == 2)
        #expect(!reads[0].hasBefore && reads[1].before == newest4008.last?.id)
        #expect(reads.allSatisfy { $0.source == model.detail?.request })
        await f.wire.set { a4008Page($0) }
        model.readStream(revision: model.revision)
        #expect(model.streamEntries.isEmpty && model.streamGroups.isEmpty)
        try await a923Until("empty refresh") { !model.busy }
        #expect(model.streamRead && !model.canReadMoreStream && model.error == nil)
        #expect(await f.wire.commands.last?.command.readRedisStream.hasBefore == false)
    }
}

@MainActor @Test func a4008_retryDoesNotSkipACursorAndAnOutOfOrderResponseClearsTheSelection() async throws {
    let f = A3997Fixture(kind: "stream")
    try await f.visit { model, _ in
        await f.wire.set { a4008Page($0, entries: newest4008) }
        model.readStream(revision: model.revision)
        try await a923Until("first full page") { !model.busy }
        await f.wire.set { _ in a35Error(.toolFailed, "untrusted diagnostic") }
        model.moreStream(revision: model.revision)
        try await a923Until("failure") { !model.busy }
        #expect(model.error?.contains("untrusted") == false && model.streamEntries == newest4008)
        try #require(model.canReadMoreStream)
        await f.wire.set { a4008Page($0, entries: newest4008) }
        model.moreStream(revision: model.revision)
        try await a923Until("repeated IDs") { !model.busy }
        let reads = await f.wire.commands.suffix(2).map { $0.command.readRedisStream }
        #expect(reads.count == 2 && reads.first == reads.last)
        #expect(model.error != nil && model.detail == nil && model.streamEntries.isEmpty)
        #expect(!model.streamRead && !model.canReadMoreStream)
    }
}

@MainActor @Test func a4008_retainedFieldAndByteLimitsNeverPartiallyAppendAnOlderPage() async throws {
    let f = A3997Fixture(kind: "stream")
    let half = Data(repeating: 3, count: Limits.dataResultBytes / 2)
    let group = BNRedisStreamGroup.with { $0.name = half; $0.lastDelivered = .init() }
    let large = a4008Entry(0, 1, fields: [.with { $0.value = half }])
    let duplicates = [BNRedisStreamField](repeating: .init(), count: Limits.dataSchemaObjectsMax - Limits.dataPageRows)
    let many = [a4008Entry(.max, .max, fields: duplicates)] + Array(newest4008.dropFirst())
    try await f.visit { model, _ in
        for fields in [false, true] {
            let first = fields ? many : newest4008
            await f.wire.set { command in
                if !command.readRedisStream.hasBefore {
                    return a4008Page(command, groups: fields ? [] : [group], entries: first)
                }
                return a4008Page(command, entries: [a4008Entry(0, 2), fields ? a4008Entry(0, 1) : large])
            }
            model.readStream(revision: model.revision)
            try await a923Until("near the limit") { !model.busy }
            try #require(model.canReadMoreStream && model.streamEntries == first)
            model.moreStream(revision: model.revision)
            try await a923Until("over the limit") { !model.busy }
            #expect(!model.canReadMoreStream && model.streamEntries == first)
            #expect(model.streamProgress?.contains(fields ? "field limit" : "byte limit") == true)
        }
    }
}

@MainActor @Test func a4008_stopAndBackDiscardHeldPagesAndClearAllGroupsBeforeAnotherSelection() async throws {
    let f = A3997Fixture(kind: "stream")
    try await f.visit { model, _ in
        let group = BNRedisStreamGroup.with { $0.lastDelivered = .init(); $0.lag = 0 }
        await f.wire.set { command in
            if command.readRedisStream.hasBefore {
                return a4008Page(command, entries: [a4008Entry(0, 1)])
            }
            return a4008Page(command, groups: [group], entries: newest4008)
        }
        model.readStream(revision: model.revision)
        try await a923Until("groups and rows") { !model.busy }
        try #require(!model.streamGroups.isEmpty && model.canReadMoreStream)
        await f.wire.hold { _ in true }
        model.moreStream(revision: model.revision)
        try await a923Until("held older page") { await f.wire.commands.count == 5 }
        model.stop(revision: model.revision)
        #expect(!model.busy && model.error != nil && model.streamEntries.isEmpty && model.streamGroups.isEmpty)
        #expect(!model.streamRead && model.canReadStream)
        await f.wire.release()
        model.readStream(revision: model.revision)
        try await a923Until("a fresh stream") { !model.busy }
        #expect(model.streamEntries == newest4008 && model.streamGroups == [group] && model.error == nil)
        await f.wire.hold { _ in true }
        model.moreStream(revision: model.revision)
        try await a923Until("held on back") { await f.wire.commands.count == 7 }
        let stale = model.revision
        model.closeDetail(revision: stale)
        await f.wire.release()
        model.moreStream(revision: stale)
        #expect(!model.busy && model.detail == nil && model.streamProgress == nil && model.error == nil)
        #expect(model.keys == [f.key] && model.streamEntries.isEmpty && model.streamGroups.isEmpty)
        #expect(await f.wire.commands.count == 7)
    }
}

@MainActor @Test func a4008_expiredAndReplacedKeysCannotIssueAStreamCommand() async throws {
    let f = A3997Fixture(kind: "stream")
    try await f.visit { model, _ in
        let initial = model.revision
        model.closeDetail(revision: initial)
        await f.wire.set { command in
            .redisKey(.with { $0.request = command.readRedisKey; $0.ttlMs = 0; $0.kind = "stream" })
        }
        model.open(f.key, revision: model.revision)
        try await a923Until("expired key") { !model.busy }
        try #require(model.detail?.ttlMs == 0 && !model.canReadStream)
        model.readStream(revision: initial)
        #expect(model.detail != nil)
        model.readStream(revision: model.revision)
        #expect(!model.busy && model.detail == nil && model.error?.contains("expired") == true)
        model.select("", revision: model.revision)
        #expect(model.error == nil && model.streamEntries.isEmpty)
        #expect(await f.wire.commands.count == 4)
    }
}

@MainActor @Test func a4008_lostOwnerOrConnectionNeverReplaysTheRequestOrReopensTheKey() async throws {
    for reconnect in [false, true] {
        let f = A3997Fixture(kind: "stream")
        let owner = Shared(true)
        try await f.visit(current: { owner.value }) { model, connection in
            let generation = try #require(await connection.chatActionGeneration)
            await f.wire.set { a4008Page($0, entries: newest4008) }
            await f.wire.hold { _ in true }
            model.readStream(revision: model.revision)
            try await a923Until("held stream page") { await f.wire.commands.count == 4 }
            if reconnect {
                await f.wire.cut(1)
                try await a923Until("same host after reconnect") {
                    guard let next = await connection.chatActionGeneration else { return false }
                    return next != generation
                }
            } else {
                owner.change { $0 = false }
            }
            await f.wire.release()
            try await a923Until("retirement") { !model.busy }
            model.readStream(revision: model.revision)
            #expect(model.selected == nil && model.detail == nil && model.streamEntries.isEmpty)
            #expect(!model.canReadStream && model.error != nil)
            #expect(await f.wire.commands.count == 4)
        }
    }
}

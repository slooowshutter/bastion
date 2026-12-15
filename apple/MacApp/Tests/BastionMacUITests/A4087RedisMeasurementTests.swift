import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

private func a4087Reply(_ command: BNCommand, gone: Data? = nil, kind: String = "set") -> BNCommandResult.OneOf_Result? {
    guard case .readRedisMetadata(let request) = command.body else { return nil }
    return .redisMetadata(.with {
        $0.request = request
        $0.rows = request.keys.map { key in
            .with {
                if key == gone {
                    $0.kind = "none"; $0.ttlMs = -2
                } else {
                    $0.kind = kind; $0.ttlMs = -1
                    if key.isEmpty { $0.memoryBytes = 0 }
                }
            }
        }
    })
}

@MainActor @Test func a4087_explicitMeasurementsPreserveWalkOrderAndYieldToLaterKeyReads() async throws {
    let f = A3997Fixture(kind: "string")
    let large = Data(repeating: 1, count: Limits.dataCellMaxBytes + 1)
    let extra = Data([0xfe])
    try await f.visit { model, _ in
        let target = try #require(model.detail?.request.target)
        model.measure(revision: model.revision)
        #expect(model.measureCount == 0 && !model.busy)
        model.closeDetail(revision: model.revision)
        await f.wire.set { command in
            switch command.body {
            case .scanRedis(let scan):
                return .redisBatch(.with {
                    $0.request = scan
                    if scan.cursor == 0 {
                        $0.keys = [Data(), large, f.key, Data()]; $0.nextCursor = 5
                    } else {
                        $0.keys = [f.key, extra]
                    }
                })
            case .readRedisKey(let read):
                return .redisKey(.with {
                    $0.request = read
                    $0.kind = read.key.isEmpty ? "none" : "hash"
                    $0.ttlMs = read.key.isEmpty ? -2 : -1
                })
            case .readRedisServer(let target):
                return .redisServerFacts(.with { $0.target = target; $0.hits = 0 })
            default: return a4087Reply(command, gone: f.key)
            }
        }
        let stale = model.revision
        model.run(revision: stale)
        try await a923Until("a fresh walk") { !model.busy }
        model.measure(revision: stale)
        #expect(model.measureCount == 2 && model.measurements.isEmpty)
        #expect(await f.wire.commands.count == 4)
        model.measure(revision: model.revision)
        #expect(model.busy && model.measureCount == 0)
        model.measure(revision: model.revision)
        try await a923Until("measure binary and empty names") { !model.busy }
        let request = try #require(await f.wire.commands.last?.command.readRedisMetadata)
        #expect(request.target == target && request.keys == [Data(), f.key])
        #expect(model.measureCount == 0 && model.measurements.count == 2)
        #expect(model.measurements[Data()]?.hasMemoryBytes == true && model.measurements[Data()]?.memoryBytes == 0)
        #expect(model.measurements[f.key]?.kind == "none" && model.missingKeys == [f.key])
        model.measure(revision: model.revision)
        model.next(revision: model.revision)
        try await a923Until("one more key") { !model.busy }
        #expect(model.measureCount == 1 && model.measurements.count == 2)
        model.readServer(revision: model.revision)
        try await a923Until("server visit") { !model.busy }
        model.measure(revision: model.revision)
        #expect(model.showingServer && model.measureCount == 0 && model.serverFacts != nil)
        model.closeServer(revision: model.revision)
        #expect(model.measureCount == 1 && model.measurements.count == 2)
        #expect(await f.wire.commands.count == 7)
        model.measure(revision: model.revision)
        try await a923Until("measure only the new key") { !model.busy }
        #expect(await f.wire.commands.last?.command.readRedisMetadata.keys == [extra])
        #expect(model.measurements[extra]?.hasMemoryBytes == false)
        for key in [f.key, Data()] {
            model.open(key, revision: model.revision)
            try await a923Until("a superseding key read") { !model.busy }
            #expect(model.detail?.request.key == key && model.measurements[key] == nil)
            model.closeDetail(revision: model.revision)
        }
        #expect(model.missingKeys == [Data()] && model.measureCount == 2)
        model.measure(revision: model.revision)
        try await a923Until("a new measurement for the superseded keys") { !model.busy }
        #expect(model.missingKeys == [f.key] && model.measurements.count == 3)
        #expect(await f.wire.commands.last?.command.readRedisMetadata.keys == [Data(), f.key])
        model.setPattern("new", revision: model.revision)
        #expect(model.measurements.isEmpty && model.missingKeys.isEmpty && model.measureCount == 0)
    }
}

@MainActor @Test func a4087_arbitraryRawNamesFitTheExactWireBudgetAcrossScanPages() async throws {
    let f = A3997Fixture(kind: "string")
    let count = Limits.dataResultBytes / Limits.dataCellMaxBytes
    let names = (0..<count).map { index -> Data in
        var name = Data(String(index).utf8)
        name.append(Data(repeating: 0xff, count: Limits.dataCellMaxBytes - name.count))
        return name
    }
    try await f.visit { model, _ in
        model.closeDetail(revision: model.revision)
        await f.wire.set { command in
            guard case .scanRedis(let scan) = command.body else { return a4087Reply(command) }
            return .redisBatch(.with {
                $0.request = scan
                if scan.cursor == 0 {
                    $0.keys = Array(names.prefix(count / 2)); $0.nextCursor = 1
                } else {
                    $0.keys = Array(names.dropFirst(count / 2))
                }
            })
        }
        model.run(revision: model.revision)
        try await a923Until("first wide names") { !model.busy }
        model.next(revision: model.revision)
        try await a923Until("second wide names") { !model.busy }
        try #require(model.keys == names && model.measureCount > 0 && model.measureCount < count)
        let planned = model.measureCount
        await f.wire.hold { _ in true }
        model.measure(revision: model.revision)
        try await a923Until("bounded request") { await f.wire.commands.count == 6 }
        var request = try #require(await f.wire.commands.last?.command.readRedisMetadata)
        #expect(request.keys == Array(names.prefix(planned)))
        #expect(try request.serializedData().count <= Limits.dataResultBytes)
        request.keys.append(names[planned])
        #expect(try request.serializedData().count > Limits.dataResultBytes)
        model.stop(revision: model.revision)
        await f.wire.release()
        #expect(model.keys == names && model.measurements.isEmpty && model.measureCount == planned)
    }
}

@MainActor @Test func a4087_pageBoundAndRetainedByteLimitNeverCommitPartOfABatch() async throws {
    let f = A3997Fixture(kind: "string")
    let keys = (0..<(Limits.dataPageRows * 2)).map { Data(String($0).utf8) }
    let kind = String(repeating: "x", count: Limits.dataCellMaxBytes / 2)
    try await f.visit { model, _ in
        model.closeDetail(revision: model.revision)
        await f.wire.set { command in
            guard case .scanRedis(let scan) = command.body else { return a4087Reply(command, kind: kind) }
            return .redisBatch(.with { $0.request = scan; $0.keys = keys })
        }
        model.run(revision: model.revision)
        try await a923Until("two batches of names") { !model.busy }
        #expect(model.measureCount == Limits.dataPageRows)
        model.measure(revision: model.revision)
        try await a923Until("first measurement batch") { !model.busy }
        let first = model.measurements
        try #require(first.count == Limits.dataPageRows && model.measureCount == Limits.dataPageRows)
        #expect(await f.wire.commands.last?.command.readRedisMetadata.keys == Array(keys.prefix(Limits.dataPageRows)))
        model.measure(revision: model.revision)
        try await a923Until("full measurement budget") { !model.busy }
        #expect(await f.wire.commands.last?.command.readRedisMetadata.keys == Array(keys.dropFirst(Limits.dataPageRows)))
        #expect(model.measurements == first && model.measureCount == 0 && model.keys == keys)
        #expect(model.progress?.contains("retained data limit") == true)
        model.measure(revision: model.revision)
        #expect(await f.wire.commands.count == 6)
        model.run(revision: model.revision)
        try await a923Until("fresh measurement budget") { !model.busy }
        #expect(model.measurements.isEmpty && model.measureCount == Limits.dataPageRows)
    }
}

@MainActor @Test func a4087_stopAndRetryPreserveEarlierFactsButSourceChangesInvalidatePendingReads() async throws {
    let f = A3997Fixture(kind: "string")
    try await f.visit { model, _ in
        model.closeDetail(revision: model.revision)
        await f.wire.set { command in
            guard case .scanRedis(let scan) = command.body else { return a4087Reply(command, gone: f.key) }
            return .redisBatch(.with {
                $0.request = scan
                if scan.cursor == 0 { $0.keys = [f.key]; $0.nextCursor = 3 }
                else { $0.keys = [Data()]; $0.nextCursor = 5 }
            })
        }
        model.run(revision: model.revision)
        try await a923Until("first key") { !model.busy }
        model.measure(revision: model.revision)
        try await a923Until("one measured key") { !model.busy }
        model.next(revision: model.revision)
        try await a923Until("next key") { !model.busy }
        let first = model.measurements
        try #require(first.count == 1 && model.measureCount == 1)
        await f.wire.hold { _ in true }
        model.measure(revision: model.revision)
        try await a923Until("delayed measurement") { await f.wire.commands.count == 7 }
        let old = model.revision
        model.stop(revision: old)
        await f.wire.release()
        model.measure(revision: old)
        #expect(!model.busy && model.error != nil && model.measurements == first)
        #expect(model.measureCount == 1 && model.canNext && model.missingKeys == [f.key])
        await f.wire.set { _ in a35Error(.toolFailed, "untrusted diagnostic") }
        model.measure(revision: model.revision)
        try await a923Until("fixed refusal") { !model.busy }
        #expect(model.error?.contains("untrusted") == false && model.measurements == first)
        #expect(model.measureCount == 1 && model.canNext)
        await f.wire.set { a4087Reply($0) }
        await f.wire.hold { _ in true }
        model.measure(revision: model.revision)
        try await a923Until("manual retry") { await f.wire.commands.count == 9 }
        model.select("", revision: model.revision)
        await f.wire.release()
        #expect(model.selected == nil && model.keys.isEmpty && model.measurements.isEmpty)
        #expect(!model.busy && model.missingKeys.isEmpty && model.measureCount == 0)
    }
}

@MainActor @Test func a4087_changedOwnerOrConnectionNeverAcceptsLateMeasurements() async throws {
    for reconnect in [false, true] {
        let f = A3997Fixture(kind: "string")
        let current = Shared(true)
        try await f.visit(current: { current.value }) { model, connection in
            let generation = await connection.chatActionGeneration
            model.closeDetail(revision: model.revision)
            await f.wire.set { a4087Reply($0) }
            await f.wire.hold { _ in true }
            model.measure(revision: model.revision)
            try await a923Until("held at the original host") { await f.wire.commands.count == 4 }
            if reconnect {
                await f.wire.cut(1)
                try await a923Until("connection changed") { await connection.chatActionGeneration != generation }
            } else {
                current.change { $0 = false }
            }
            await f.wire.release()
            try await a923Until("discarded reply") { !model.busy }
            #expect(model.measurements.isEmpty && model.keys.isEmpty && model.selected == nil)
            #expect(model.measureCount == 0 && model.error != nil)
            #expect(await f.wire.commands.count == 4)
        }
    }
}

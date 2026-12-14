import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4018_onlyExactNamesAreCopyableAndCountsRequireCompleteData() {
    for name in ["photos:featured", "café:été", "日志:二"] {
        let bytes = Data(name.utf8)
        #expect(RedisKeyDetail.copyableName(bytes).map { Data($0.utf8) } == bytes)
    }
    for bytes in [Data(), Data([255]), Data("a\nb".utf8), Data("a:b\u{202e}".utf8), Data("account:password".utf8)] {
        #expect(RedisKeyDetail.copyableName(bytes) == nil)
    }
    var key = BNRedisKey.with { $0.kind = "hash"; $0.ttlMs = 241_000 }
    #expect(key.sizeLabel(count: 14) == "14 fields")
    #expect(key.sizeLabel(count: 1) == "1 field")
    key.kind = "string"
    key.value = Data([255])
    #expect(key.sizeLabel(count: nil) == "1 byte")
    key.cut = true
    #expect(key.sizeLabel(count: nil) == nil)
    let date = Date()
    let view = RedisKeyDetail(key: key, readAt: date)
    #expect(view.lifetime(at: date) == "About 4 min 01 s left")
    #expect(view.lifetime(at: date.addingTimeInterval(242)).contains("estimate passed"))
    #expect(!view.missing)
}

@MainActor @Test func a4018_nameAndMissingHistoryAreScopedToOneWalkAndServerVisit() async throws {
    let f = A3997Fixture(kind: "string")
    let name = Data("photos:featured".utf8)
    try await f.visit { model, connection in
        let first = try #require(model.detail)
        let rejected = await model.copyName(first, revision: model.revision) { _ in
            Issue.record("A binary key reached the pasteboard")
            return false
        }
        #expect(rejected.contains("Can’t copy"))
        model.closeDetail(revision: model.revision)
        await f.wire.set { command in
            switch command.body {
            case .scanRedis(let request):
                .redisBatch(.with {
                    $0.request = request; $0.keys = [name, f.key, name]
                    $0.nextCursor = request.cursor == 0 ? 2 : 0
                })
            case .readRedisKey(let request):
                .redisKey(.with { $0.request = request; $0.kind = "none"; $0.ttlMs = -2 })
            default: nil
            }
        }
        model.run(revision: model.revision)
        try await a923Until("walk") { !model.busy }
        let seen = try #require(model.firstSeen[name])
        #expect(model.keys == [name, f.key])
        model.next(revision: model.revision)
        try await a923Until("second batch") { !model.busy }
        #expect(model.firstSeen[name] == seen)
        model.open(name, revision: model.revision)
        try await a923Until("confirmed missing") { !model.busy }
        #expect(model.missingKeys == [name])
        let missing = try #require(model.detail)
        let read = try #require(model.detailReadAt)
        let revision = model.revision
        let view = NSHostingView(rootView: RedisKeyDetail(key: missing, readAt: read, browser: model, copyText: { _ in
            Issue.record("Rendering should never write to the clipboard")
            return false
        }))
        let size = NSSize(width: 320, height: 420)
        let window = host(view, size: size)
        defer { window.close() }
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4018-missing.png")
        model.closeDetail(revision: model.revision)
        #expect(model.missingKeys.contains(name))
        await f.wire.set { command in
            .redisKey(.with { $0.request = command.readRedisKey; $0.kind = "string"; $0.ttlMs = -1; $0.value = Data([65]) })
        }
        model.open(name, revision: model.revision)
        try await a923Until("key returned") { !model.busy }
        #expect(model.missingKeys.isEmpty)
        let found = try #require(model.detail)
        let current = model.revision
        var copies: [Data] = []
        func write(_ text: String) -> Bool { copies.append(Data(text.utf8)); return true }
        _ = await model.copyName(missing, revision: revision, write: write)
        #expect(copies.isEmpty)
        let cancelled = Task { @MainActor in
            await model.copyName(found, revision: current, write: write)
        }
        cancelled.cancel()
        _ = await cancelled.value
        #expect(copies.isEmpty)
        let copied = await model.copyName(found, revision: current, write: write)
        #expect(copied == "Name copied." && copies == [name])
        let failure = await model.copyName(found, revision: current) { _ in false }
        #expect(failure.contains("Couldn’t write"))
        let generation = await connection.chatActionGeneration
        await f.wire.cut(1)
        try await a923Until("a new visit") { await connection.chatActionGeneration != generation }
        _ = await model.copyName(found, revision: current, write: write)
        model.close()
        _ = await model.copyName(found, revision: current, write: write)
        #expect(copies == [name])
        #expect(model.firstSeen.isEmpty && model.missingKeys.isEmpty)
        #expect(await f.wire.commands.count == 7)
    }
}

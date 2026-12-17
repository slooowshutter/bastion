import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4591_mountedActionReplacesTheObservationIncludingExpiredAndMissingKeys() async throws {
    try await withCollection98("hash") { scene in
        let model = scene.model
        let original = try #require(model.detail?.request)
        let seen = model.firstSeen[original.key]
        @MainActor func button() -> AnyObject? {
            scene.view.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [scene.view]
            var seen = Set<ObjectIdentifier>()
            while let item = pending.popLast() {
                guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
                if item.accessibilityIdentifier?() == "data.redis.readAgain" { return item }
                pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        @MainActor func press() async throws {
            try await a923Until("read key again") { button()?.isAccessibilityEnabled?() == true }
            try #require(button()?.accessibilityPerformPress?() == true)
        }
        #expect(await scene.wire.commands.count == 3)
        try await scene.press("read")
        try await a923Until("first collection page") { !model.busy && model.entries.count == 1 }
        let lifetime = Shared<Int64>(0)
        await scene.wire.set { command in
            guard case .readRedisKey(let request) = command.body else { return nil }
            let ttl = lifetime.value
            return .redisKey(.with {
                $0.request = request
                $0.ttlMs = ttl
                $0.kind = ttl == -2 ? "none" : "string"
                if ttl != -2 { $0.value = Data([23]) }
            })
        }
        await scene.wire.hold { _ in true }
        try await press()
        try await a923Until("fresh read") { await scene.wire.commands.count == 5 }
        #expect(model.detail == nil && model.entries.isEmpty && model.entryCount == nil && model.busy)
        await scene.wire.release()
        try await a923Until("expiry estimate passed") { !model.busy && model.detail?.ttlMs == 0 }
        #expect(model.missingKeys.isEmpty)
        lifetime.value = -2
        try await press()
        try await a923Until("reported missing") { !model.busy && model.detail?.kind == "none" }
        #expect(model.missingKeys == [original.key] && model.detail?.hasValue == false)
        lifetime.value = -1
        try await press()
        try await a923Until("recreated key") { !model.busy && model.detail?.ttlMs == -1 }
        #expect(model.firstSeen[original.key] == seen && model.missingKeys.isEmpty && model.detail?.value == Data([23]))
        let commands = await scene.wire.commands
        #expect(commands.count == 7)
        #expect(commands.suffix(3).map { $0.command.readRedisKey } == [original, original, original])
    }
}

@MainActor @Test func a4591_identicalNewReadCannotReviveAnOldButtonOrAttachment() async throws {
    let fixture = A3997Fixture(kind: "string")
    let name = Data("photos:featured".utf8)
    try await fixture.visit { model, link in
        model.closeDetail(revision: model.revision)
        await fixture.wire.set { command in
            switch command.body {
            case .scanRedis(let request):
                .redisBatch(.with { $0.request = request; $0.keys = [name] })
            case .readRedisKey(let request):
                .redisKey(.with { $0.request = request; $0.kind = "string"; $0.ttlMs = -1; $0.value = Data([42]) })
            default: nil
            }
        }
        model.run(revision: model.revision)
        try await a923Until("new walk") { !model.busy && model.keys == [name] }
        model.open(name, revision: model.revision)
        try await a923Until("first receipt") { !model.busy }
        let key = try #require(model.detail)
        let source = try #require(model.selected)
        let checked = try #require(model.detailReadAt)
        let original = RedisKeyDetail.ReadAgain(browser: model, request: key.request, readAt: checked)
        let before = model.revision
        let label = try DataAgentFile(redis: key, count: nil, source: source)
        let workspace = fixture.space.workspaceID
        #expect(label.text == "photos:featured: string, 1 byte")
        #expect(model.keyUpload(before, workspaceID: workspace, connection: link) != nil)
        var mismatch = key.request
        mismatch.target.sourceID = BastionID.make()
        RedisKeyDetail.ReadAgain(browser: model, request: mismatch, readAt: checked).read(revision: before)
        #expect(!model.busy && model.revision == before)
        await fixture.wire.hold { _ in true }
        original.read(revision: before)
        original.read(revision: before)
        try await a923Until("one explicit reread") { await fixture.wire.commands.count == 6 }
        #expect(model.detail == nil && model.keyUpload(before, workspaceID: workspace, connection: link) == nil)
        await fixture.wire.release()
        try await a923Until("identical bytes from another observation") { !model.busy && model.detail == key }
        #expect(model.keyUpload(before, workspaceID: workspace, connection: link) == nil)
        #expect(model.keyUpload(model.revision, workspaceID: workspace, connection: link) != nil)
        original.read(revision: before)
        original.read(revision: model.revision)
        #expect(!model.busy && model.detail == key)
        #expect(await fixture.wire.commands.count == 6)
    }
}

@MainActor @Test func a4591_coveredOrReplacedVisitCannotRead() async throws {
    let fixture = A3997Fixture(kind: "string")
    let visible = Shared(true)
    try await fixture.visit(current: { visible.value }) { model, _ in
        let key = try #require(model.detail)
        let checked = try #require(model.detailReadAt)
        let action = RedisKeyDetail.ReadAgain(browser: model, request: key.request, readAt: checked)
        visible.value = false
        action.read(revision: model.revision)
        #expect(!model.busy && model.detail == nil && model.keys.isEmpty)
        #expect(await fixture.wire.commands.count == 3)
    }
}

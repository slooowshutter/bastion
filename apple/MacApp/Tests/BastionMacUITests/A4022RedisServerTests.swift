import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4022Reply(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
    guard case .readRedisServer(let target) = command.body else { return nil }
    return .redisServerFacts(.with {
        $0.target = target; $0.redisVersion = "7.4.1"; $0.usedBytes = 1_024; $0.limitBytes = 0
        $0.hits = 5; $0.misses = 3; $0.connectedClients = 2
    })
}

@MainActor @Test func a4022_serverButtonReadsOnceAndRestoresTheKeys() async throws {
    let f = A3997Fixture(kind: "string")
    try await f.visit { model, _ in
        let key = try #require(model.detail)
        model.readServer(revision: model.revision)
        #expect(!model.showingServer && model.detail == key)
        model.closeDetail(revision: model.revision)
        await f.wire.set(answer: a4022Reply)
        let app: NSObject = NSApplication.shared
        let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = app.perform(set, with: NSNumber(value: true), with: field)
        defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
        let view = NSHostingView(rootView: RedisBrowserView(model: model) { Issue.record("Closed the browser") })
        let size = NSSize(width: 440, height: 760)
        let window = host(view, size: size)
        defer { window.close() }

        @MainActor func node(_ id: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [view]
            var seen = Set<ObjectIdentifier>()
            while let element = stack.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                if element.accessibilityIdentifier?() == id { return element }
                stack += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        try await a35Until("the explicit server action") { node("data.redis.server") != nil }
        #expect(await f.wire.commands.count == 3)
        let beforeServer = model.revision
        #expect(node("data.redis.server")?.accessibilityPerformPress?() == true)
        try await a35Until("server facts") { !model.busy && model.serverFacts != nil && node("data.redis.server.back") != nil }
        model.readServer(revision: beforeServer)
        model.run(revision: model.revision)
        model.open(f.key, revision: model.revision)
        #expect(await f.wire.commands.count == 4)
        #expect(model.serverFacts?.target == key.request.target && model.serverReadAt != nil)
        #expect(!model.canRun && !model.canOpen(f.key))
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4022-server.png")
        #expect(node("data.redis.server.back")?.accessibilityPerformPress?() == true)
        try await a35Until("back to keys") { !model.showingServer && node("data.redis.server") != nil }
        #expect(model.serverFacts == nil && model.serverReadAt == nil && model.keys == [f.key])
        #expect(model.canOpen(f.key))
        #expect(await f.wire.commands.count == 4)
    }
}

@MainActor @Test func a4022_emptyWalkRefreshAndStopNeverReplayOrDiscardTheSelection() async throws {
    let f = A3997Fixture(kind: "string")
    try await f.visit { model, _ in
        model.closeDetail(revision: model.revision)
        model.setPattern("missing", revision: model.revision)
        await f.wire.set { command in
            .redisBatch(.with { $0.request = command.scanRedis; $0.nextCursor = 3 })
        }
        model.run(revision: model.revision)
        try await a923Until("sparse scan") { !model.busy }
        #expect(model.keys.isEmpty && model.canNext)
        await f.wire.set { _ in a35Error(.toolFailed, "untrusted diagnostic") }
        model.readServer(revision: model.revision)
        try await a923Until("server refusal") { !model.busy }
        #expect(model.showingServer && model.serverFacts == nil && model.serverReadAt == nil)
        #expect(model.error?.contains("untrusted") == false)
        await f.wire.set(answer: a4022Reply)
        model.readServer(revision: model.revision)
        try await a923Until("manual retry") { !model.busy }
        #expect(model.error == nil && model.serverFacts?.hasLimitBytes == true)
        await f.wire.hold { _ in true }
        model.readServer(revision: model.revision)
        try await a923Until("refresh") { await f.wire.commands.count == 7 }
        #expect(model.serverFacts == nil && model.serverReadAt == nil)
        let busy = model.revision
        model.readServer(revision: busy)
        model.stop(revision: busy)
        await f.wire.release()
        #expect(!model.busy && model.error != nil && model.serverFacts == nil)
        model.closeServer(revision: model.revision)
        #expect(model.canNext && model.keys.isEmpty && model.pattern == "missing")
        #expect(!model.showingServer && model.error == nil && model.selected?.sourceID == f.source)
        await f.wire.hold { _ in true }
        model.readServer(revision: model.revision)
        try await a923Until("next server visit") { await f.wire.commands.count == 8 }
        model.closeServer(revision: model.revision)
        await f.wire.release()
        model.readServer(revision: model.revision)
        try await a923Until("fresh read only") { !model.busy }
        #expect(model.serverFacts != nil && model.showingServer)
        model.select("", revision: model.revision)
        #expect(model.serverFacts == nil && model.selected == nil && !model.showingServer)
        #expect(await f.wire.commands.count == 9)
    }
}

@MainActor @Test func a4022_reconnectRetiresTheServerReadWithoutContactingTheNewMac() async throws {
    let f = A3997Fixture(kind: "string")
    try await f.visit { model, connection in
        let generation = await connection.chatActionGeneration
        model.closeDetail(revision: model.revision)
        await f.wire.set(answer: a4022Reply)
        await f.wire.hold { _ in true }
        model.readServer(revision: model.revision)
        try await a923Until("delayed reply") { await f.wire.commands.count == 4 }
        await f.wire.cut(1)
        try await a923Until("changed connection") {
            let next = await connection.chatActionGeneration
            return generation != next && !model.busy
        }
        await f.wire.release()
        #expect(model.selected == nil && model.serverFacts == nil && model.error != nil)
        #expect(await f.wire.commands.count == 4)
    }
}

import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a4613Load(_ fixture: A3997Fixture, _ model: RedisBrowserModel) async throws {
    func source(_ key: String, _ db: UInt32, path: String = ".env.local", host: String = "localhost",
                tls: Bool = false, otherPort: Bool = false) -> BNRedisSource {
        .with {
            $0.sourceID = BastionID.make()
            $0.source.path = path
            $0.source.key = key
            $0.tag = path.contains("prod") ? .production : .local
            $0.host = host
            $0.port = UInt32(Limits.redisDefaultPort) + (otherPort ? 1 : 0)
            $0.tls = tls
            $0.database = db
        }
    }
    let current = source("ORIGINAL", 0)
    let catalog = [
        source("UNCLEAR", 2, path: ".env.e\u{301}"),
        current, source("CACHE", 2), source("OTHER_DB", 3), source("OTHER_TLS", 2, tls: true),
        source("OTHER_HOST", 2, host: "127.0.0.1"), source("OTHER_PORT", 2, otherPort: true),
        source("LIVE", 2, path: ".env.production"), source("UNCLEAR", 2, path: ".env.é")
    ]
    await fixture.wire.set { command in
        switch command.body {
        case .listRedisSources(let request):
            return .redisSources(.with {
                $0.workspaceID = request.workspaceID
                $0.workspaceCreatedMs = request.workspaceCreatedMs
                $0.sources = catalog
            })
        case .scanRedis(let scan):
            return .redisBatch(.with {
                $0.request = scan
                $0.keys = [Data((scan.target.sourceID == current.sourceID ? "jobs:first" : "next").utf8)]
            })
        case .readRedisServer(let target):
            return .redisServerFacts(.with {
                $0.target = target
                $0.databases = [.with { $0.database = 2 }, .with { $0.database = UInt64.max }]
            })
        default: return nil
        }
    }
    model.discover(revision: model.revision)
    try await a923Until("Redis source discovery") { !model.busy }
    try #require(model.sources == catalog)
    model.select(current.sourceID, revision: model.revision)
    model.setPattern("jobs", revision: model.revision)
    model.run(revision: model.revision)
    try await a923Until("initial scan") { !model.busy }
    try #require(model.keys == [Data("jobs:first".utf8)])
}

@MainActor @Test func a4613_serverOffersEachReportedAliasAndOnlyRunReadsTheNewDatabase() async throws {
    let fixture = A3997Fixture(kind: "string")
    try await fixture.visit { model, _ in
        try await a4613Load(fixture, model)
        let app: NSObject = NSApplication.shared
        let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = app.perform(set, with: NSNumber(value: true), with: field)
        defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
        let view = NSHostingView(rootView: RedisBrowserView(model: model) { Issue.record("Unexpected exit") }.buttonStyle(.plain))
        let window = host(view, size: NSSize(width: 440, height: 1200))
        defer { window.close() }

        @MainActor func node(_ suffix: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [view]
            var seen = Set<ObjectIdentifier>()
            while let item = pending.popLast() {
                guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
                if item.accessibilityIdentifier?() == "data.redis." + suffix { return item }
                pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        @MainActor func press(_ suffix: String) async throws {
            try await a35Until(suffix) { node(suffix)?.isAccessibilityEnabled?() == true }
            try #require(node(suffix)?.accessibilityPerformPress?() == true)
        }

        try await press("folder")
        try await a35Until("nested keys") { node("up") != nil }
        try await press("server")
        try await a35Until("reported sources") { model.serverFacts != nil && node("server.origin") != nil }
        #expect(model.serverSources.map(\.source.key) == ["CACHE", "LIVE"])
        let local = try #require(model.serverSources.first)
        let live = try #require(model.serverSources.last)
        let production = "server.switch." + live.sourceID
        try await a35Until("both choices") { node(production) != nil && node("server.switch." + local.sourceID) != nil }
        #expect(node(production)?.accessibilityLabel?() == "Switch source to db2, Production, .env.production · LIVE")
        #expect(node("server.switch." + local.sourceID)?.accessibilityLabel?() == "Switch source to db2, Local, .env.local · CACHE")
        try await press("server.back")
        try await a35Until("Back preserves folder") { node("up") != nil && node("key") != nil }
        #expect(model.pattern == "jobs" && model.serverSources.isEmpty)
        try await press("server")
        try await press(production)
        try await a35Until("production source ready") { model.selected == live && node("run") != nil }
        #expect(!model.showingServer && model.serverReadAt == nil && model.serverFacts == nil)
        #expect(model.keys.isEmpty && model.pattern.isEmpty && model.detail == nil && model.canRun)
        #expect(await fixture.wire.commands.count == 7)
        model.run(revision: model.revision)
        try await a35Until("new walk starts at root") { node("key") != nil && !model.busy }
        #expect(node("up") == nil && model.keys == [Data("next".utf8)])
        let sent = await fixture.wire.commands
        #expect(sent.count == 8 && sent.last?.command.scanRedis.target.sourceID == live.sourceID)
    }
}

@MainActor @Test func a4613_refreshReplacementAndDisconnectRetireDisplayedChoices() async throws {
    let fixture = A3997Fixture(kind: "string")
    try await fixture.visit { model, connection in
        try await a4613Load(fixture, model)
        let original = model.selected
        model.readServer(revision: model.revision)
        try await a923Until("first report") { !model.busy }
        let first = model.revision
        let other = try #require(model.serverSources.first)
        model.readServer(revision: first)
        try await a923Until("identical new report") { !model.busy }
        let fresh = model.revision
        await model.selectServerSource(other, revision: first)
        for source in model.sources where !model.serverSources.contains(source) {
            await model.selectServerSource(source, revision: fresh)
        }
        var changed = other
        changed.source.key = "REPLACED"
        await model.selectServerSource(changed, revision: fresh)
        #expect(model.selected == original && model.revision == fresh && model.showingServer)
        #expect(model.keys == [Data("jobs:first".utf8)])
        let generation = await connection.chatActionGeneration
        await fixture.wire.cut(1)
        try await a923Until("connection changed") { await connection.chatActionGeneration != generation }
        await model.selectServerSource(other, revision: fresh)
        #expect(model.selected == nil && model.serverFacts == nil && model.error != nil)
        #expect(await fixture.wire.commands.count == 7)
    }
}

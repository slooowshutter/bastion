import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a4443Mount(_ view: some View, check: @MainActor (NSView) async throws -> Void) async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
    let root = NSHostingView(rootView: view)
    let window = host(root, size: NSSize(width: 480, height: 520))
    defer { window.close() }
    try await check(root)
    #expect(!window.isVisible && window.attachedSheet == nil)
}

@MainActor private func a4443Check(_ root: NSView, _ button: String, blocked: Bool) async throws {
    @MainActor func node(_ id: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var queue: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        var index = 0
        while index < queue.count {
            let item = queue[index]
            index += 1
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == id { return item }
            queue += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    try await a923Until("Production warning and attachment eligibility for \(button)") {
        node(button)?.isAccessibilityEnabled?() == !blocked && (node("data.agent.production") != nil) == blocked
    }
    if blocked {
        let warning = try #require(node("data.agent.production"))
        let read: (() -> Any?)? = warning.accessibilityValue
        let value = read?()
        let words = [warning.accessibilityLabel?(), value as? String, (value as? NSAttributedString)?.string]
        #expect(words.contains(DataAgentError.production.rawValue))
        #expect(DataAgentError.production.rawValue.contains("personal information"))
        #expect(DataAgentError.production.rawValue.contains("can’t send"))
    }
    #expect(node("data.agent.confirm") == nil)
}

@MainActor @Test func a4443_sqlChecksAllOriginsAgainWhenTheSameConnectionChangesAndKeepsExportAvailable() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let result = try #require(model.rows)
    model.selectCell(row: 0, column: 0)
    model.attachmentChat = { Issue.record("Unexpected chat lookup"); return nil }
    spy.bodies.removeAll()
    var tagged = DataSample.local
    tagged.tag = .production
    var alias = DataSample.local
    alias.sources.append(.with { $0.key = "PrOd_ALIAS" })
    var path = DataSample.local
    path.sources.append(.with { $0.path = ".env.PrOdUcTiOn" })
    try await a4443Mount(DataAgentBar(model: model, result: result)) { root in
        try await a4443Check(root, "data.agent.preview", blocked: false)
        for source in [tagged, alias, path] {
            model.connections = [source]
            try await a4443Check(root, "data.agent.preview", blocked: true)
            #expect((find(root, "data.export") as? DataExportButton)?.isEnabled == true)
            await #expect(throws: DataAgentError.production) { _ = try await DataAgentProposal.prepare(model) }
            model.connections = [DataSample.local]
            try await a4443Check(root, "data.agent.preview", blocked: false)
        }
        #expect(model.selectedRows == IndexSet(integer: 0) && model.rows == result)
        #expect(spy.bodies.isEmpty)
    }
}

@MainActor @Test func a4443_redisFollowsItsOwnKeySourceWithoutUploadingOrLookingUpTheChat() async throws {
    let fixture = A3997Fixture(kind: "string")
    try await fixture.visit { browser, _ in
        let spy = DataRequests()
        let model = spy.model
        model.connections = [DataSample.production]
        model.selectedID = DataSample.production.connectionID
        model.attachmentChat = { Issue.record("Unexpected chat lookup"); return nil }
        try await a4443Mount(RedisBrowserView(model: browser, data: model, close: {})) { root in
            try await a4443Check(root, "data.redis.attach", blocked: false)
            let local = try #require(browser.selected)
            let source = BNRedisSource.with {
                $0 = local
                $0.sourceID = BastionID.make()
                $0.tag = .production
                $0.source.key = "CACHE_PROD"
            }
            let key = Data("photos:new".utf8)
            await fixture.wire.set { command in
                switch command.body {
                case .listRedisSources(let request):
                    return .redisSources(.with {
                        $0.workspaceID = request.workspaceID
                        $0.workspaceCreatedMs = request.workspaceCreatedMs
                        $0.sources = [source]
                    })
                case .scanRedis(let scan):
                    return .redisBatch(.with { $0.request = scan; $0.keys = [key] })
                case .readRedisKey(let read):
                    return .redisKey(.with { $0.request = read; $0.kind = "string"; $0.ttlMs = -1; $0.value = Data() })
                default: return nil
                }
            }
            let before = await fixture.wire.commands.count
            browser.discover(revision: browser.revision)
            try await a923Until("Redis rediscovery") { !browser.busy }
            browser.select(source.sourceID, revision: browser.revision)
            browser.run(revision: browser.revision)
            try await a923Until("Redis scan") { !browser.busy }
            browser.open(key, revision: browser.revision)
            try await a923Until("Production key") { browser.detail != nil }
            try await a4443Check(root, "data.redis.attach", blocked: true)
            await #expect(throws: DataAgentError.production) {
                _ = try await DataAgentProposal.prepare(model, redis: browser, revision: browser.revision)
            }
            #expect(await fixture.wire.commands.count == before + 3)
            #expect(spy.bodies.isEmpty)
        }
    }
}

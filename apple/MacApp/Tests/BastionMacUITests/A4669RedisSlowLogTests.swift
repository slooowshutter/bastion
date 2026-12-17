import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4669Reply(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
    switch command.body {
    case .readRedisServer(let target):
        return .redisServerFacts(.with { $0.target = target; $0.hits = 0 })
    case .readRedisSlowLog(let target):
        return .redisSlowLog(.with {
            $0.target = target
            $0.entries = [
                .with { $0.id = 7; $0.unixSeconds = 1_793_500_000; $0.durationUs = 123 },
                .with { $0.id = 1; $0.unixSeconds = UInt64(Int64.max); $0.durationUs = 1 },
                BNRedisSlowEntry()
            ]
        })
    default:
        return nil
    }
}

@MainActor private func a4669Server(_ model: RedisBrowserModel, _ fixture: A3997Fixture) async throws {
    model.closeDetail(revision: model.revision)
    await fixture.wire.set(answer: a4669Reply)
    model.readServer(revision: model.revision)
    try await a923Until("verified INFO response") { !model.busy && model.serverFacts != nil }
    try #require(await fixture.wire.commands.count == 4)
}

@MainActor @Test(arguments: [340, 920])
func a4669_serverOnlyReadsTheLogOnRequestAndExpandsTimingsLocally(_ width: Int) async throws {
    let fixture = A3997Fixture(kind: "string")
    try await fixture.visit { model, _ in
        let target = try #require(model.detail?.request.target)
        model.closeDetail(revision: model.revision)
        model.readSlowLog(revision: model.revision)
        #expect(model.slowLog == nil && !model.busy)
        await fixture.wire.set(answer: a4669Reply)
        let app: NSObject = NSApplication.shared
        let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = app.perform(set, with: NSNumber(value: true), with: field)
        defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
        let view = NSHostingView(rootView: RedisBrowserView(model: model) { Issue.record("Unexpected exit") }.buttonStyle(.plain))
        let size = NSSize(width: CGFloat(width), height: 980)
        let window = host(view, size: size)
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

        @MainActor func press(_ id: String) async throws {
            try await a923Until("enabled \(id)") { node(id)?.isAccessibilityEnabled?() == true }
            try #require(node(id)?.accessibilityPerformPress?() == true)
        }

        try await press("server")
        try await a923Until("explicit slow log button") { node("slow.read") != nil }
        let first = try #require(model.serverReadAt)
        #expect(node("slow.row.7") == nil)
        #expect(await fixture.wire.commands.count == 4)
        try await press("slow.read")
        try await a923Until("timings") { node("slow.row.0") != nil }
        let sent = await fixture.wire.commands
        #expect(sent.count == 5 && sent.last?.command.readRedisSlowLog == target)
        #expect(node("slow.row.0")?.accessibilityLabel?()?.contains("0 microseconds") == true)
        #expect(node("slow.row.1")?.accessibilityLabel?()?.contains("\(Int64.max) Unix seconds") == true)
        #expect(node("slow.row.7")?.accessibilityLabel?()?.contains("123 microseconds") == true)
        #expect(node("slow.detail.7") == nil && node("slow.privacy") != nil)
        try await press("slow.row.7")
        try await a923Until("entry details") { node("slow.detail.7") != nil }
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4669-slow-\(width).png")
        try await press("slow.row.0")
        try await a923Until("one entry at a time") { node("slow.detail.0") != nil && node("slow.detail.7") == nil }
        try await press("slow.row.0")
        try await a923Until("collapse timing") { node("slow.detail.0") == nil }
        try await press("slow.back")
        try await a923Until("unchanged server facts") { model.slowLog == nil && node("server.status") != nil }
        #expect(model.serverReadAt == first && model.serverFacts?.hasHits == true)
        #expect(await fixture.wire.commands.count == 5)

        await fixture.wire.set { command in .redisSlowLog(.with { $0.target = command.readRedisSlowLog }) }
        try await press("slow.read")
        try await a923Until("empty log") { node("slow.empty") != nil }
        #expect(node("slow.limit") == nil && node("slow.row.0") == nil)
        await fixture.wire.set { command in
            .redisSlowLog(.with { result in
                result.target = command.readRedisSlowLog
                result.entries = (0..<Limits.dataPageRows).reversed().map { index in
                    .with { $0.id = UInt64(index) }
                }
            })
        }
        try await press("slow.refresh")
        try await a923Until("full page of zero durations") { node("slow.limit") != nil && node("slow.empty") == nil }
        try await press("server.back")
        try await a923Until("return to scan") { !model.showingServer && node("server") != nil }
        #expect(model.slowLog == nil && model.keys == [fixture.key])
        #expect(await fixture.wire.commands.count == 7)
    }
}

@MainActor @Test func a4669_stopDismissAndRefreshRetireActionsEvenForIdenticalEntries() async throws {
    let fixture = A3997Fixture(kind: "string")
    try await fixture.visit { model, _ in
        try await a4669Server(model, fixture)
        await fixture.wire.hold { _ in true }
        let original = model.revision
        model.readSlowLog(revision: original)
        model.readSlowLog(revision: original)
        try await a923Until("held timing request") { await fixture.wire.commands.count == 5 }
        model.stop(revision: model.revision)
        guard case .failed(let reason) = model.slowLog else { Issue.record("Missing stop message"); return }
        #expect(reason.contains("Stopped") && !model.busy && model.error == nil)
        model.readSlowLog(revision: model.revision)
        try await a923Until("second held request") { await fixture.wire.commands.count == 6 }
        model.closeSlowLog(revision: model.revision)
        await fixture.wire.release()
        #expect(model.slowLog == nil && model.serverFacts != nil)
        model.readSlowLog(revision: model.revision)
        try await a923Until("fresh log") { !model.busy }
        let before = model.revision
        model.readSlowLog(revision: before)
        try await a923Until("replaced log") { !model.busy }
        let latest = model.revision
        model.closeSlowLog(revision: before)
        model.readSlowLog(revision: before)
        await model.toggleSlowEntry(7, revision: before)
        await model.toggleSlowEntry(42, revision: latest)
        guard case .snapshot(let report, _, let expanded) = model.slowLog else { Issue.record("Missing log"); return }
        #expect(report.entries.map(\.id) == [7, 1, 0])
        #expect(expanded == nil && model.revision == latest)
        #expect(await fixture.wire.commands.count == 8)
    }
}

@MainActor @Test(arguments: ["source", "hidden", "connection", "close"])
func a4669_lateAnswersCannotReopenAnOldVisit(_ change: String) async throws {
    let visible = Shared(true)
    let fixture = A3997Fixture(kind: "string")
    try await fixture.visit(current: { visible.value }) { model, connection in
        try await a4669Server(model, fixture)
        let generation = await connection.chatActionGeneration
        await fixture.wire.hold { _ in true }
        model.readSlowLog(revision: model.revision)
        try await a923Until("timings in flight") { await fixture.wire.commands.count == 5 }
        let stale = model.revision
        switch change {
        case "hidden": visible.value = false
        case "source": model.select("", revision: stale)
        case "connection":
            await fixture.wire.cut(1)
            try await a923Until("connection replaced") { await connection.chatActionGeneration != generation }
        default: model.closeServer(revision: stale)
        }
        await fixture.wire.release()
        try await a923Until("end of the old visit") { !model.busy && model.slowLog == nil }
        model.readSlowLog(revision: stale)
        #expect(!model.showingServer && model.serverFacts == nil)
        #expect(await fixture.wire.commands.count == 5)
    }
}

@MainActor @Test func a4669_missingIdentityAndCoveredActionsSendNothing() async throws {
    let visible = Shared(true)
    let fixture = A3997Fixture(kind: "string")
    try await fixture.visit(current: { visible.value }) { model, connection in
        let missing = RedisBrowserModel(workspace: fixture.space, connection: connection, expectedHostID: "", current: { true })
        missing.discover(revision: missing.revision)
        missing.readSlowLog(revision: missing.revision)
        #expect(missing.selected == nil && missing.error != nil && !missing.busy)
        try await a4669Server(model, fixture)
        visible.value = false
        model.readSlowLog(revision: model.revision)
        #expect(!model.busy && model.slowLog == nil && model.serverFacts == nil)
        #expect(await fixture.wire.commands.count == 4)
    }
}

@MainActor @Test func a4669_sanitizedTimingFailureNeverReplacesTheServerError() async throws {
    let fixture = A3997Fixture(kind: "string")
    try await fixture.visit { model, _ in
        model.closeDetail(revision: model.revision)
        await fixture.wire.set { _ in a35Error(.toolFailed, "untrusted diagnostic") }
        model.readServer(revision: model.revision)
        try await a923Until("INFO refused") { !model.busy }
        let original = try #require(model.error)
        model.readSlowLog(revision: model.revision)
        try await a923Until("slow log refused") { !model.busy }
        guard case .failed(let message) = model.slowLog else { Issue.record("Missing failure"); return }
        #expect(!message.contains("untrusted") && message.contains("slow log"))
        model.closeSlowLog(revision: model.revision)
        #expect(model.error == original)
        #expect(await fixture.wire.commands.count == 5)
    }
}

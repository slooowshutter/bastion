import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4472_sparseFilteredScansCountDistinctNamesSeparatelyFromTheEstimate() async throws {
    let f = A3997Fixture(kind: "string")
    let large = Data(repeating: 65, count: Limits.dataCellMaxBytes + 1)
    try await f.visit { model, _ in
        model.closeDetail(revision: model.revision)
        await f.wire.set { command in
            guard case .scanRedis(let scan) = command.body else { return nil }
            return .redisBatch(.with {
                $0.request = scan
                guard !scan.kind.isEmpty else { return }
                switch scan.cursor {
                case 0: $0.nextCursor = 4; $0.databaseSize = 0
                case 4: $0.keys = [f.key, f.key, large]; $0.nextCursor = 7
                case 7: $0.keys = [large]; $0.nextCursor = 9
                default: $0.keys = [Data(), f.key]
                }
            })
        }
        model.setKind("hash", revision: model.revision)
        model.run(revision: model.revision)
        try await a923Until("empty batch with a continuation") { !model.busy }
        #expect(model.canNext && model.keys.isEmpty && model.progress?.contains("No new keys") == true)
        #expect(model.progress?.contains("Database estimate 0") == true)
        #expect(model.progress?.contains("Scan complete") == false)
        model.next(revision: model.revision)
        try await a923Until("partial distinct matches") { !model.busy }
        #expect(model.progress?.contains("2 unique matches") == true)
        #expect(model.measureCount == 1 && model.oversizedCount == 1)
        model.next(revision: model.revision)
        try await a923Until("only a repeated key") { !model.busy }
        #expect(model.canNext && model.progress?.contains("No new keys") == true)
        model.next(revision: model.revision)
        try await a923Until("last batch") { !model.busy }
        #expect(model.progress?.contains("3 unique matches") == true)
        #expect(!model.canNext && model.progress?.contains("Scan complete") == true)
        #expect(model.keys == [f.key, large, Data()] && model.measureCount == 2)
        let coverage = RedisMeasurementView(count: model.measureCount, measured: model.measurements.count,
                                            loaded: model.keys.count, oversized: model.oversizedCount) {}
        #expect(coverage.coverage.contains("2 left to measure") && coverage.coverage.contains("1 too long"))

        model.setKind("", revision: model.revision)
        model.setPattern("sessions", revision: model.revision)
        model.run(revision: model.revision)
        try await a923Until("no matching keys") { !model.busy }
        #expect(model.progress == "No matching keys · Scan complete.")
        #expect(model.databaseSize == nil && model.oversizedCount == 0)
        model.setPattern("", revision: model.revision)
        model.run(revision: model.revision)
        try await a923Until("no keys returned") { !model.busy }
        #expect(model.progress == "No keys returned · Scan complete.")
        #expect(await f.wire.commands.count == 9)
    }
}

@MainActor @Test func a4472_serverOpensOnlyItsOwnLoadedMeasurementsWithoutReadingAgain() async throws {
    let f = A3997Fixture(kind: "string")
    try await f.visit { model, _ in
        model.closeDetail(revision: model.revision)
        let source = try #require(model.selected)
        await f.wire.set { command in
            switch command.body {
            case .readRedisServer(let target):
                return .redisServerFacts(.with { $0.target = target; $0.usedBytes = 1000 })
            case .readRedisMetadata(let request):
                return .redisMetadata(.with {
                    $0.request = request
                    $0.rows = [.with { $0.kind = "string"; $0.memoryBytes = 42; $0.ttlMs = -1 }]
                })
            default: return nil
            }
        }
        let app: NSObject = NSApplication.shared
        let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = app.perform(set, with: NSNumber(value: true), with: field)
        defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
        let view = NSHostingView(rootView: RedisBrowserView(model: model) { Issue.record("Unexpected exit") })
        let window = host(view, size: NSSize(width: 400, height: 720))
        defer { window.close() }
        @MainActor func node(_ id: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var queue: [AnyObject] = [view]
            var seen = Set<ObjectIdentifier>()
            var index = 0
            while index < queue.count {
                let object = queue[index]
                index += 1
                guard seen.insert(ObjectIdentifier(object)).inserted else { continue }
                if object.accessibilityIdentifier?() == "data.redis." + id { return object }
                queue += ((object.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        @MainActor func press(_ id: String) async throws {
            try await a35Until(id) { node(id)?.isAccessibilityEnabled?() == true }
            try #require(node(id)?.accessibilityPerformPress?() == true)
        }
        try await press("server")
        try await a35Until("instructions before measurement") { node("server.measureHelp") != nil }
        #expect(node("server.policy") != nil && node("server.viewMemory") == nil)
        let previous = model.revision
        try await press("server.back")
        try await press("measure")
        try await a923Until("measured one key") { model.measurements[f.key]?.memoryBytes == 42 }
        try await press("server")
        try await a35Until("database sample and server snapshot") {
            node("server.measured") != nil && model.serverFacts?.usedBytes == 1000
        }
        var other = source
        other.sourceID = BastionID.make()
        #expect(await model.returnToMeasurements(for: source, revision: previous) == false)
        #expect(await model.returnToMeasurements(for: other, revision: model.revision) == false)
        #expect(model.showingServer && model.selected == source)
        try await press("server.viewMemory")
        try await a35Until("ranked measured memory") { node("memory.coverage") != nil && node("memory.key") != nil }
        #expect(!model.showingServer && model.serverFacts == nil && model.measurements[f.key]?.memoryBytes == 42)
        try await press("memory")
        try await a35Until("back to individual keys") { node("memory.coverage") == nil }
        #expect(!window.isVisible && model.keys == [f.key])
        #expect(await f.wire.commands.count == 6)
    }
}

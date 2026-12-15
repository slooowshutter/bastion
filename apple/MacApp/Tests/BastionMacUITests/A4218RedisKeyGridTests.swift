import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4218_reversibleSortsUseReportedValuesAndBreakTiesWithExactBytes() {
    let empty = Data(), gone = Data([0]), unmeasured = Data([1]), binary = Data([255])
    let first = Data("e\u{301}".utf8), second = Data("é".utf8)
    let keys = [second, first, binary, gone, empty, unmeasured, second]
    let facts: [Data: BNRedisMeasurement] = [
        empty: .with { $0.kind = "zset"; $0.ttlMs = 0; $0.memoryBytes = 4 },
        first: .with { $0.kind = "hash"; $0.ttlMs = .max },
        second: .with { $0.kind = "hash"; $0.ttlMs = .max; $0.memoryBytes = 0 },
        binary: .with { $0.kind = "list"; $0.ttlMs = -1; $0.memoryBytes = 4 },
        gone: .with { $0.kind = "none"; $0.ttlMs = -2 },
    ]
    var grid = RedisKeyGrid()
    func displayed() -> [Data] {
        grid.rows(keys: keys, measurements: facts).compactMap {
            if case .key(let name) = $0 { return name }
            return nil
        }
    }

    #expect(displayed() == [empty, gone, unmeasured, first, second, binary])
    grid.select(.name)
    #expect(displayed() == [binary, second, first, unmeasured, gone, empty])
    grid.select(.type)
    #expect(displayed() == [first, second, binary, empty, gone, unmeasured])
    grid.select(.type)
    #expect(displayed() == [empty, binary, first, second, gone, unmeasured])
    grid.select(.lifetime)
    #expect(displayed() == [empty, first, second, binary, gone, unmeasured])
    grid.select(.lifetime)
    #expect(displayed() == [binary, first, second, empty, gone, unmeasured])
    grid.select(.memory)
    #expect(displayed() == [second, empty, binary, gone, unmeasured, first])
    grid.select(.memory)
    #expect(displayed() == [empty, binary, second, gone, unmeasured, first])
    #expect(RedisMemorySummary(facts).keys.map(\.id) == [empty, binary, second])
}

@MainActor @Test func a4218_narrowGridSortsOnlyInMemoryAndOpensTheExactCurrentKey() async throws {
    let fixture = A3997Fixture(kind: "hash")
    let first = Data([0xfe, 58, 1]), second = Data([0xff, 58, 1])
    try await fixture.visit { model, _ in
        model.closeDetail(revision: model.revision)
        await fixture.wire.set { command in
            switch command.body {
            case .scanRedis(let scan):
                return .redisBatch(.with { $0.request = scan; $0.keys = [first, second, first] })
            case .readRedisMetadata(let request):
                return .redisMetadata(.with {
                    $0.request = request
                    $0.rows = [
                        .with { $0.kind = "string"; $0.ttlMs = 0; $0.memoryBytes = 41 },
                        .with { $0.kind = "hash"; $0.ttlMs = -1; $0.memoryBytes = 0 },
                    ]
                })
            case .readRedisKey(let request):
                return .redisKey(.with { $0.request = request; $0.kind = "hash"; $0.ttlMs = -1 })
            default: return nil
            }
        }
        model.run(revision: model.revision)
        try await a923Until("two unique binary names") { !model.busy && model.keys == [first, second] }
        let app: NSObject = NSApplication.shared
        let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = app.perform(set, with: NSNumber(value: true), with: field)
        defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
        let root = NSHostingView(rootView: RedisBrowserView(model: model) { Issue.record("Closed the browser") }.buttonStyle(.plain))
        let window = host(root, size: NSSize(width: 350, height: 680))
        defer { window.close() }

        @MainActor func node(_ id: String, named name: String = "") -> AnyObject? {
            root.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [root]
            var seen = Set<ObjectIdentifier>()
            while let element = stack.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                if element.accessibilityIdentifier?() == "data.redis." + id,
                   name.isEmpty || element.accessibilityLabel?()?.contains(name) == true { return element }
                stack += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        @MainActor func direction() -> String? {
            guard let item = node("grid.memory") else { return nil }
            let read: (() -> Any?)? = item.accessibilityValue
            return read?() as? String
        }

        try await a35Until("the tree opens first") { node("folder") != nil && node("grid") != nil }
        try #require(node("grid")?.accessibilityPerformPress?() == true)
        try await a35Until("a flat list before measuring") { node("grid.key") != nil && node("grid.memory") != nil }
        try #require(node("grid.memory")?.accessibilityPerformPress?() == true)
        try await a35Until("memory order without a read") { direction() == "Ascending" }
        #expect(await fixture.wire.commands.count == 4)
        #expect(model.measuredAt.isEmpty)
        try #require(node("measure")?.accessibilityPerformPress?() == true)
        try await a35Until("one timestamped batch") { !model.busy && node("grid.key", named: "Received") != nil }
        let received = try #require(model.measuredAt[first])
        #expect(model.measuredAt[second] == received)
        let revision = model.revision
        try #require(node("grid.memory")?.accessibilityPerformPress?() == true)
        let label = RedisKeyDetail.label(second)
        try await a35Until("reversed order with true zero size") {
            direction() == "Descending" && node("grid.key", named: label) != nil
        }
        let item = try #require(node("grid.key", named: label))
        #expect(item.accessibilityLabel?()?.contains("0 B · Persistent at read") == true)
        let bounds = try #require(item.accessibilityFrame?())
        #expect(bounds.width > 0 && bounds.width <= root.frame.width)
        #expect(await fixture.wire.commands.count == 5)
        #expect(model.revision == revision && !window.isVisible)
        try #require(item.accessibilityPerformPress?() == true)
        try await a923Until("only the chosen key opens") { !model.busy && model.detail?.request.key == second }
        #expect(model.measuredAt == [first: received])
        model.closeDetail(revision: model.revision)
        model.open(first, revision: revision)
        #expect(!model.busy)
        model.setPattern("another", revision: model.revision)
        try await a35Until("the previous walk is gone") { node("grid.key") == nil && model.measuredAt.isEmpty }
        #expect(await fixture.wire.commands.count == 6)
    }
}

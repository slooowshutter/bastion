import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4129Size(_ size: UInt64?) -> BNRedisMeasurement {
    .with {
        $0.kind = "hash"
        $0.ttlMs = -1
        if let size { $0.memoryBytes = size }
    }
}

@Test func a4129_rawNamesStayDistinctWhileEqualSizesShareRank() {
    let first = Data("e\u{301}:x:y".utf8)
    let second = Data("é:".utf8)
    let other = Data("é:z".utf8)
    let binary = Data([0xff, 58, 0x80])
    let leading = Data(":a".utf8)
    let summary = RedisMemorySummary([
        second: a4129Size(12), first: a4129Size(12), binary: a4129Size(8),
        other: a4129Size(4), leading: a4129Size(0), Data(): a4129Size(8)
    ])
    #expect(summary.keys.map(\.id) == [first, second, Data(), binary, other, leading])
    #expect(summary.keys.map(\.rank) == [1, 1, 3, 3, 5, 6])
    #expect(summary.prefixes.map(\.id) == [second, Data("e\u{301}:".utf8), Data(), Data([0xff, 58]), Data(":".utf8)])
    #expect(summary.prefixes.map(\.count) == [2, 1, 1, 1, 1])
    #expect(summary.prefixes.map(\.bytes) == [16, 12, 8, 8, 0])
    #expect(summary.total == 44)
}

@Test func a4129_unknownAndMissingAreNotZeroOrPartOfTheSubtotal() {
    let absent = BNRedisMeasurement.with { $0.kind = "none"; $0.ttlMs = -2 }
    let unknown = RedisMemorySummary([Data(): a4129Size(nil), Data([1]): absent])
    #expect(unknown.keys.isEmpty && unknown.prefixes.isEmpty)
    #expect(unknown.missing == 1 && unknown.unreported == 1)
    #expect(unknown.coverage.hasPrefix("No sizes reported"))
    let zero = RedisMemorySummary([Data(): a4129Size(0), Data([1]): absent, Data([2]): a4129Size(nil)])
    #expect(zero.coverage.hasPrefix("0 B"))
    #expect(zero.keys.map(\.id) == [Data()])
    #expect(zero.prefixes.count == 1 && zero.prefixes.first?.bytes == 0)
    #expect(zero.missing == 1 && zero.unreported == 1)
}

@Test func a4129_prefixAndSamplePreserveSingleByteDifferencesAboveUInt64() {
    let biggest = UInt64(Int64.max)
    var readings: [Data: BNRedisMeasurement] = [:]
    for i in 0..<3 {
        readings[Data("a:\(i)".utf8)] = a4129Size(i == 0 ? biggest - 1 : biggest)
        readings[Data("b:\(i)".utf8)] = a4129Size(biggest)
    }
    let summary = RedisMemorySummary(readings)
    #expect(summary.prefixes.map(\.id) == [Data("b:".utf8), Data("a:".utf8)])
    #expect(summary.prefixes.first?.bytes == Decimal(string: "27670116110564327421"))
    #expect(summary.total == Decimal(string: "55340232221128654841"))
    #expect(summary.keys.map(\.rank) == [1, 1, 1, 1, 1, 6])
}

@MainActor @Test func a4129_narrowMemoryComparisonOnlyOpensTheExplicitBinaryKey() async throws {
    let f = A3997Fixture(kind: "hash")
    let first = Data([0xfe, 58, 1])
    let second = Data([0xff, 58, 1])
    let names = [first, second, Data(), Data("gone".utf8)]
    let oversized = Data(repeating: 1, count: Limits.dataCellMaxBytes + 1)
    try await f.visit { model, _ in
        model.closeDetail(revision: model.revision)
        await f.wire.set { command in
            switch command.body {
            case .scanRedis(let scan):
                return .redisBatch(.with { $0.request = scan; $0.keys = names + [oversized]; $0.databaseSize = 100 })
            case .readRedisMetadata(let request):
                return .redisMetadata(.with {
                    $0.request = request
                    $0.rows = [a4129Size(0), a4129Size(42), a4129Size(nil), .with { $0.kind = "none"; $0.ttlMs = -2 }]
                })
            case .readRedisKey(let read):
                return .redisKey(.with { $0.request = read; $0.kind = "hash"; $0.ttlMs = -1 })
            default: return nil
            }
        }
        model.run(revision: model.revision)
        try await a923Until("a sample with an unmeasurable key") { !model.busy && model.keys.count == 5 }
        model.measure(revision: model.revision)
        try await a923Until("a partial measurement") { !model.busy && model.measurements.count == 4 }
        let revision = model.revision
        let app: NSObject = NSApplication.shared
        let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = app.perform(set, with: NSNumber(value: true), with: field)
        defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
        let view = NSHostingView(rootView: RedisBrowserView(model: model) { Issue.record("Closed the browser") }.buttonStyle(.plain))
        let window = host(view, size: NSSize(width: 380, height: 720))
        defer { window.close() }

        @MainActor func node(_ id: String, named name: String = "") -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [view]
            var seen = Set<ObjectIdentifier>()
            while let element = stack.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                if element.accessibilityIdentifier?() == id, name.isEmpty || element.accessibilityLabel?()?.contains(name) == true {
                    return element
                }
                stack += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        let toggle = "data.redis.memory"
        let prefix = toggle + ".prefix"
        let key = toggle + ".key"
        try await a35Until("the comparison button") { node(toggle) != nil }
        try #require(node(toggle)?.accessibilityPerformPress?() == true)
        try await a35Until("ranked known sizes") {
            node(toggle + ".coverage") != nil && node(key, named: "0 B") != nil && node(key, named: "42 B") != nil
        }
        try #require(node(toggle + ".prefixes")?.accessibilityPerformPress?() == true)
        let label = RedisKeyDetail.label(Data([0xff, 58]))
        try await a35Until("the selected raw prefix") { node(prefix, named: label) != nil }
        try #require(node(prefix, named: label)?.accessibilityPerformPress?() == true)
        try await a35Until("only keys in the selected prefix") {
            node(key, named: "42 B") != nil && node(key, named: "0 B") == nil && node(toggle + ".back") != nil
        }
        let item = try #require(node(key, named: RedisKeyDetail.label(second)))
        let bounds = try #require(item.accessibilityFrame?())
        #expect(bounds.width > 0 && bounds.width <= view.frame.width)
        #expect(await f.wire.commands.count == 5)
        #expect(model.revision == revision && !window.isVisible)
        try #require(item.accessibilityPerformPress?() == true)
        try await a923Until("the selected key only") { !model.busy && model.detail?.request.key == second }
        #expect(await f.wire.commands.last?.command.readRedisKey.key == second)
        model.closeDetail(revision: model.revision)
        try await a35Until("superseded measurement removed") {
            node(key, named: "0 B") != nil && node(key, named: "42 B") == nil
        }
        model.setPattern("another", revision: model.revision)
        try await a35Until("changing filters clears the comparison") { node(toggle) == nil && node(key) == nil }
        model.open(second, revision: revision)
        #expect(!model.busy && model.measurements.isEmpty && model.pattern == "another")
        #expect(await f.wire.commands.count == 6)
    }
}

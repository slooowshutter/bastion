import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4544Reading(_ bytes: UInt64) -> BNRedisMeasurement {
    .with { $0.kind = "hash"; $0.ttlMs = -1; $0.memoryBytes = bytes }
}

@Test func a4544_onlyPositiveReportedSizesCanFillTheMap() {
    let size = CGSize(width: 240, height: 120)
    let zero = Data("idle:".utf8)
    var readings: [Data: BNRedisMeasurement] = [
        zero: a4544Reading(0), Data(): .with { $0.kind = "none"; $0.ttlMs = -2 },
        Data([1]): .with { $0.kind = "hash"; $0.ttlMs = -1 }
    ]
    let empty = RedisMemorySummary(readings)
    #expect(empty.prefixes.map(\.id) == [zero])
    #expect(RedisMemoryMap(empty, size: size).tiles.isEmpty)
    readings[Data("single".utf8)] = a4544Reading(1)
    let sample = RedisMemorySummary(readings)
    let map = RedisMemoryMap(sample, size: size)
    #expect(map.tiles.map(\.group.id) == [Data()])
    #expect(map.tiles.first?.rect == CGRect(origin: .zero, size: size))
    #expect(RedisMemoryMap(sample, size: .zero).tiles.isEmpty)
    #expect(RedisMemoryMap(sample, size: CGSize(width: CGFloat.infinity, height: 20)).tiles.isEmpty)
    #expect(RedisMemoryMap(sample, size: CGSize(width: 100, height: -1)).tiles.isEmpty)
}

@Test func a4544_neighborsShareOneBoundaryWithoutMergingEquivalentLookingPrefixes() {
    let ids = [Data("e\u{301}:".utf8), Data("é:".utf8), Data([254, 58]), Data([255, 58])]
    let sample = RedisMemorySummary(Dictionary(uniqueKeysWithValues: ids.map { ($0, a4544Reading(1)) }))
    let map = RedisMemoryMap(sample, size: CGSize(width: 100, height: 100))
    #expect(map.tiles.map(\.group.id) == ids)
    #expect(map.prefix(at: .zero)?.id == ids[0])
    #expect(map.prefix(at: CGPoint(x: 49, y: 50))?.id == ids[1])
    #expect(map.prefix(at: CGPoint(x: 50, y: 49))?.id == ids[2])
    #expect(map.prefix(at: CGPoint(x: 50, y: 50))?.id == ids[3])
    #expect(map.prefix(at: CGPoint(x: 100, y: 0)) == nil)
    #expect(map.prefix(at: CGPoint(x: 0, y: 100)) == nil)
    #expect(map.prefix(at: CGPoint(x: -1, y: 0)) == nil)
}

@Test func a4544_variableAspectMapsPreserveAreaAndSubpixelHits() throws {
    let readings = Dictionary(uniqueKeysWithValues: (1...500).map { (Data("p\($0):".utf8), a4544Reading(UInt64($0))) })
    let sample = RedisMemorySummary(readings)
    for size in [CGSize(width: 7, height: 3), CGSize(width: 100, height: 360)] {
        let map = RedisMemoryMap(sample, size: size)
        try #require(map.tiles.count == readings.count)
        let total = CGFloat(NSDecimalNumber(decimal: sample.total).doubleValue)
        for tile in map.tiles {
            let rect = tile.rect
            let area = rect.width * rect.height / (size.width * size.height)
            let expected = CGFloat(NSDecimalNumber(decimal: tile.group.bytes).doubleValue) / total
            #expect(abs(area - expected) < 1e-10)
            #expect(map.prefix(at: CGPoint(x: rect.midX, y: rect.midY))?.id == tile.group.id)
        }
    }
}

@Test func a4544_largestSizesKeepExactOrderEvenWhenTheLastByteCannotDraw() {
    let big = UInt64(Int64.max)
    var readings = [Data(): a4544Reading(1)]
    for i in 0..<3 {
        readings[Data("a:\(i)".utf8)] = a4544Reading(i == 0 ? big - 1 : big)
        readings[Data("b:\(i)".utf8)] = a4544Reading(big)
    }
    let sample = RedisMemorySummary(readings)
    let map = RedisMemoryMap(sample, size: CGSize(width: 100, height: 40))
    #expect(sample.total == Decimal(big) * 6)
    #expect(sample.prefixes.last?.bytes == 1)
    #expect(map.prefix(at: CGPoint(x: 25, y: 20))?.id == Data("b:".utf8))
    #expect(map.prefix(at: CGPoint(x: 75, y: 20))?.id == Data("a:".utf8))
    #expect(map.tiles.allSatisfy { $0.rect.width > 0 && $0.rect.maxX <= 100 && $0.rect.height > 0 && $0.rect.maxY <= 40 })
}

@MainActor @Test func a4544_numberedRowsOpenTheRankAndDiscardTheMapOnFilterChangeWithoutReading() async throws {
    let f = A3997Fixture(kind: "hash")
    try await f.visit { model, _ in
        model.closeDetail(revision: model.revision)
        await f.wire.set { command in
            switch command.body {
            case .scanRedis(let scan):
                return .redisBatch(.with {
                    $0.request = scan
                    $0.keys = [Data("jobs:1".utf8), Data("jobs:2".utf8), Data("tasks:1".utf8)]
                })
            case .readRedisMetadata(let request):
                return .redisMetadata(.with {
                    $0.request = request
                    $0.rows = [a4544Reading(3), a4544Reading(2), a4544Reading(4)]
                })
            default: return nil
            }
        }
        model.run(revision: model.revision)
        try await a923Until("three keys") { !model.busy && model.keys.count == 3 }
        model.measure(revision: model.revision)
        try await a923Until("measured sample") { !model.busy && model.measurements.count == 3 }
        let app: NSObject = NSApplication.shared
        let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = app.perform(set, with: NSNumber(value: true), with: field)
        defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
        let view = NSHostingView(rootView: RedisBrowserView(model: model) { Issue.record("Unexpected exit") }.buttonStyle(.plain))
        let window = host(view, size: NSSize(width: 380, height: 840))
        defer { window.close() }
        @MainActor func node(_ id: String, _ label: String = "") -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [view]
            var seen = Set<ObjectIdentifier>()
            while let element = stack.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                if element.accessibilityIdentifier?() == "data.redis.memory" + id,
                   label.isEmpty || element.accessibilityLabel?()?.contains(label) == true { return element }
                stack += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a35Until("the measured keys") { node("") != nil }
        try #require(node("")?.accessibilityPerformPress?() == true)
        try await a35Until("the memory map toggle") { node(".map") != nil }
        try #require(node(".map")?.accessibilityPerformPress?() == true)
        try await a35Until("the mapped prefixes and their numbered controls") {
            node(".tiles", "Measured bytes by prefix") != nil && node(".prefix", "#1 · jobs:") != nil
        }
        let bounds = try #require(node(".tiles")?.accessibilityFrame?())
        #expect(bounds.width > 0 && bounds.width <= view.frame.width && bounds.height > 0)
        try #require(node(".prefix", "#1 · jobs:")?.accessibilityPerformPress?() == true)
        try await a35Until("the keys retain their rank across the entire sample") {
            node(".key", "Rank 2, jobs:1") != nil && node(".key", "Rank 3, jobs:2") != nil && node(".key", "tasks:") == nil
        }
        try #require(node(".back")?.accessibilityPerformPress?() == true)
        try await a35Until("the map survives returning from a prefix") { node(".tiles") != nil }
        model.setPattern("other", revision: model.revision)
        try await a35Until("the previous measurement is gone") { node(".tiles") == nil && node(".prefix") == nil }
        #expect(model.measurements.isEmpty && !model.busy && !window.isVisible)
        #expect(await f.wire.commands.count == 5)
    }
}

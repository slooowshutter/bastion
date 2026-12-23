import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4473Reading(_ bytes: UInt64) -> BNRedisMeasurement {
    .with { $0.kind = "string"; $0.ttlMs = -1; $0.memoryBytes = bytes }
}

@Test func a4473_prefixHitsAreProportionalAndKeepByteIdentity() {
    let first = Data("e\u{301}:".utf8)
    let second = Data("é:".utf8)
    let binary = Data([255, 58])
    let summary = RedisMemorySummary([
        first: a4473Reading(1), second: a4473Reading(1), binary: a4473Reading(2),
        Data(): a4473Reading(0), Data([1]): .with { $0.kind = "none"; $0.ttlMs = -2 },
        Data([2]): .with { $0.kind = "hash"; $0.ttlMs = -1 }
    ])
    #expect(summary.missing == 1 && summary.unreported == 1 && summary.total == 4)
    #expect(summary.prefixes.map(\.id) == [binary, first, second, Data()])
    #expect(summary.prefix(at: 0, width: 100)?.id == binary)
    #expect(summary.prefix(at: 50, width: 100)?.id == first)
    #expect(summary.prefix(at: 75, width: 100)?.id == second)
    #expect(summary.prefix(at: 99, width: 100)?.id == second)
    #expect(summary.prefix(at: 100, width: 100) == nil)
    #expect(summary.prefix(at: -1, width: 100) == nil)
    #expect(summary.prefix(at: 0, width: 0) == nil)
    #expect(summary.prefix(at: 1, width: .infinity) == nil)
    #expect(RedisMemorySummary([Data(): a4473Reading(0)]).prefix(at: 0, width: 1) == nil)
}

@Test func a4473_largeGroupsDoNotRoundAwayOneByteDifferencesOrLoseSmallPrefixes() {
    let largest = UInt64(Int64.max)
    var rows = [Data: BNRedisMeasurement]()
    for i in 0..<3 {
        rows[Data("x:\(i)".utf8)] = a4473Reading(i == 0 ? largest - 1 : largest)
        rows[Data("y:\(i)".utf8)] = a4473Reading(largest)
    }
    for i in 0..<500 { rows[Data("extra\(i):key".utf8)] = a4473Reading(1) }
    let summary = RedisMemorySummary(rows)
    #expect(summary.total == Decimal(largest) * 6 + 499)
    #expect(summary.prefixes.count == 502)
    #expect(summary.prefixes.first?.id == Data("y:".utf8))
    #expect(summary.prefixes.last?.end == 1)
    #expect(summary.prefixes.last?.bytes == 1)
    #expect(summary.prefix(at: 5, width: 20)?.id == Data("y:".utf8))
    #expect(summary.prefix(at: 15, width: 20)?.id == Data("x:".utf8))
}

@MainActor @Test func a4473_prefixListNavigatesWithoutReadsAndReleasesReplacedKeys() async throws {
    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
    var opened: [Data] = []
    @MainActor func contents(_ readings: [Data: BNRedisMeasurement]) -> RedisMemoryView {
        RedisMemoryView(summary: RedisMemorySummary(readings), canOpen: { _ in true }) { opened.append($0) }
    }

    let first = Data("tasks:a".utf8), second = Data("tasks:b".utf8), other = Data("local".utf8)
    var readings = [first: a4473Reading(3), second: a4473Reading(1), other: a4473Reading(4)]
    let view = NSHostingView(rootView: contents(readings))
    let window = host(view, size: NSSize(width: 320, height: 480))
    defer { window.close() }
    @MainActor func node(_ id: String, _ label: String = "") -> AnyObject? {
        view.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [view]
        var seen = Set<ObjectIdentifier>()
        while let item = stack.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == "data.redis.memory." + id,
               label.isEmpty || item.accessibilityLabel?()?.contains(label) == true { return item }
            stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    try await a35Until("the memory view") { node("prefixes") != nil }
    try #require(node("prefixes")?.accessibilityPerformPress?() == true)
    try await a35Until("the measured prefix shares") { node("shares") != nil && node("prefix", "tasks:") != nil }
    let bar = try #require(node("shares"))
    #expect(bar.accessibilityLabel?() == "Memory by prefix")
    let bounds = try #require(bar.accessibilityFrame?())
    #expect(bounds.width > 0 && bounds.width <= view.frame.width)
    try #require(node("prefix", "tasks:")?.accessibilityPerformPress?() == true)
    try await a35Until("only the selected group retains global ranks") {
        node("key", "Rank 2, tasks:a") != nil && node("key", "Rank 3, tasks:b") != nil && node("key", "local") == nil
    }
    try #require(node("back")?.accessibilityPerformPress?() == true)
    try await a35Until("back to the bar") { node("shares") != nil && node("prefix", "tasks:") != nil }
    try #require(node("prefix", "tasks:")?.accessibilityPerformPress?() == true)
    try await a35Until("drill into the prefix again") { node("back") != nil }
    readings[other] = a4473Reading(0)
    view.rootView = contents(readings)
    try await a35Until("rank updates retain the prefix") { node("key", "Rank 1, tasks:a") != nil }
    let replacement = Data("tasks:new".utf8)
    view.rootView = contents([replacement: a4473Reading(0)])
    try await a35Until("a different sample of zero-byte keys") {
        node("back") == nil && node("shares") == nil && node("prefix", "0 B") != nil
    }
    #expect(opened.isEmpty && !window.isVisible)
    try #require(node("prefix", "tasks:")?.accessibilityPerformPress?() == true)
    try await a35Until("the zero-byte key is still reachable") { node("key", "tasks:new") != nil }
    try #require(node("key", "tasks:new")?.accessibilityPerformPress?() == true)
    #expect(opened == [replacement])
}

import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func server21(
    _ facts: BNRedisServerFacts, size: NSSize = NSSize(width: 316, height: 1100), shot: String? = nil
) throws -> [String: String] {
    let kit: NSObject = NSApplication.shared
    let setting = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: setting)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: setting)
    defer { _ = kit.perform(set, with: NSNumber(value: previous), with: setting) }

    let view = NSHostingView(rootView: RedisServerSnapshot(facts: facts)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DataLook.work))
    let window = host(view, size: size)
    defer { window.close() }
    view.layoutSubtreeIfNeeded()
    #expect(view.bounds.width == size.width)
    if let shot {
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4021-\(shot).png")
    }
    let prefix = "data.redis.server."
    var labels: [String: String] = [:]
    var pending: [AnyObject] = [view]
    var seen = Set<ObjectIdentifier>()
    while let item = pending.popLast() {
        guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
        pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        guard let id = item.accessibilityIdentifier?(), id.hasPrefix(prefix) else { continue }
        let value: (() -> Any?)? = item.accessibilityValue
        labels[String(id.dropFirst(prefix.count))] = value?() as? String ?? item.accessibilityLabel?()
    }
    return labels
}

@MainActor @Test func a4021_narrowAndWideFiguresNameUnitsAndDescribeEachDatabaseToVoiceOver() throws {
    let facts = BNRedisServerFacts.with {
        $0.redisVersion = "7.2.4"; $0.valkeyVersion = "8.0.1"; $0.uptimeSeconds = 93784
        $0.usedBytes = 1 << 27; $0.limitBytes = 1 << 28; $0.peakBytes = 3 << 26
        $0.evictionPolicy = "allkeys-lru"
        $0.hits = 37; $0.misses = 3; $0.commandsPerSecond = 74
        $0.connectedClients = 42; $0.clientLimit = 200; $0.blockedClients = 2
        $0.databases = [
            .with { $0.database = 0; $0.keys = 100; $0.expiring = 20; $0.averageTtlMs = 62_015 },
            .with { $0.database = 2; $0.keys = 1; $0.expiring = 1 },
            .with { $0.database = 7; $0.keys = 0 }
        ]
    }
    let narrow = try server21(facts, shot: "narrow")
    let wide = try server21(facts, size: NSSize(width: 960, height: 620), shot: "wide")
    #expect(narrow == wide)
    #expect(narrow["product"] == "Valkey 8.0.1")
    #expect(narrow["uptime"] == "Uptime · 1 d 2 h 3 min 4 s")
    #expect(narrow["memory"] == "Used · " + DataStorageBreakdown.size(facts.usedBytes))
    #expect(narrow["peak"] == "Peak · " + DataStorageBreakdown.size(facts.peakBytes))
    #expect(narrow["limit"] == "Limit · " + DataStorageBreakdown.size(facts.limitBytes))
    #expect(narrow["utilization"] == "\(0.5.formatted(.percent)) of limit used")
    #expect(narrow["policy"]?.contains("less recently used") == true)
    #expect(narrow["commands"] == "Commands per second · 74")
    #expect(narrow["hits"] == "Hits · 37")
    #expect(narrow["misses"] == "Misses · 3")
    #expect(narrow["rate"] == "\(0.925.formatted(.percent.precision(.fractionLength(1)))) of reads found a key")
    #expect(narrow["clients"] == "Connected · 42")
    #expect(narrow["clientLimit"] == "Limit · 200")
    #expect(narrow["blocked"] == "Blocked · 2")
    #expect(narrow["db0"] == "db0 · 100 keys")
    #expect(narrow["db0.expiry"] == "\(0.2.formatted(.percent)) with expiry (20)")
    #expect(narrow["db0.average"] == "Average time left · 1 min 2 s 15 ms")
    #expect(narrow["db2"] == "db2 · 1 key")
    #expect(narrow["db2.average"] == "Average time left · Not reported")
    #expect(narrow["db7"] == "db7 · Empty")
    #expect(narrow["db7.expiry"] == nil && narrow["db7.average"] == nil)
}

@MainActor @Test func a4021_noReadsNoLimitAndAnEmptyDatabaseDifferFromMissingFields() throws {
    var facts = BNRedisServerFacts.with {
        $0.redisVersion = "7.2.0"; $0.usedBytes = 0; $0.uptimeSeconds = 0
        $0.hits = 0; $0.connectedClients = 0
    }
    let partial = try server21(facts)
    #expect(partial["product"] == "Redis 7.2.0")
    #expect(partial["uptime"] == "Uptime · 0 s")
    #expect(partial["memory"] == "Used · 0 bytes")
    #expect(partial["limit"] == "Limit · Not reported")
    #expect(partial["peak"] == "Peak · Not reported")
    #expect(partial["policy"] == "Eviction · Not reported")
    #expect(partial["clients"] == "Connected · 0")
    #expect(partial["blocked"] == "Blocked · Not reported")
    #expect(partial["rate"] == "Hit rate · Not reported")
    #expect(partial["databases"] == "No databases reported")
    facts.misses = 0; facts.limitBytes = 0
    facts.redisVersion = "7.2.0/internal"; facts.valkeyVersion = "8.1.0\ninternal"
    facts.evictionPolicy = "noeviction\ninternal"
    let zero = try server21(facts)
    #expect(zero["product"] == "Server version not reported")
    #expect(zero["policy"] == "Eviction · Not reported")
    #expect(zero["limit"] == "Limit · No limit set")
    #expect(zero["rate"] == "No reads reported")
    #expect(zero["utilization"] == nil)
    #expect(!zero.values.contains { $0.contains("internal") })
}

@MainActor @Test func a4021_extremeValuesNeverWrapOrRoundAPartialShareToZeroOrFull() throws {
    var facts = BNRedisServerFacts.with {
        $0.hits = .max; $0.misses = .max
        $0.usedBytes = .max; $0.limitBytes = .max - 1
        $0.peakBytes = .max; $0.uptimeSeconds = .max
        $0.databases = [.with { $0.keys = .max; $0.expiring = 1; $0.averageTtlMs = .max }]
    }
    let large = try server21(facts)
    #expect(large["memory"] == "Used · \(UInt64.max) bytes")
    #expect(large["hits"] == "Hits · \(UInt64.max)")
    #expect(large["misses"] == "Misses · \(UInt64.max)")
    #expect(large["db0"] == "db0 · \(UInt64.max) keys")
    #expect(large["utilization"] == "\(DataStorageBreakdown.size(1)) over limit")
    #expect(large["rate"] == "\(0.5.formatted(.percent)) of reads found a key")
    #expect(large["db0.expiry"] == "Less than 0.1% with expiry (1)")
    #expect(large["db0.average"]?.hasSuffix("615 ms") == true)
    #expect(large["uptime"]?.contains(" d") == true)
    facts.misses = 1
    facts.limitBytes = .max; facts.usedBytes = .max - 1
    let high = try server21(facts)
    #expect(high["rate"] == "Over 99.9% of reads found a key")
    #expect(high["utilization"] == "Over 99.9% of limit used")
    facts.hits = 1; facts.misses = .max
    let low = try server21(facts)
    #expect(low["rate"] == "Less than 0.1% of reads found a key")
}

@MainActor @Test func a4021_policyDescriptionsDistinguishTheEligibleKeysAndTheReplacementRule() {
    for (policy, words) in [
        ("noeviction", "Refuse writes"), ("allkeys-random", "random"),
        ("allkeys-lru", "recently"), ("allkeys-lfu", "frequently"),
        ("volatile-lru", "recently"), ("volatile-lfu", "frequently"),
        ("volatile-random", "random"), ("volatile-ttl", "closest")
    ] {
        let copy = RedisServerSnapshot.policy(policy)
        #expect(copy?.hasPrefix(policy) == true)
        #expect(copy?.contains(words) == true)
        #expect(copy?.contains("expiry") == policy.hasPrefix("volatile"))
    }
    #expect(RedisServerSnapshot.policy("unknown") == nil)
}

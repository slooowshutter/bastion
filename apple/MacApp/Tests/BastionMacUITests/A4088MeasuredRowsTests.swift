import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4088_metadataDescribesTheSampleRatherThanTheWholeDatabase() {
    var row = BNRedisMeasurement()
    row.kind = "zset"
    row.ttlMs = 0
    #expect(RedisMeasurementView.note(row) == "Sorted set · Size unknown · 0 ms TTL at read")
    row.memoryBytes = 0
    row.ttlMs = -1
    #expect(RedisMeasurementView.note(row) == "Sorted set · 0 B · Persistent at read")
    row.kind = "none"
    #expect(RedisMeasurementView.note(row) == "Missing at last read")
    #expect(RedisMeasurementView.typeTitle("string", counts: [:]) == "String")
    #expect(RedisMeasurementView.typeTitle("hash", counts: ["hash": 1]) == "Hash · 1 measured")
    #expect(RedisMeasurementView.typeTitle("ReJSON-RL", counts: ["hash": 1]) == "JSON · 0 measured")
}

@MainActor @Test func a4088_theOnlyNewReadIsOneExplicitMeasurement() async throws {
    let f = A3997Fixture(kind: "string")
    try await f.visit { model, _ in
        model.closeDetail(revision: model.revision)
        let names = [f.key, Data("events".utf8), Data("worker".utf8), Data("expired".utf8)]
        let long = Data(repeating: 65, count: Limits.dataCellMaxBytes + 1)
        await f.wire.set { command in
            switch command.body {
            case .scanRedis(let scan):
                return .redisBatch(.with { $0.request = scan; $0.keys = names + [long]; $0.databaseSize = 100 })
            case .readRedisMetadata(let request):
                return .redisMetadata(.with {
                    $0.request = request
                    $0.rows = [
                        .with { $0.kind = "string"; $0.memoryBytes = 0; $0.ttlMs = -1 },
                        .with { $0.kind = "stream"; $0.memoryBytes = 150; $0.ttlMs = 780 },
                        .with { $0.kind = "set"; $0.ttlMs = 0 },
                        .with { $0.kind = "none"; $0.ttlMs = -2 },
                    ]
                })
            default: return nil
            }
        }
        model.run(revision: model.revision)
        try await a923Until("a sample of keys") { !model.busy && model.keys == names + [long] }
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


        try await a35Until("the explicit measurement") { node("data.redis.measure") != nil }
        #expect(await f.wire.commands.count == 4)
        #expect(model.measureCount == names.count)
        try #require(node("data.redis.measure")?.accessibilityPerformPress?() == true)
        try await a35Until("only loaded, inspectable keys were measured") {
            !model.busy && model.measurements.count == names.count
                && node("data.redis.measured") != nil && node("data.redis.measure") == nil
        }
        #expect(model.measurements[long] == nil)
        #expect(model.missingKeys == [names[3]])
        #expect(model.canOpen(f.key))
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4088-measured.png")
        let commands = await f.wire.commands
        #expect(commands.count == 5)
        #expect(commands.last?.command.readRedisMetadata.keys == names)
    }
}

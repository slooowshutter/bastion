import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test
func a4049_headerSeparatesTheCheckedTotalFromThePrefixAndMemory() async throws {
    let checked = Date(timeIntervalSince1970: 1_800_000_000)
    var key = BNRedisKey.with {
        $0.request.key = Data("images:cover".utf8)
        $0.kind = "string"
        $0.ttlMs = -1
        $0.memoryBytes = 17
        $0.value = Data(repeating: 0xff, count: Limits.dataCellFullMaxBytes)
        $0.cut = true
        $0.stringBytes = UInt64(Int64.max)
    }
    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
    let view = NSHostingView(rootView: RedisKeyDetail(key: key, readAt: checked))
    let size = NSSize(width: 350, height: 420)
    let window = host(view, size: size)
    defer { window.close() }

    func labels() -> [String: String] {
        view.layoutSubtreeIfNeeded()
        var nodes = [view as AnyObject]
        var seen = Set<ObjectIdentifier>()
        var labels: [String: String] = [:]
        while let node = nodes.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if let id = node.accessibilityIdentifier?() {
                let value: (() -> Any?)? = node.accessibilityValue
                labels[id] = value?() as? String ?? node.accessibilityLabel?()
            }
            nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return labels
    }

    try await a923Until("the prefix and full byte count are both visible") {
        let text = labels()
        return text["data.redis.size"] != nil && text["data.redis.prefixSize"] != nil
    }
    let shown = labels()
    #expect(shown["data.redis.size"] == "\(Int64.max) bytes total")
    #expect(shown["data.redis.memory"] == "17 bytes in memory")
    #expect(shown["data.redis.prefixSize"] == "Partial string · \(key.value.count) bytes received")
    #expect(shown["data.redis.hex.0"]?.hasPrefix("00000000  ff ff") == true)
    #expect(key.sizeLabel(count: nil) == nil)
    Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4049-prefix.png")

    key.clearStringBytes()
    let legacy = RedisStringPreview(key).size
    view.rootView = RedisKeyDetail(key: key, readAt: checked.addingTimeInterval(1))
    try await a923Until("an older host leaves total length unknown") {
        let text = labels()
        return text["data.redis.size"] == legacy && text["data.redis.prefixSize"] == nil
    }
    #expect(view.rootView.headerSize == nil)
    key.cut = false
    key.value = Data("é".utf8)
    #expect(RedisKeyDetail(key: key, readAt: checked).headerSize == "2 bytes")
    key.value = Data([0xff])
    #expect(RedisKeyDetail(key: key, readAt: checked).headerSize == "1 byte")
}

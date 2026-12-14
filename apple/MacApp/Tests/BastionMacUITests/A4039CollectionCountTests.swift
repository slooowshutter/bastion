import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4039_reportedSizesAndUnitsDoNotDependOnPaging() {
    var key = BNRedisKey()
    key.kind = "hash"
    #expect(key.sizeLabel(count: nil) == nil)
    key.elementCount = 0
    #expect(key.sizeLabel(count: nil) == "0 fields")
    #expect(key.sizeLabel(count: 1) == "1 field")
    key.elementCount = 18
    #expect(key.sizeLabel(count: nil) == "18 fields")
    key.kind = "stream"
    #expect(key.sizeLabel(count: nil) == "18 entries")
    #expect(key.sizeLabel(count: 1) == "1 entry")
    for kind in ["set", "list", "zset"] {
        key.kind = kind
        #expect(key.sizeLabel(count: nil) == "18 items")
        #expect(key.sizeLabel(count: 1) == "1 item")
    }
    key.clearElementCount()
    #expect(key.sizeLabel(count: nil) == nil)
    #expect(key.sizeLabel(count: 0) == "0 items")
}

@MainActor @Test func a4039_theHeaderExposesTheSizeAndCheckTimeWithoutOpeningTheStream() throws {
    let checked = Date(timeIntervalSince1970: 1_800_000_000)
    let key = BNRedisKey.with {
        $0.request.key = Data("news:stream".utf8)
        $0.kind = "stream"
        $0.elementCount = 34
        $0.ttlMs = -1
    }
    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
    let view = NSHostingView(rootView: RedisKeyDetail(key: key, readAt: checked))
    let size = NSSize(width: 350, height: 360)
    let window = host(view, size: size)
    defer { window.close() }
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
    #expect(labels["data.redis.size"] == "34 entries")
    #expect(labels["data.redis.checked"]?.contains(checked.formatted(date: .abbreviated, time: .standard)) == true)
    Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4039-stream.png")
}

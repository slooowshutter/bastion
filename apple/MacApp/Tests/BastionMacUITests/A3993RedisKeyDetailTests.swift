import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func key93(_ data: Data? = nil, cut: Bool = false) -> BNRedisKey {
    var key = BNRedisKey()
    key.request.key = Data("cache:venue:times".utf8)
    key.kind = "string"
    key.ttlMs = -1
    key.memoryBytes = 256
    if let data { key.value = data }
    key.cut = cut
    return key
}

@Test func a3993_binaryAndEmptyKeysKeepByteIdentityAndUnsafeCharactersAreVisible() {
    #expect(RedisKeyDetail.label(Data()) == "\"\"")
    #expect(RedisKeyDetail.label(Data("\"\"".utf8)) != RedisKeyDetail.label(Data()))
    let binary = RedisKeyDetail.label(Data([0x61, 0xff, 0, 0x62]))
    #expect(binary == "a\\xFF\\x00b")
    #expect(RedisKeyDetail.label(Data(binary.utf8)) != binary)
    let hostile = "café:\\\t\r\n\0\u{202e}\u{2028}"
    #expect(RedisKeyDetail.label(Data(hostile.utf8)) == "café:\\\\\\t\\r\\n\\u{0}\\u{202E}\\u{2028}")
    let long = Data(repeating: 0x41, count: Limits.dataCellMaxBytes)
    #expect(RedisKeyDetail.label(long).utf8.count == long.count)
}

@MainActor @Test func a3993_lifetimeIsAnEstimateFromReceiptAndOnlyTheHostConfirmsMissing() {
    let now = Date(timeIntervalSince1970: 10_000)
    var key = key93()
    key.request.key = Data(":a::b:".utf8)
    func detail() -> RedisKeyDetail { RedisKeyDetail(key: key, readAt: now) }
    #expect(detail().hierarchy == "\"\"  ›  a  ›  \"\"  ›  b  ›  \"\"")
    #expect(detail().lifetime(at: now) == "Persistent")
    key.ttlMs = 1500
    #expect(detail().lifetime(at: now.addingTimeInterval(-1)) == "About 2 s left")
    #expect(detail().lifetime(at: now.addingTimeInterval(1)) == "About 1 s left")
    #expect(detail().lifetime(at: now.addingTimeInterval(1.5)).contains("Read again"))
    key.ttlMs = 0
    #expect(!detail().missing && detail().lifetime(at: now).contains("estimate passed"))
    key.ttlMs = .max
    #expect(detail().lifetime(at: now).contains("left"))
    key.clearTtlMs()
    #expect(detail().lifetime(at: now) == "Lifetime unavailable")
    key.ttlMs = -2
    key.kind = "none"
    #expect(detail().missing && detail().lifetime(at: now) == "Missing at last read")
}

@Test func a3993_jsonLayoutPreservesExactNumbersStringsAndDuplicateKeys() {
    func preview(_ value: String) -> RedisStringPreview { RedisStringPreview(key93(Data(value.utf8))) }
    let raw = "18446744073709551616123.00001230e+20"
    #expect(preview(raw).number == raw)
    #expect(preview(raw).json == raw)
    let source = #"{"n":9007199254740993,"n":[-0.00,true, null, "\uD83C\uDFBF","} , [ \"",{}]}"#
    let formatted = preview(source).json
    #expect(formatted == "{\n  \"n\": 9007199254740993,\n  \"n\": [\n    -0.00,\n    true,\n    null,\n    \"\\uD83C\\uDFBF\",\n    \"} , [ \\\"\",\n    {}\n  ]\n}")
    for value in ["NaN", "01", "1e", "1.", "12 13", "true false", "[", "]", "[null,]", #"{"key":}"#,
                  #"{"key":"\q"}"#, #""\uD800""#, #""\uDC01""#, "\"\n\"", "{}{}"] {
        #expect(preview(value).json == nil)
        #expect(preview(value).number == nil)
    }
}

@Test func a3993_cutBinaryLongAndEmptyValuesKeepTheirOwnBoundaries() {
    let long = String(repeating: "A", count: Limits.dataCellMaxBytes - 1) + "🎿 end"
    let first = RedisStringPreview.section(long, at: 0)
    let second = RedisStringPreview.section(long, at: 1)
    #expect(first + second == long && second == "🎿 end")
    let empty = RedisStringPreview(key93(Data()))
    #expect(empty.text == "" && empty.json == nil && empty.hex(section: 0).isEmpty)
    #expect(empty.size == "0 bytes")
    let bytes = Data(repeating: 0x31, count: Limits.dataCellFullMaxBytes)
    let partial = RedisStringPreview(key93(bytes, cut: true))
    #expect(partial.number == nil && partial.json == nil)
    #expect(partial.size.contains("Partial") && partial.size.contains("unknown"))
    #expect(partial.text?.utf8.count == bytes.count)
    var binary = Data(repeating: 0xff, count: Limits.dataCellMaxBytes)
    binary.append(contentsOf: [0x41, 0x00, 0xe2])
    let preview = RedisStringPreview(key93(binary))
    #expect(preview.text == nil && preview.number == nil && preview.json == nil)
    #expect(preview.hex(section: 0).hasPrefix("00000000  ff ff"))
    #expect(!preview.hex(section: 0).contains("41 00 e2"))
    #expect(preview.hex(section: 1) == String(format: "%08x  41 00 e2  A..", Limits.dataCellMaxBytes))
    #expect(preview.hex(section: 2).isEmpty)
}

@MainActor @Test func a3993_narrowInspectorRendersOnlyTheSelectedString() async throws {
    let app: NSObject = NSApplication.shared
    let setting = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: setting)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: setting)
    defer { _ = app.perform(set, with: NSNumber(value: previous), with: setting) }
    let size = NSSize(width: 290, height: 410)
    var key = key93(Data("9007199254740993".utf8))
    let view = NSHostingView(rootView: RedisKeyDetail(key: key, readAt: Date()))
    let window = host(view, size: size)
    defer { window.close() }
    func node(_ id: String) -> AnyObject? {
        view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [view]
        var seen = Set<ObjectIdentifier>()
        while let item = pending.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == "data.redis." + id { return item }
            pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    try await a923Until("a numeric preview inside the key inspector") { node("content") != nil && node("key") != nil }
    #expect(node("path") != nil && node("memory") != nil && node("mode") != nil)
    Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a3993-number.png")
    key.clearValue()
    key.clearMemoryBytes()
    view.rootView = RedisKeyDetail(key: key, readAt: Date())
    try await a923Until("no current string") { node("unavailable") != nil && node("content") == nil }
    key.kind = "hash"
    view.rootView = RedisKeyDetail(key: key, readAt: Date())
    try await a923Until("only metadata remains") { node("kind") != nil && node("unavailable") == nil }
    #expect(node("mode") == nil && node("size") == nil && node("content") == nil)
    key.kind = "string"
    key.value = Data(repeating: 0xff, count: Limits.dataCellMaxBytes + 1)
    view.rootView = RedisKeyDetail(key: key, readAt: Date())
    try await a923Until("the first section of the binary preview") { node("hex.0") != nil && node("more") != nil }
    #expect(node("hex.1") == nil)
    try #require(node("more")?.accessibilityPerformPress?() == true)
    try await a923Until("the final section of the binary preview") { node("more") == nil && node("hex.1") != nil }
}

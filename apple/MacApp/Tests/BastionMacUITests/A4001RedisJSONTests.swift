import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4001Key(_ source: String) -> BNRedisKey {
    .with {
        $0.request.key = Data([0, 0xff])
        $0.kind = "ReJSON-RL"
        $0.ttlMs = -1
        $0.value = Data(source.utf8)
    }
}

@Test func a4001_treeUsesStructuralPositionsForDuplicatesAndNeverReencodesTokens() throws {
    let source = #"{"n":9007199254740993,"n":[-0.00E+02,"\uD83C\uDFBF","\/",{},[]],"a\"b":false}"#
    let tree = RedisJSONTree(a4001Key(source))
    try #require(tree.display == .tree && tree.rows.count == 9)
    #expect(tree.visible(expanded: []).map(\.id) == [0])
    #expect(tree.visible(expanded: [0]).map(\.id) == [0, 1, 2, 8])
    #expect(tree.visible(expanded: [0, 2]).map(\.id) == Array(0...8))
    #expect(tree.rows.map(\.value) == ["{", "9007199254740993", "[", "-0.00E+02", #""\uD83C\uDFBF""#, #""\/""#, "{}", "[]", "false"])
    #expect(tree.rows.map(\.name) == [nil, #""n""#, #""n""#, "[0]", "[1]", "[2]", "[3]", "[4]", #""a\"b""#])
    #expect(tree.rows[0].children == 3 && tree.rows[2].children == 5)
    let unicode = "\"e\u{301}\""
    let text = try #require(RedisJSONTree(a4001Key(unicode)).rows.first?.value)
    #expect(text.utf8.elementsEqual(unicode.utf8))
    for value in ["{}", "[]", "null", "true", "42", "\"\""] {
        let single = RedisJSONTree(a4001Key(value))
        #expect(single.display == .tree && single.rows.map(\.value) == [value])
        #expect(single.rows.first?.children == 0)
    }
}

@Test func a4001_deepDocumentsUseIterativeFoldingAndFallbackOnlyForValidCompleteBytes() throws {
    let limit = Limits.dataSchemaObjectsMax
    let deep = String(repeating: "[", count: limit - 1) + "0" + String(repeating: "]", count: limit - 1)
    let exact = RedisJSONTree(a4001Key(deep))
    try #require(exact.display == .tree && exact.rows.count == limit)
    #expect(exact.visible(expanded: [0]).count == 2)
    #expect(exact.visible(expanded: Set(exact.rows.indices)).last?.depth == limit - 1)
    let tooMany = RedisJSONTree(a4001Key("[" + deep + "]"))
    #expect(tooMany.display == .text && tooMany.rows.isEmpty)
    let invalid = RedisJSONTree(a4001Key("[" + deep + ",]"))
    #expect(invalid.display == .unavailable && invalid.rows.isEmpty)
    var key = a4001Key("[]")
    key.value = Data([0xff])
    #expect(RedisJSONTree(key).display == .unavailable)
    key.value = Data(repeating: 32, count: Limits.dataCellFullMaxBytes)
    key.value.append(UInt8(ascii: "0"))
    #expect(RedisJSONTree(key).display == .unavailable)
    key = a4001Key("null")
    key.cut = true
    #expect(RedisJSONTree(key).display == .unavailable)
    key.cut = false
    key.kind = "string"
    #expect(RedisJSONTree(key).display == .unavailable)
}

@MainActor @Test func a4001_JSONFilterIsExplicitAndATypeChangeDiscardsTheSelectedKey() async throws {
    let f = A3997Fixture(kind: "string")
    try await f.visit { model, _ in
        let type = "ReJSON-RL"
        #expect(RedisBrowserModel.kinds.contains(type))
        #expect(RedisBrowserView.typeTitle(type) == "JSON")
        await f.wire.set { command in
            switch command.body {
            case .scanRedis(let read): .redisBatch(.with { $0.request = read; $0.keys = [f.key] })
            case .readRedisKey(let read):
                .redisKey(.with { $0.request = read; $0.ttlMs = -1; $0.kind = type; $0.value = Data("[0]".utf8) })
            default: nil
            }
        }
        model.closeDetail(revision: model.revision)
        model.setKind(type, revision: model.revision)
        #expect(model.canRun && model.keys.isEmpty && model.detail == nil)
        #expect(await f.wire.commands.count == 3)
        model.run(revision: model.revision)
        try await a923Until("filtered keys") { !model.busy }
        #expect(await f.wire.commands.last?.command.scanRedis.kind == type)
        model.open(f.key, revision: model.revision)
        try await a923Until("RedisJSON detail") { !model.busy }
        let key = try #require(model.detail)
        #expect(key.kind == type && key.value == Data("[0]".utf8) && !model.canReadEntries)
        #expect(await f.wire.commands.count == 5)
        let stale = model.revision
        model.setKind("list", revision: stale)
        model.open(f.key, revision: stale)
        #expect(model.detail == nil && model.keys.isEmpty && !model.busy)
        #expect(await f.wire.commands.count == 5)
    }
}

@MainActor @Test func a4001_mountedDocumentStartsAtTheRootAndSwitchingKeysResetsDisclosure() async throws {
    let app: NSObject = NSApplication.shared
    let setting = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: setting)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: setting)
    defer { _ = app.perform(set, with: NSNumber(value: previous), with: setting) }
    let size = NSSize(width: 314, height: 720)
    var key = a4001Key(#"{"n":[9007199254740993],"n":"\n"}"#)
    let view = NSHostingView(rootView: RedisKeyDetail(key: key, readAt: Date()))
    let window = host(view, size: size)
    defer { window.close() }

    func node(_ word: String) -> AnyObject? {
        view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [view]
        var seen = Set<ObjectIdentifier>()
        while let item = pending.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == "data.redis.json." + word { return item }
            pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    func value(_ word: String) -> String? {
        guard let item = node(word) else { return nil }
        let read: (() -> Any?)? = item.accessibilityValue
        return read?() as? String ?? item.accessibilityLabel?()
    }
    func press(_ word: String) async throws {
        try await a923Until("enabled \(word)") { node(word)?.isAccessibilityEnabled?() == true }
        try #require(node(word)?.accessibilityPerformPress?() == true)
    }

    try await a923Until("only the top level") { value("source") == "Read with JSON.GET" && node("toggle.1") != nil }
    #expect(node("value.2") == nil && value("value.3") == #""\n""#)
    try await press("toggle.1")
    try await a923Until("an exact number") { value("value.2") == "9007199254740993" }
    try await press("fold")
    try await a923Until("folded at the root") { node("toggle.0") != nil && node("toggle.1") == nil && node("value.2") == nil }
    try await press("open")
    try await a923Until("all children") { value("value.2") == "9007199254740993" }
    Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4001-tree.png")

    key.request.key = Data()
    view.rootView = RedisKeyDetail(key: key, readAt: Date())
    try await a923Until("an independent key") { node("toggle.1") != nil && node("value.2") == nil }
    let source = "[" + String(repeating: "1,", count: Limits.dataSchemaObjectsMax) + "0]"
    key = a4001Key(source)
    view.rootView = RedisKeyDetail(key: key, readAt: Date())
    try await a923Until("paged fallback") { node("limit") != nil && node("more") != nil && node("toggle.0") == nil }
    #expect(value("content") == RedisStringPreview.section(source, at: 0))
    try await press("more")
    try await a923Until("the original second section") { value("content") == RedisStringPreview.section(source, at: 1) }
    key.kind = "none"
    key.ttlMs = -2
    key.clearValue()
    view.rootView = RedisKeyDetail(key: key, readAt: Date())
    try await a923Until("no stale document") { node("source") == nil && node("content") == nil }
}

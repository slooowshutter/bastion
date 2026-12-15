import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func answer98(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
    guard case .readRedisEntries(let read)? = command.body else { return nil }
    var page = BNRedisEntries()
    page.request = read
    page.count = 2
    switch read.kind {
    case "hash":
        if read.cursor == 0 {
            page.nextCursor = 7
            page.entries = [.with { $0.field = Data(); $0.value = Data([0, 0xff]) }]
        } else {
            page.entries = [.with {
                $0.field = Data("résumé".utf8)
                $0.value = Data((String(repeating: "A", count: Limits.dataCellMaxBytes - 1) + "🎿 end").utf8)
            }]
        }
    case "set":
        page.count = 1
        if read.cursor == 0 { page.nextCursor = 11 }
        else { page.entries = [.with { $0.value = Data("Red".utf8) }] }
    case "list", "zset":
        page.entries = ["A", "B"].map { name in
            .with {
                $0.value = Data(name.utf8)
                if read.kind == "zset" { $0.score = name == "A" ? "-inf" : "9007199254740993" }
            }
        }
        if read.reverse { page.entries.reverse() }
    default:
        return nil
    }
    return .redisEntries(page)
}

@MainActor struct Scene98 {
    let model: RedisBrowserModel
    let view: NSView
    let wire: A923Host

    func requests() async -> [BNReadRedisEntries] {
        await wire.commands.compactMap {
            if case .readRedisEntries(let read)? = $0.command.body { read } else { nil }
        }
    }

    func node(_ word: String) -> AnyObject? {
        view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [view]
        var seen = Set<ObjectIdentifier>()
        while let node = pending.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == "data.redis.entries." + word { return node }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func value(_ word: String) -> String? {
        guard let item = node(word) else { return nil }
        let value: (() -> Any?)? = item.accessibilityValue
        return value?() as? String ?? item.accessibilityLabel?()
    }

    func press(_ word: String) async throws {
        try await a923Until("enabled \(word)") { self.node(word)?.isAccessibilityEnabled?() == true }
        try #require(node(word)?.accessibilityPerformPress?() == true)
    }
}

@MainActor func withCollection98(_ kind: String, _ test: @MainActor (Scene98) async throws -> Void) async throws {
    let app: NSObject = NSApplication.shared
    let setting = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: setting)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: setting)
    defer { _ = app.perform(set, with: NSNumber(value: previous), with: setting) }
    let fixture = A3997Fixture(kind: kind)
    try await fixture.visit { model, _ in
        await fixture.wire.set(answer: answer98)
        let view = NSHostingView(rootView: RedisBrowserView(model: model, close: { Issue.record("Unexpected navigation") })
            .buttonStyle(.plain))
        let window = host(view, size: NSSize(width: 316, height: 790))
        defer { window.close() }
        let scene = Scene98(model: model, view: view, wire: fixture.wire)
        try await a923Until("an explicit collection read") { scene.node("read") != nil }
        #expect(await scene.requests().isEmpty)
        try await test(scene)
    }
}

@MainActor @Test func a3998_narrowHashShowsEmptyAndBinaryBytesAndExpandsOnlyAnAlreadyReadValue() async throws {
    try await withCollection98("hash") { scene in
        #expect(scene.node("reverse") == nil && scene.node("value.0") == nil)
        try await scene.press("read")
        try await a923Until("a field with an empty name") { scene.value("field.0") == "\"\"" }
        #expect(scene.value("value.0") == "\\x00\\xFF")
        #expect(scene.node("field.1") == nil)
        #expect(await scene.requests().count == 1)
        try await scene.press("next")
        try await a923Until("a second field") { scene.value("field.1") == "résumé" }
        #expect(scene.node("next") == nil)
        #expect(scene.node("filter") != nil && scene.node("value.1.content") == nil)
        try await scene.press("value.1")
        try await scene.press("value.1.more")
        try await a923Until("the original scalar across sections") { scene.value("value.1.content") == "🎿 end" }
        #expect(await scene.requests().map(\.cursor) == [0, 7])
        Attachment.record(try Snapshotter.png(of: scene.view, size: scene.view.bounds.size, scale: 1), named: "a3998-hash.png")
    }
}

@MainActor @Test func a3998_changingOrderNeverReadsAndPositionsFollowTheActualListOrRanking() async throws {
    for kind in ["list", "zset"] {
        try await withCollection98(kind) { scene in
            try await scene.press("forward")
            try await scene.press("read")
            try await a923Until("the first item in ascending order") { scene.value("value.0") == "A" }
            #expect(scene.value("position.0") == (kind == "list" ? "Index 0" : "Rank 2"))
            if kind == "zset" { #expect(scene.value("score.0") == "-inf") }
            else { #expect(scene.node("score.0") == nil) }
            try await scene.press("reverse")
            try await a923Until("the old order is cleared") { scene.model.reverse && scene.node("value.0") == nil }
            #expect(await scene.requests().map(\.reverse) == [false])
            try await scene.press("read")
            try await a923Until("the last item first") { scene.value("value.0") == "B" }
            #expect(scene.value("position.0") == (kind == "list" ? "Index 1 · −1 from end" : "Rank 1"))
            #expect(await scene.requests().map(\.reverse) == [false, true])
            if kind == "zset" {
                #expect(scene.value("score.0") == "9007199254740993")
                #expect(scene.node("bar.0") != nil && scene.node("bar.1") == nil)
                Attachment.record(try Snapshotter.png(of: scene.view, size: scene.view.bounds.size, scale: 1), named: "a3998-ranked.png")
            }
        }
    }
}

@MainActor @Test func a3998_stopWaitingAndSparseSetPagesNeverImplyTheCollectionIsEmpty() async throws {
    try await withCollection98("set") { scene in
        await scene.wire.hold { if case .readRedisEntries? = $0.body { true } else { false } }
        try await scene.press("read")
        try await a923Until("the held page request") { await scene.requests().count == 1 }
        #expect(scene.node("reverse") == nil && scene.node("empty") == nil)
        try await scene.press("stop")
        await scene.wire.release()
        try await a923Until("the interrupted collection") { scene.node("error") != nil && scene.node("read") != nil }
        #expect(scene.model.entryCount == nil && scene.node("value.0") == nil)
        try await scene.press("read")
        try await a923Until("no entries in this page") { scene.node("empty") != nil && scene.node("next") != nil }
        try await scene.press("next")
        try await a923Until("the set member") { scene.value("value.0") == "Red" }
        #expect(scene.node("next") == nil && scene.node("empty") == nil)
        #expect(await scene.requests().map(\.cursor) == [0, 0, 11])
    }
}

@Test func a3998_filtersOnlyTheFieldAndExcludesInfinityFromTheBarScale() {
    let entries: [BNRedisEntry] = [
        .with { $0.field = Data("résumé".utf8); $0.score = "inf" },
        .with { $0.field = Data([0xff]); $0.value = Data("résumé".utf8); $0.score = "-4" },
        .with { $0.field = Data(); $0.score = "1" }
    ]
    #expect(RedisCollectionView.fields(entries, matching: " RÉSUMÉ ") == [0])
    #expect(RedisCollectionView.fields(entries, matching: "\\xff") == [1])
    #expect(RedisCollectionView.fields(entries, matching: "") == [0, 1, 2])
    #expect(RedisCollectionView.fields(entries, matching: "absent").isEmpty)
    #expect(RedisCollectionView.magnitude(entries) == 4)
    #expect(RedisCollectionView.position("list", index: 0, count: nil, reverse: true) == nil)
    #expect(RedisCollectionView.position("zset", index: 1, count: 1, reverse: false) == nil)
}

@MainActor @Test func a3998_fullValueInspectionOpensExactJSONWithoutAnotherRead() async throws {
    try await withCollection98("list") { scene in
        await scene.wire.set { command in
            guard case .readRedisEntries(let read)? = command.body else { return nil }
            return .redisEntries(.with {
                $0.request = read
                $0.count = 1
                $0.entries = [.with { $0.value = Data(#"{"n":9007199254740993}"#.utf8) }]
            })
        }
        try await scene.press("read")
        try await scene.press("value.0")
        try await a923Until("the selected value opens as JSON") {
            scene.value("value.0.content") == "{\n  \"n\": 9007199254740993\n}"
        }
        try await scene.press("value.0")
        try await a923Until("the full value closes") { scene.node("value.0.content") == nil }
        #expect(await scene.requests().count == 1)
    }
}

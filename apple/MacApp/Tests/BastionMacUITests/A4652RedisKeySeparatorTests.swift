import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4652_overlapsAndTrailingEmptyComponentsHaveExactRawFolders() {
    let split = RedisKeySeparator("::")
    let root = Data([0xff]) + Data("::".utf8)
    let first = root + Data(":x".utf8)
    let second = root + Data(":y".utf8)
    let names = [first, second, first, Data()]
    let tree = RedisKeyTree(keys: names, prefix: Data(), separator: split)
    #expect(tree.rows == [.key(Data()), .folder(root, count: 2)])
    #expect(split.folderLabel(root, under: Data()) == "\\xFF")
    #expect(split.components(of: first) == [Data([0xff]), Data(":x".utf8)])
    #expect(!split.isFolder(root + Data(":".utf8)))
    let empty = root + Data("::".utf8)
    #expect(split.components(of: empty) == [Data([0xff]), Data(), Data()])
    #expect(split.folderLabel(empty, under: root) == "\"\"")
    #expect(RedisKeyTree(keys: [empty], prefix: Data(), separator: split).rows == [.folder(empty, count: 1)])
    #expect(RedisKeyTree(keys: [empty], prefix: empty, separator: split).rows == [.key(empty)])

    var grid = RedisKeyGrid(separator: split)
    grid.move(to: root + Data(":".utf8))
    #expect(grid.prefix.isEmpty)
    grid.move(to: root)
    grid.select(.name)
    #expect(grid.rows(keys: names, measurements: [:]) == [.key(second), .key(first)])
    grid.regroup(RedisKeySeparator(""))
    grid.move(to: root)
    #expect(grid.prefix.isEmpty && grid.descending)
    #expect(RedisKeyTree(keys: names, prefix: Data(), separator: grid.separator).rows == [.key(Data()), .key(first), .key(second)])
}

@MainActor @Test func a4652_utf8SpellingAndBoundedSampleKeepEscapedExamplesAndMeasuredPrefixes() {
    let cluster = "👩‍💻"
    let limit = String(repeating: cluster, count: Limits.redisSeparatorMax)
    #expect(RedisKeySeparator(limit + "x").text == limit)
    let composed = RedisKeySeparator("é")
    let decomposed = RedisKeySeparator("e\u{301}")
    #expect(composed != decomposed)
    let name = Data("cafe\u{301}menu".utf8)
    #expect(composed.first(in: name) == nil && decomposed.first(in: name) != nil)
    let sample = (0..<Limits.dataQueryRowsMax).map { Data(String($0).utf8) }
    let outside = decomposed.sample(sample + [name])
    #expect(outside.count == Limits.dataQueryRowsMax && outside.matches == 0 && outside.example == sample.first)
    #expect(composed.sample([]).example == nil)
    let split = RedisKeySeparator("→")
    let binary = Data([0xff]) + Data("→→a\n→".utf8)
    let raw = Data([0xff]) + Data("→".utf8)
    let shown = split.sample([Data(), name, binary])
    #expect(shown.count == 3 && shown.matches == 1 && shown.example == binary)
    let example = split.example(binary)
    #expect(String(example.characters) == "\\xFF→→a\\n→")
    let highlights = example.runs.filter { $0.underlineStyle != nil }.map { String(example[$0.range].characters) }
    #expect(highlights.joined() == "→→→")
    let long = Data(repeating: 97, count: Limits.dataCellMaxBytes) + raw
    #expect(String(split.example(long).characters).hasSuffix("\\xFF→"))
    #expect(String(split.example(Data()).characters) == "\"\"")
    let size = BNRedisMeasurement.with { $0.kind = "hash"; $0.memoryBytes = 5 }
    let facts = [name: size, binary: size, raw: size]
    let grouped = RedisMemorySummary(facts, separator: split)
    #expect(grouped.prefixes.map(\.id) == [raw, Data()] && grouped.prefixes.first?.count == 2)
    let flat = RedisMemorySummary(facts, separator: .init(""))
    #expect(flat.prefixes.map(\.id) == [Data()] && flat.total == grouped.total)
}

@MainActor @Test func a4652_partialWalkIgnoresLateMeasurementsAndRetainedSplitControls() async throws {
    let fixture = A3997Fixture(kind: "string")
    let prefix = Data([0xff]) + Data("::".utf8)
    let inside = prefix + Data(":item".utf8)
    let added = Data("cafe\u{301}menu".utf8)
    try await fixture.visit { model, _ in
        let original = model.revision
        model.setSeparator("::", revision: original)
        #expect(model.detail == nil && model.keys == [fixture.key])
        #expect(model.revision != original && !model.busy)
        #expect(await fixture.wire.commands.count == 3)
        await fixture.wire.set { command in
            switch command.body {
            case .scanRedis(let scan):
                return .redisBatch(.with {
                    $0.request = scan
                    $0.keys = scan.cursor == 0 ? [Data(), inside, inside, prefix] : [prefix, added]
                    $0.nextCursor = scan.cursor == 0 ? 1 : 0
                })
            case .readRedisMetadata(let request):
                return .redisMetadata(.with {
                    $0.request = request
                    $0.rows = request.keys.map { _ in .with { $0.kind = "hash"; $0.ttlMs = -1 } }
                })
            default: return nil
            }
        }
        model.run(revision: model.revision)
        try await a923Until("first page") { !model.busy && model.canNext }
        let sample = model.separator.sample(model.keys)
        #expect(sample.matches == 2 && sample.count == 3 && sample.example == inside)
        model.measureFolder(prefix: prefix + Data(":".utf8), revision: model.revision) { true }
        #expect(!model.busy)
        await fixture.wire.hold { _ in true }
        model.measureFolder(prefix: prefix, revision: model.revision) { true }
        try await a923Until("folder read") { await fixture.wire.commands.count == 5 }
        #expect(await fixture.wire.commands.last?.command.readRedisMetadata.keys == [inside, prefix])
        let stale = model.revision
        let field = RedisKeySeparatorField(model: model, revision: stale).selection
        field.wrappedValue = "é"
        field.wrappedValue = "::"
        model.next(revision: stale)
        model.open(inside, revision: stale)
        model.measureFolder(prefix: prefix, revision: stale) { true }
        #expect(model.separator == RedisKeySeparator("é") && model.canNext && model.measureCount == 3)
        await fixture.wire.release()
        model.next(revision: model.revision)
        try await a923Until("second page after late reply") { !model.busy && !model.canNext }
        #expect(model.measurements.isEmpty && model.keys == [Data(), inside, prefix, added])
        #expect(model.separator.sample(model.keys).matches == 0)
        let retained = RedisKeySeparatorField(model: model, revision: model.revision).selection
        retained.wrappedValue = "e\u{301}"
        #expect(model.separator.sample(model.keys).matches == 1)
        model.select("", revision: model.revision)
        model.select(fixture.source, revision: model.revision)
        retained.wrappedValue = "!"
        #expect(model.separator.text == ":" && model.keys.isEmpty && model.selected?.sourceID == fixture.source)
        #expect(await fixture.wire.commands.count == 6)
    }
}

@MainActor @Test func a4652_narrowPreviewNavigatesTreeGridAndMemoryWithoutHiddenReads() async throws {
    let fixture = A3997Fixture(kind: "string")
    let names = ["kit→x", "kit→", "kit→x", "misc:one"].map { Data($0.utf8) }
    try await fixture.visit { model, _ in
        model.closeDetail(revision: model.revision)
        await fixture.wire.set { command in
            switch command.body {
            case .scanRedis(let scan):
                return .redisBatch(.with { $0.request = scan; $0.keys = names })
            case .readRedisKey(let request):
                return .redisKey(.with { $0.request = request; $0.kind = "string"; $0.ttlMs = -1; $0.value = Data() })
            case .readRedisMetadata(let request):
                return .redisMetadata(.with {
                    $0.request = request
                    $0.rows = request.keys.map { _ in .with { $0.kind = "string"; $0.ttlMs = -1; $0.memoryBytes = 7 } }
                })
            default: return nil
            }
        }
        model.run(revision: model.revision)
        try await a923Until("unique keys") { !model.busy && model.keys.count == 3 }
        let app: NSObject = NSApplication.shared
        let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = app.perform(set, with: NSNumber(value: true), with: field)
        defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
        let view = NSHostingView(rootView: RedisBrowserView(model: model) { Issue.record("Unexpected close") }.buttonStyle(.plain))
        let window = host(view, size: NSSize(width: 350, height: 760))
        defer { window.close() }

        @MainActor func node(_ id: String, _ text: String = "") -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [view]
            var seen = Set<ObjectIdentifier>()
            while let item = pending.popLast() {
                guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
                if item.accessibilityIdentifier?() == "data.redis." + id {
                    let read: (() -> Any?)? = item.accessibilityValue
                    if text.isEmpty || item.accessibilityLabel?()?.contains(text) == true
                        || (read?() as? String)?.contains(text) == true { return item }
                }
                pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        @MainActor func press(_ id: String, _ text: String = "") async throws {
            try await a35Until(id) { node(id, text)?.isAccessibilityEnabled?() == true }
            try #require(node(id, text)?.accessibilityPerformPress?() == true)
        }

        try await a35Until("default preview") {
            node("separator") != nil && node("separator.count", "1 of 3") != nil && node("separator.example") != nil
        }
        let frame = try #require(node("separator")?.accessibilityFrame?())
        #expect(frame.width > 0 && frame.width <= view.frame.width && !window.isVisible)
        try await press("folder", "misc, 1")
        try await a35Until("initial folder") { node("up") != nil }
        RedisKeySeparatorField(model: model, revision: model.revision).selection.wrappedValue = "→"
        try await a35Until("new preview at root") { node("separator.count", "2 of 3") != nil && node("up") == nil }
        try await press("folder", "kit, 2")
        try await press("key", "x")
        try await a35Until("exact hierarchy") { node("path", "kit  ›  x") != nil }
        #expect(model.detail?.request.key == names[0])
        try await press("keys")
        try await press("grid")
        try await press("grid.folder", "kit, 2 loaded")
        try await a35Until("same grid scope") { node("grid.count", "2 of 3") != nil && node("grid.key", "kit→x") != nil }
        #expect(await fixture.wire.commands.count == 5)
        try await press("measure")
        try await press("memory")
        try await press("memory.prefixes")
        try await press("memory.prefix", "kit→, 2 keys")
        try await a35Until("ranked keys") { node("memory.back") != nil }
        RedisKeySeparatorField(model: model, revision: model.revision).selection.wrappedValue = ""
        try await a35Until("flat grid") {
            node("separator.count", "0 of 3") != nil && node("grid.count", "3 of 3") != nil &&
                node("grid.path") == nil && node("grid.folder") == nil && node("memory.back") == nil
        }
        #expect(model.measurements.count == 3 && !model.busy)
        #expect(await fixture.wire.commands.count == 6)
    }
}

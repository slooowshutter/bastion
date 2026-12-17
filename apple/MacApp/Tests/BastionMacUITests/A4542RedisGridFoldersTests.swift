import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4542_scopedSortsUseRawNamesAndRetainUnknownSizesLast() {
    let composed = Data("é:".utf8), other = Data("e\u{301}:".utf8)
    let nested = composed + Data([255, 58, 58])
    let one = nested + Data([1]), two = nested + Data([2])
    let missing = nested + Data([3]), unknown = nested + Data([4])
    let names = [composed, nested, one, two, one, missing, unknown, other, Data("é".utf8), Data()]
    let facts: [Data: BNRedisMeasurement] = [
        one: .with { $0.kind = "list"; $0.ttlMs = -1; $0.memoryBytes = 17 },
        two: .with { $0.kind = "hash"; $0.ttlMs = 12; $0.memoryBytes = 0 },
        missing: .with { $0.kind = "none"; $0.ttlMs = -2 },
        unknown: .with { $0.kind = "set"; $0.ttlMs = -1 }
    ]
    var grid = RedisKeyGrid()
    let original = grid
    #expect(RedisKeyTree(keys: names, prefix: grid.prefix).folders.map(\.id) == [other, composed])
    grid.move(to: composed)
    let children = RedisKeyTree(keys: names, prefix: grid.prefix).folders
    #expect(children.map(\.id) == [nested])
    #expect(children.first?.count == 5)
    let outer = grid
    grid.move(to: nested)
    #expect(grid.parent == composed)
    #expect(grid.rows(keys: names, measurements: facts) == [nested, one, two, missing, unknown].map(RedisKeyTree.Row.key))
    grid.select(.memory)
    #expect(grid.rows(keys: names, measurements: facts) == [two, one, nested, missing, unknown].map(RedisKeyTree.Row.key))
    grid.select(.memory)
    #expect(grid.rows(keys: names, measurements: facts) == [one, two, nested, missing, unknown].map(RedisKeyTree.Row.key))
    grid.move(to: grid.parent)
    #expect(grid.prefix == composed && grid.column == .memory && grid.descending)
    #expect(grid.rows(keys: names, measurements: facts).count == 6)
    grid.move(to: Data())
    #expect(grid.rows(keys: names, measurements: facts).count == 9)

    var returned = outer
    returned.move(to: Data())
    #expect(returned != original)
    returned.move(to: composed)
    #expect(returned != outer)
    returned.move(to: other)
    #expect(returned.prefix == composed)
}

@MainActor @Test func a4542_railKeyboardNavigationIsBoundedInEitherLayout() {
    typealias Rail = RedisGridFolders<EmptyView>
    #expect(Rail.destination(.upArrow, from: 1, count: 3) == 0)
    #expect(Rail.destination(.leftArrow, from: 0, count: 3) == 0)
    #expect(Rail.destination(.rightArrow, from: 1, count: 3) == 2)
    #expect(Rail.destination(.downArrow, from: 2, count: 3) == 2)
    #expect(Rail.destination(.home, from: 1, count: 3) == 0)
    #expect(Rail.destination(.end, from: 0, count: 3) == 2)
    #expect(Rail.destination(.home, from: 0, count: 0) == nil)
    #expect(Rail.destination(.leftArrow, from: 1, count: 1) == nil)
}

@MainActor @Test func a4542_narrowGridScopesOnlyLoadedRowsAndForgetsThePreviousWalk() async throws {
    let fixture = A3997Fixture(kind: "hash")
    let names = ["cache:item:1", "cache:item:2", "cache:other", "cached:4"].map { Data($0.utf8) }
    try await fixture.visit { model, _ in
        model.closeDetail(revision: model.revision)
        await fixture.wire.set { command in
            switch command.body {
            case .scanRedis(let request):
                return .redisBatch(.with { $0.request = request; $0.keys = names })
            case .readRedisMetadata(let request):
                return .redisMetadata(.with {
                    $0.request = request
                    $0.rows = request.keys.map { _ in .with { $0.kind = "string"; $0.ttlMs = -1 } }
                })
            default: return nil
            }
        }
        model.run(revision: model.revision)
        try await a923Until("the folder sample") { !model.busy && model.keys == names }
        let initial = model.revision
        let app: NSObject = NSApplication.shared
        let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = app.perform(set, with: NSNumber(value: true), with: field)
        defer { _ = app.perform(set, with: NSNumber(value: previous), with: field) }
        let view = NSHostingView(rootView: RedisBrowserView(model: model) { Issue.record("Unexpected close") }.buttonStyle(.plain))
        let window = host(view, size: NSSize(width: 350, height: 760))
        defer { window.close() }

        @MainActor func node(_ name: String, _ text: String = "") -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [view]
            var seen = Set<ObjectIdentifier>()
            while let item = pending.popLast() {
                guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
                if item.accessibilityIdentifier?() == "data.redis." + name {
                    let read: (() -> Any?)? = item.accessibilityValue
                    if text.isEmpty || item.accessibilityLabel?()?.contains(text) == true
                        || (read?() as? String)?.contains(text) == true { return item }
                }
                pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        try await a35Until("default tree") { node("grid") != nil && node("folder") != nil }
        try #require(node("grid")?.accessibilityPerformPress?() == true)
        try await a35Until("two folders and the complete loaded list") {
            node("grid.folder", "cache, 3 loaded") != nil && node("grid.count", "4 of 4") != nil
        }
        let folder = try #require(node("grid.folder", "cache, 3 loaded"))
        let frame = try #require(folder.accessibilityFrame?())
        #expect(frame.width > 0 && frame.width <= view.frame.width)
        try #require(folder.accessibilityPerformPress?() == true)
        try await a35Until("child and scoped count") {
            node("grid.folder", "item, 2 loaded") != nil && node("grid.count", "3 of 4") != nil
        }
        try #require(node("grid.folder", "item, 2 loaded")?.accessibilityPerformPress?() == true)
        try await a35Until("full key names under the selected folder") {
            node("grid.key", "cache:item:1") != nil && node("grid.count", "2 of 4") != nil
        }
        #expect(node("grid.key", "cache:other") == nil && node("grid.key", "cached:4") == nil)
        #expect(node("grid.measureScope") != nil && node("grid.path", "cache:item:") != nil)
        try #require(node("grid.up")?.accessibilityPerformPress?() == true)
        try await a35Until("parent folder") { node("grid.count", "3 of 4") != nil }
        try #require(node("grid.all")?.accessibilityPerformPress?() == true)
        try await a35Until("All restores the root") {
            node("grid.path") == nil && node("grid.count", "4 of 4") != nil && node("grid.folder", "cache, 3 loaded") != nil
        }
        try #require(node("grid.folder", "cache, 3 loaded")?.accessibilityPerformPress?() == true)
        try await a35Until("scope restored") { node("grid.measureScope") != nil }
        #expect(model.revision == initial && !window.isVisible)
        #expect(await fixture.wire.commands.count == 4)
        try #require(node("measure")?.accessibilityPerformPress?() == true)
        try await a35Until("the explicit measure covers the loaded scan") {
            !model.busy && model.measurements.count == names.count && node("grid.count", "3 of 4") != nil
        }
        let sent = await fixture.wire.commands
        #expect(sent.count == 5 && sent.last?.command.readRedisMetadata.keys == names)
        try #require(node("run")?.accessibilityPerformPress?() == true)
        try await a35Until("the next walk starts at All even with identical names") {
            !model.busy && model.measurements.isEmpty && node("grid.count", "4 of 4") != nil && node("grid.path") == nil
        }
        #expect(await fixture.wire.commands.count == 6)
    }
}

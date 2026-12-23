import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4580Reply(_ command: BNCommand, missing: Data? = nil) -> BNCommandResult.OneOf_Result? {
    guard case .readRedisMetadata(let request) = command.body else { return nil }
    return .redisMetadata(.with {
        $0.request = request
        $0.rows = request.keys.map { key in
            .with {
                $0.kind = key == missing ? "none" : "hash"
                $0.ttlMs = key == missing ? -2 : -1
            }
        }
    })
}

@MainActor @Test func a4580_narrowGridMeasuresOnlyVisibleFolderThenGlobalMeasureContinues() async throws {
    let fixture = A3997Fixture(kind: "string")
    let prefix = Data("cache:job:".utf8)
    let gone = prefix + Data([0xff])
    let large = prefix + Data(repeating: 1, count: Limits.dataCellMaxBytes)
    let nested = prefix + Data("a:1".utf8)
    let outside = [Data("cache:other".utf8), Data("cached:job:1".utf8), Data()]
    let names = [outside[0], gone, outside[1], large, nested, outside[2], prefix, nested]
    try await fixture.visit { model, _ in
        model.closeDetail(revision: model.revision)
        await fixture.wire.set { command in
            guard case .scanRedis(let scan) = command.body else { return a4580Reply(command, missing: gone) }
            return .redisBatch(.with { $0.request = scan; $0.keys = names })
        }
        model.run(revision: model.revision)
        try await a923Until("folder sample") { !model.busy && model.keys.count == names.count - 1 }

        let app: NSObject = NSApplication.shared
        let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = app.perform(set, with: NSNumber(value: true), with: field)
        defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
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

        try await a35Until("tree") { node("grid") != nil }
        try #require(node("grid")?.accessibilityPerformPress?() == true)
        try await a35Until("all loaded folders") { node("grid.folder", "cache, 5 loaded") != nil }
        #expect(node("grid.measure") == nil)
        try #require(node("grid.folder", "cache, 5 loaded")?.accessibilityPerformPress?() == true)
        try await a35Until("nested folder") { node("grid.folder", "job, 4 loaded") != nil }
        try #require(node("grid.folder", "job, 4 loaded")?.accessibilityPerformPress?() == true)
        try await a35Until("folder coverage") {
            node("grid.summary", "3 unmeasured") != nil && node("grid.summary", "1 too long") != nil
                && node("grid.measureScope") != nil && node("grid.measure", "Measure this folder") != nil
        }
        let frame = try #require(node("grid.measure")?.accessibilityFrame?())
        #expect(frame.width > 0 && frame.width <= view.frame.width && !window.isVisible)
        #expect(await fixture.wire.commands.count == 4)
        try #require(node("grid.measure")?.accessibilityPerformPress?() == true)
        try await a35Until("folder only") {
            !model.busy && node("grid.summary", "Hash 2") != nil && node("grid.summary", "1 missing at read") != nil
                && node("grid.measure") == nil && node("measure") != nil
        }
        #expect(await fixture.wire.commands.last?.command.readRedisMetadata.keys == [gone, nested, prefix])
        #expect(model.measureCount == outside.count && model.missingKeys == [gone])
        try #require(node("measure")?.accessibilityPerformPress?() == true)
        try await a923Until("remaining names in scan order") { !model.busy && model.measureCount == 0 }
        let commands = await fixture.wire.commands
        #expect(commands.count == 6 && commands.last?.command.readRedisMetadata.keys == outside)
        #expect(model.measurements[large] == nil)
    }
}

@MainActor @Test func a4580_binaryFolderIgnoresStaleVisitsAndStopsAtOnePage() async throws {
    let fixture = A3997Fixture(kind: "hash")
    let prefix = Data([0xff, 0, 58])
    let names = (0...Limits.dataPageRows).map { prefix + Data(String($0).utf8) }
    let other = Data([0xff, 0, 1, 58])
    try await fixture.visit { model, _ in
        model.closeDetail(revision: model.revision)
        await fixture.wire.set { command in
            guard case .scanRedis(let scan) = command.body else { return a4580Reply(command) }
            return .redisBatch(.with { $0.request = scan; $0.keys = [other] + names })
        }
        let stale = model.revision
        model.run(revision: stale)
        try await a923Until("binary folder") { !model.busy }
        let initial = model.revision
        model.measureFolder(prefix: prefix, revision: stale) { true }
        model.measureFolder(prefix: Data(), revision: initial) { true }
        model.measureFolder(prefix: Data([0xff]), revision: initial) { true }
        model.measureFolder(prefix: prefix, revision: initial) { false }
        #expect(!model.busy && model.revision == initial)
        #expect(await fixture.wire.commands.count == 4)

        let grid = Shared(RedisKeyGrid())
        grid.change { $0.move(to: prefix) }
        let displayed = grid.value
        await fixture.wire.hold { _ in true }
        model.measureFolder(prefix: prefix, revision: initial) { grid.value == displayed }
        model.measureFolder(prefix: prefix, revision: initial) { true }
        try await a923Until("held folder measurement") { await fixture.wire.commands.count == 5 }
        grid.change { $0.move(to: Data()); $0.move(to: prefix) }
        await fixture.wire.release()
        try await a923Until("previous folder visit rejected") { !model.busy }
        #expect(model.measurements.isEmpty && model.keys == [other] + names)
        model.measureFolder(prefix: prefix, revision: model.revision) { true }
        try await a923Until("verified visit") { !model.busy && model.measurements.count == Limits.dataPageRows }
        let commands = await fixture.wire.commands
        #expect(commands.count == 6 && commands.last?.command.readRedisMetadata.keys == Array(names.prefix(Limits.dataPageRows)))
        #expect(model.measureCount == 2)
    }
}

@MainActor @Test func a4580_folderFitsTheExactSerializedBudgetWithoutChangingTheGlobalBatchOnStop() async throws {
    let fixture = A3997Fixture(kind: "hash")
    let prefix = Data("wide:".utf8)
    let count = Limits.dataResultBytes / Limits.dataCellMaxBytes
    let names = (0..<count).map { index -> Data in
        var key = prefix + Data(String(index).utf8)
        key.append(Data(repeating: 0xfe, count: Limits.dataCellMaxBytes - key.count))
        return key
    }
    try await fixture.visit { model, _ in
        model.closeDetail(revision: model.revision)
        await fixture.wire.set { command in
            guard case .scanRedis(let scan) = command.body else { return a4580Reply(command) }
            return .redisBatch(.with {
                $0.request = scan
                if scan.cursor == 0 { $0.keys = Array(names.prefix(count / 2)); $0.nextCursor = 1 }
                else { $0.keys = Array(names.dropFirst(count / 2)) }
            })
        }
        model.run(revision: model.revision)
        try await a923Until("first scan") { !model.busy }
        model.next(revision: model.revision)
        try await a923Until("whole folder") { !model.busy && model.keys == names }
        let planned = model.measureCount
        try #require(planned > 0 && planned < count)
        await fixture.wire.hold { _ in true }
        model.measureFolder(prefix: prefix, revision: model.revision) { true }
        try await a923Until("first bounded folder batch") { await fixture.wire.commands.count == 6 }
        var request = try #require(await fixture.wire.commands.last?.command.readRedisMetadata)
        #expect(request.keys == Array(names.prefix(planned)))
        #expect(try request.serializedData().count <= Limits.dataResultBytes)
        request.keys.append(names[planned])
        #expect(try request.serializedData().count > Limits.dataResultBytes)
        model.stop(revision: model.revision)
        await fixture.wire.release()
        #expect(model.measureCount == planned && model.measurements.isEmpty && model.keys == names)
    }
}

import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private let a4163JSON = #"{"n":[9007199254740993123456789],"n":"\u0061","e":1.2300e+009}"#

@Test func a4163_sqlAndRedisPreserveIdenticalTokensAndBounds() {
    let bytes = Data(a4163JSON.utf8)
    let tree = RedisJSONTree(bytes: bytes)
    #expect(tree.rows.compactMap(\.name) == [#""n""#, "[0]", #""n""#, #""e""#])
    #expect(tree.rows.map(\.value) == ["{", "[", "9007199254740993123456789", #""\u0061""#, "1.2300e+009"])
    let key = BNRedisKey.with { $0.kind = "ReJSON-RL"; $0.ttlMs = -1; $0.value = bytes }
    #expect(RedisJSONTree(key).rows.map(\.value) == tree.rows.map(\.value))
    var cut = key
    cut.cut = true
    #expect(RedisJSONTree(cut).display == .unavailable)
    let full = "[" + String(repeating: "1,", count: Limits.dataSchemaObjectsMax) + "0]"
    let over = RedisJSONTree(bytes: Data(full.utf8))
    #expect(over.rows.isEmpty && over.display == .text)
    #expect(RedisJSONTree(bytes: Data((full + "]").utf8)).display == .unavailable)
    let tooLong = String(repeating: " ", count: Limits.dataCellFullMaxBytes) + "1"
    #expect(RedisJSONTree(bytes: Data(tooLong.utf8)).display == .unavailable)
}

@MainActor private func a4163Inspector(
    _ spy: DataRequests, _ body: @MainActor (@MainActor (String) -> AnyObject?) async throws -> Void
) async throws {
    let app: NSObject = NSApplication.shared
    let setting = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: setting)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: setting)
    defer { _ = app.perform(set, with: NSNumber(value: previous), with: setting) }
    let view = NSHostingView(rootView: DataCellInspector(model: spy.model).buttonStyle(.plain))
    let window = host(view, size: NSSize(width: 300, height: 680))
    defer { window.close() }

    try await body { suffix in
        let identifier = suffix == "showAll" ? "data.showAll" : "data.cell.json." + suffix
        view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [view]
        var seen = Set<ObjectIdentifier>()
        while let item = pending.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == identifier { return item }
            pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    #expect(!window.isVisible)
}

@MainActor @Test func a4163_changesPresentationWithoutModifyingRowsOrKeepingStaleDisclosure() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    var rows = try #require(model.rows)
    let col = try #require(rows.columns.firstIndex { $0.name == "preferences" })
    rows.rows[0].cells[col] = .with { $0.text = a4163JSON; $0.bytes = UInt64(a4163JSON.utf8.count) }
    model.rows = rows
    model.selectCell(row: 0, column: col)
    spy.bodies.removeAll()
    try await a4163Inspector(spy) { node in
        @MainActor func value(_ suffix: String) -> String? {
            guard let item = node(suffix) else { return nil }
            let read: (() -> Any?)? = item.accessibilityValue
            return read?() as? String ?? item.accessibilityLabel?()
        }
        try await spy.wait { value("content")?.contains("1.2300e+009") == true }
        try #require(node("fields")?.accessibilityPerformPress?() == true)
        try await spy.wait { node("toggle.1") != nil && value("value.3") == #""\u0061""# }
        #expect(node("value.2") == nil && value("field.1") == value("field.3"))
        try #require(node("toggle.1")?.accessibilityPerformPress?() == true)
        try await spy.wait { value("value.2") == "9007199254740993123456789" }
        try #require(node("document")?.accessibilityPerformPress?() == true)
        try await spy.wait { node("toggle.1") == nil && value("content")?.contains("9007199254740993123456789") == true }
        try #require(node("fields")?.accessibilityPerformPress?() == true)
        try await spy.wait { node("open") != nil }
        model.selectCell(row: 1, column: col)
        try await spy.wait { node("open") == nil && value("content")?.contains("dailySummary") == true }
        model.selectCell(row: 1, column: 0)
        try await spy.wait { node("fields") == nil && node("content") == nil }
        #expect(model.rows == rows)
        model.selectCell(row: 0, column: col)
        try await spy.wait { node("fields") != nil }
        model.selectedID = DataSample.sqlite.connectionID
        try await spy.wait { node("fields") == nil && node("content") == nil }
        #expect(spy.bodies.isEmpty)
    }
}

@MainActor @Test func a4163_invalidAndPartialValuesNeverBecomeFieldsBeforeExplicitShowAll() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    var rows = try #require(model.rows)
    let col = try #require(rows.columns.firstIndex { $0.name == "preferences" })
    rows.rows[0].cells[col] = .with { $0.text = "{"; $0.bytes = 1 }
    rows.rows[1].cells[col] = .with { $0.text = "{}"; $0.bytes = UInt64(Limits.dataCellMaxBytes + 1); $0.cut = true }
    model.rows = rows
    model.selectCell(row: 0, column: col)
    spy.bodies.removeAll()
    try await a4163Inspector(spy) { node in
        try await spy.wait { node("invalid") != nil && node("fields") == nil }
        model.selectCell(row: 1, column: col)
        try await spy.wait { node("showAll") != nil && node("invalid") == nil }
        #expect(node("fields") == nil && spy.bodies.isEmpty)
        try #require(node("showAll")?.accessibilityPerformPress?() == true)
        try await spy.wait { !model.busy && node("fields") != nil && node("showAll") == nil }
        try #require(spy.bodies.count == 1)
        guard case .readDataCell(let request) = spy.bodies[0] else { Issue.record("Expected explicit Show all"); return }
        #expect(request.column == "preferences" && model.rows == rows)
    }
}

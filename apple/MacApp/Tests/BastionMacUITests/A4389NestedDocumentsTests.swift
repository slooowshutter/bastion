import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4389Cell(_ value: String) -> BNDataCell {
    .with { $0.text = value; $0.bytes = UInt64(value.utf8.count) }
}

@Test func a4389_eachParentCountsOnlyItsOwnObjectsAndArraysStayLeaves() throws {
    let shape = try DataJSONShape([
        #"{"a.b":{"n":1,"list":[{"unlisted":{"leaf":1}}],"after":true},"a":{"b":{"n":"other"}}}"#,
        #"{"a\u002eb":{"n":null}}"#, #"{"a.b":{}}"#, #"{"a.b":null}"#, #"{"a.b":[{"n":1}]}"#, "{}",
        #"{"a.b":{"n":true,"deep":[{"x":2,"\u0078":3}]}}"#,
        #"{"a.b":{"first":true,"later":{"deep":"\u005bmasked\u005d"}}}"#
    ].map(a4389Cell))
    #expect(shape.omitted == [.duplicate: 1, .masked: 1])
    #expect(shape.fields.map(\.name) == ["a.b", "a"])
    let dotted = try #require(shape.fields.first?.children)
    let outer = try #require(shape.fields.last?.children)
    let nested = try #require(shape.groups[outer].fields.first?.children)
    #expect(shape.path(to: dotted) == #"$["a.b"]"#)
    #expect(shape.path(to: nested) == #"$["a"]["b"]"# && shape.groups[nested].parent == outer)
    #expect(shape.groups[nested].fields.first?.rows[.string] == [0])
    let group = shape.groups[dotted]
    #expect(group.documents == [0, 1, 2] && group.fields.map(\.name) == ["n", "list", "after"])
    let number = try #require(group.fields.first)
    #expect(number.mixed && number.rows[.number] == [0] && number.rows[.null] == [1])
    #expect(number.matches(.missing, in: group.documents) == [2])
    #expect(group.fields.first(where: { $0.name == "list" })?.children == nil && shape.groups.count == 4)
}

@Test func a4389_escapedObjectPathsPreserveDecodedBytesAndFirstSeenOrder() throws {
    let shape = try DataJSONShape([
        a4389Cell(#"{"a\"\\":{"é":{},"e\u0301":{}}}"#),
        a4389Cell(#"{"a\"\\":{"\u00e9":{"x":false}}}"#)
    ])
    let parent = try #require(shape.fields.first?.children)
    let fields = shape.groups[parent].fields
    #expect(fields.map { Data($0.name.utf8) } == [Data("é".utf8), Data("e\u{301}".utf8)])
    let first = try #require(fields.first?.children)
    let last = try #require(fields.last?.children)
    #expect(shape.path(to: first).utf8.elementsEqual(#"$["a\"\\"]["é"]"#.utf8))
    #expect(shape.groups[first].documents == [0, 1] && shape.groups[first].fields.first?.rows[.boolean] == [1])
    #expect(shape.groups[last].documents == [0] && shape.groups[last].fields.isEmpty)
}

@Test func a4389_deepObjectsUseTheExistingSharedNodeBudget() throws {
    let start = #"{"a":"#
    let depth = min((Limits.dataCellMaxBytes - 2) / (start.utf8.count + 1), Limits.dataSchemaObjectsMax - 1)
    let cell = a4389Cell(String(repeating: start, count: depth) + "{}" + String(repeating: "}", count: depth))
    let sample = try DataJSONShape([cell])
    try #require(sample.groups.count == depth + 1)
    #expect(sample.path(to: depth) == "$" + String(repeating: #"["a"]"#, count: depth))
    let over = Limits.dataSchemaObjectsMax / (depth + 1) + 1
    #expect(throws: DataJSONShape.Failure.limit) { try DataJSONShape(Array(repeating: cell, count: over)) }
}

@MainActor @Test func a4389_drillAndBackRevalidateBeforeShowingChildrenAndRevealingAMissingField() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let spy = DataRequests()
    let model = spy.model
    model.connections = [DataSample.local]
    try await spy.opened()
    var rows = try #require(model.rows)
    let col = try #require(rows.columns.firstIndex { $0.name == "preferences" })
    let last = rows.rows.count - 1
    try #require(last > 2)
    rows.more = false
    for i in rows.rows.indices {
        let text = switch i {
        case 0: #"{"order":{"cost":10}}"#
        case 1: #"{"order":{"cost":null}}"#
        case 2: #"{"order":[]}"#
        case last: #"{"order":{}}"#
        default: "{}"
        }
        rows.rows[i].cells[col] = a4389Cell(text)
    }
    model.rows = rows
    model.selectCell(row: 0, column: col)
    let server = A923Host()
    let link = try await a923Connect(server)
    model.explainConnection = { link }
    spy.bodies.removeAll()
    do {
        let root = NSHostingView(rootView: DataBrowserView(model: model))
        let window = host(root, size: NSSize(width: 960, height: 710))
        defer { window.close() }
        let grid = try #require(find(root, "data.grid.keys") as? DataGridKeys)
        @MainActor func node(_ name: String) -> AnyObject? {
            root.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [root]
            var seen = Set<ObjectIdentifier>()
            while let item = stack.popLast() {
                guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
                if item.accessibilityIdentifier?() == "data.shape." + name { return item }
                stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        @MainActor func press(_ name: String) async throws {
            try await spy.wait { node(name)?.isAccessibilityEnabled?() == true }
            try #require(node(name)?.accessibilityPerformPress?() == true)
        }
        try await press("analyze")
        try await press("open.0")
        try await spy.wait { node("path") != nil && node("0.null") != nil }
        #expect(node("mixed.0") != nil && node("0.array") == nil)
        try await press("back")
        try await spy.wait { node("summary") != nil && node("path") == nil }
        model.explainConnection = { nil }
        try await press("open.0")
        try await spy.wait { node("message") != nil }
        #expect(node("path") == nil && model.rowIndex == 0)
        model.explainConnection = { link }
        try await press("analyze")
        try await press("open.0")
        try await spy.wait { node("path") != nil }
        try await press("0.missing")
        let target = "0.missing.row.\(last)"
        try await spy.wait { node(target) != nil }
        #expect(node("0.missing.row.1") == nil && node("0.missing.row.2") == nil)
        let stale = try #require(node(target))
        model.selectCell(row: 1, column: col)
        _ = stale.accessibilityPerformPress?()
        try await spy.wait { node("analyze") != nil && node("path") == nil }
        #expect(model.rowIndex == 1)
        try await press("analyze")
        try await press("open.0")
        try await spy.wait { node("path") != nil }
        try await press("0.missing")
        try await press(target)
        try await spy.wait {
            node("path") == nil && model.rowIndex == last && grid.visibleRect.contains(DataGridKeys.cellRect(row: last, column: col))
        }
        #expect(model.columnIndex == col && model.selectedRows == IndexSet(integer: last) && !window.isVisible)
        #expect(spy.bodies.isEmpty)
        #expect(await server.commands.isEmpty)
    } catch {
        await link.stop()
        throw error
    }
    await link.stop()
}

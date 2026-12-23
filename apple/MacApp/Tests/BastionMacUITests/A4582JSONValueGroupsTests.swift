import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4582Cell(_ text: String) -> BNDataCell {
    .with { $0.text = text; $0.bytes = UInt64(text.utf8.count) }
}

@Test func a4582_groupsByExactTypedScalarAndOrdersTiesByFirstOccurrence() throws {
    let sample = try DataJSONShape([
        #"{"v":"é"}"#, #"{"v":1.0}"#, #"{"v":"e\u0301"}"#, #"{"v":"\u00e9"}"#,
        #"{"v":1}"#, #"{"v":"1"}"#, #"{"v":true}"#, #"{"v":1}"#, #"{"v":false}"#,
        #"{"v":9007199254740993}"#, #"{"v":9007199254740992}"#, #"{"v":1.0}"#, #"{"v":1}"#
    ].map(a4582Cell))
    let field = try #require(sample.fields.first)
    #expect(field.scalarCount == 13)
    #expect(field.frequencySummary == "9 distinct values")
    #expect(field.frequencies.map(\.kind) == [
        .number, .string, .number, .string, .string, .boolean, .boolean, .number, .number
    ])
    #expect(field.frequencies.map { Array($0.rows) } == [
        [4, 7, 12], [0, 3], [1, 11], [2], [5], [6], [8], [9], [10]
    ])
    #expect(!String(reflecting: sample).contains("9007199254740993"))
}

@Test func a4582_onlyEligibleParentsContributeAndMissingNeverBecomesAValue() throws {
    var cells = [
        #"{"a":{"x":true,"y":1,"z":null,"single":"one"}}"#,
        #"{"a":{"x":true,"y":"1","z":[]}}"#,
        #"{"a":{"x":false,"\u0078":true}}"#,
        #"{"a":{"x":null}}"#, #"{"a":{}}"#, #"{"a":[{"x":false}]}"#, #"{"a":{"x":"[masked]"}}"#
    ].map(a4582Cell)
    cells.append(.with { $0.isNull = true })
    cells.append(.with { $0.cut = true })
    let sample = try DataJSONShape(cells)
    #expect(sample.omitted == [.sqlNull: 1, .cut: 1, .masked: 1, .duplicate: 1])
    let child = try #require(sample.fields.first?.children)
    let group = sample.groups[child]
    #expect(Array(group.documents) == [0, 1, 3, 4])
    #expect(group.fields.map(\.frequencySummary) == [
        "All 2 values match", "All 2 values are distinct", nil, "Only one value to compare"
    ])
    let x = try #require(group.fields.first)
    #expect(x.frequencies.first?.rows == IndexSet([0, 1]))
    #expect(x.matches(.null, in: group.documents) == IndexSet(integer: 3))
    #expect(x.matches(.missing, in: group.documents) == IndexSet(integer: 4))
}

@Test func a4582_differentFrequenciesCannotChangeTheApprovedAggregateAttachment() throws {
    func report(_ words: [String]) throws -> String {
        let shape = try DataJSONShape(words.map { a4582Cell(#"{"field":"\#($0)"}"#) })
        #expect(!String(reflecting: shape).contains("violet"))
        return try DataAgentFile(shape: shape, group: 0, filtered: false, more: true).text
    }
    let first = try report(["violet", "violet", "violet"])
    let second = try report(["violet", "blue", "green"])
    #expect(first == second)
    #expect(!first.contains("violet"))
}

@MainActor @Test func a4582_accessibleFrequencyRechecksItsVisitAndInspectsOnlyAMatchingRow() async throws {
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
    let cells = [#"{"v":"violet"}"#, #"{"v":"green"}"#, "{}", #"{"v":"violet"}"#]
    try #require(rows.rows.count >= cells.count)
    rows.rows = Array(rows.rows.prefix(cells.count))
    for (row, value) in cells.enumerated() { rows.rows[row].cells[col] = a4582Cell(value) }
    model.rows = rows
    model.selectCell(row: 0, column: col)
    let server = A923Host()
    let connection = try await a923Connect(server)
    model.explainConnection = { connection }
    spy.bodies.removeAll()
    do {
        let root = NSHostingView(rootView: DataCellInspector(model: model).buttonStyle(.plain))
        let window = host(root, size: NSSize(width: 300, height: 1100))
        defer { window.close() }
        @MainActor func node(_ id: String) -> AnyObject? {
            root.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [root]
            var seen = [ObjectIdentifier: AnyObject]()
            while let item = stack.popLast() {
                guard seen.updateValue(item, forKey: ObjectIdentifier(item)) == nil else { continue }
                if item.accessibilityIdentifier?() == "data.shape." + id { return item }
                stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        @MainActor func press(_ id: String) async throws {
            try await spy.wait { node(id)?.isAccessibilityEnabled?() == true }
            try #require(node(id)?.accessibilityPerformPress?() == true)
        }
        @MainActor func reveal() async throws {
            try await press("analyze")
            try await press("values.0")
            try await press("values.0.0")
            try await spy.wait { node("values.0.0.row.3") != nil }
        }
        try await reveal()
        #expect(node("values.0.0")?.accessibilityLabel?() == "Group 1 · String, 2 of 3 values")
        #expect(node("values.0.0.row.0") != nil)
        #expect(node("values.0.0.row.1") == nil && node("values.0.0.row.2") == nil)
        let oldRow = try #require(node("values.0.0.row.3"))
        model.selectCell(row: 1, column: col)
        _ = oldRow.accessibilityPerformPress?()
        try await spy.wait { node("analyze") != nil && node("values.0") == nil }
        #expect(model.rowIndex == 1)
        try await reveal()
        model.explainConnection = { nil }
        try await press("values.0.0.row.3")
        try await spy.wait { node("message") != nil && node("values.0") == nil }
        #expect(model.rowIndex == 1)
        model.explainConnection = { connection }
        try await reveal()
        try await press("values.0.0.row.3")
        try await spy.wait { model.rowIndex == 3 && node("values.0") == nil }
        #expect(model.columnIndex == col && !window.isVisible)
        #expect(spy.bodies.isEmpty)
        #expect(await server.commands.isEmpty)
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}

import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4164Value(_ text: String) -> BNDataCell {
    .with { $0.text = text; $0.bytes = UInt64(text.utf8.count) }
}

@Test func a4164_countsOnlyCompleteUnambiguousDocumentsAndDistinguishesMissingFromNull() throws {
    let source = [
        #"{"é":true,"e\u0301":true,"n":1,"nested":{"a":1},"tags":[]}"#,
        #"{"\u00e9":true,"\u006e":"three","nested":[{"a":1},{"a":2}]}"#,
        #"{"n":null}"#, "{}", #"[1]"#, "{", #"{"n":true,"\u006e":null}"#,
        #"{"n":[{"a":1,"a":"two"}]}"#, #"{"n":"[omitted]"}"#, #"{"n":"\u005bmasked\u005d"}"#
    ]
    var cells = source.map(a4164Value)
    cells.append(.with { $0.isNull = true })
    cells.append(.with { $0.cut = true; $0.text = "{}" })
    let shape = try DataJSONShape(cells)
    #expect(shape.total == cells.count)
    #expect(shape.documents == IndexSet(integersIn: 0..<4))
    #expect(shape.omitted == [.sqlNull: 1, .invalid: 1, .nonobject: 1, .cut: 1, .masked: 2, .duplicate: 2])
    let names = ["é", "e\u{301}", "n", "nested", "tags"]
    #expect(shape.fields.map { Data($0.name.utf8) } == names.map { Data($0.utf8) })
    let number = try #require(shape.fields.first { $0.name == "n" })
    #expect(number.mixed && number.rows[.number] == [0] && number.rows[.string] == [1])
    #expect(number.rows[.null] == [2] && number.matches(.missing, in: shape.documents) == [3])
    try #require(shape.fields.count == names.count)
    #expect(shape.fields[0].rows[.boolean] == [0, 1] && shape.fields[1].rows[.boolean] == [0])
    #expect(shape.fields[3].rows[.object] == [0] && shape.fields[3].rows[.array] == [1])
    #expect(!shape.fields[4].mixed && shape.fields[4].rows[.array] == [0])
}

@Test func a4164_failsClosedOnExtraRowsBytesOrNodesWithoutReportingPartialTotals() throws {
    let maximum = Array(repeating: a4164Value("{}"), count: Limits.dataPageRows)
    let accepted = try DataJSONShape(maximum)
    #expect(accepted.documents.count == Limits.dataPageRows && accepted.fields.isEmpty)
    #expect(throws: DataJSONShape.Failure.limit) { try DataJSONShape(maximum + [a4164Value("{}")]) }
    let long = String(repeating: " ", count: Limits.dataCellMaxBytes - 2) + "{}"
    let many = Array(repeating: a4164Value(long), count: Limits.dataResultBytes / Limits.dataCellMaxBytes + 1)
    #expect(throws: DataJSONShape.Failure.limit) { try DataJSONShape(many) }
    let count = Limits.dataCellMaxBytes / 4
    let deep = a4164Value("{\"a\":[" + String(repeating: "1,", count: count) + "0]}")
    #expect(throws: DataJSONShape.Failure.limit) {
        try DataJSONShape(Array(repeating: deep, count: Limits.dataSchemaObjectsMax / count + 1))
    }
}

@MainActor private func a4164Visit(_ body: @MainActor (DataRequests, Int) async throws -> Void) async throws {
    let spy = DataRequests()
    let model = spy.model
    model.connections = [DataSample.local]
    try await spy.opened()
    var result = try #require(model.rows)
    let col = try #require(result.columns.firstIndex { $0.name == "preferences" })
    let documents = [#"{"n":1}"#, #"{"n":null}"#, "{}", #"{"n":"four"}"#]
    result.rows = Array(result.rows.prefix(documents.count))
    for (row, value) in documents.enumerated() {
        result.rows[row].cells[col] = a4164Value(value)
        result.rows[row].cells[0] = a4164Value("Not a document")
    }
    model.rows = result
    model.selectCell(row: 0, column: col)
    let server = A923Host()
    let link = try await a923Connect(server)
    model.explainConnection = { link }
    spy.bodies.removeAll()
    do {
        try await body(spy, col)
        #expect(spy.bodies.isEmpty)
        #expect(await server.commands.isEmpty)
    } catch {
        await link.stop()
        throw error
    }
    await link.stop()
}

@MainActor @Test func a4164_noJumpAfterLeavingAndRevisitingTheCellReplacingRowsOrChangingTarget() async throws {
    try await a4164Visit { spy, col in
        let model = spy.model
        @MainActor func report() async throws -> DataJSONShape.Report {
            let from = try #require(model.documentSource)
            return try await DataJSONShape.Report(model: model, source: from)
        }
        let first = try await report()
        #expect(!model.canStepInspector(to: 3, from: first.source.grid))
        model.selectCell(row: 0, column: 0)
        #expect(model.documentSource == nil)
        model.selectCell(row: 0, column: col)
        await #expect(throws: DataJSONShape.Failure.changed) { try await model.inspectDocument(3, in: first) }
        let old = try await report()
        let rows = model.rows
        model.rows = rows
        model.selectCell(row: 0, column: col)
        await #expect(throws: DataJSONShape.Failure.changed) { try await model.inspectDocument(3, in: old) }
        let changed = try await report()
        let restore = model.explainConnection
        model.explainConnection = { nil }
        await #expect(throws: DataJSONShape.Failure.changed) { try await model.inspectDocument(3, in: changed) }
        model.explainConnection = restore
        #expect(model.rowIndex == 0)
        let away = try await report()
        model.workspaceID = "elsewhere"
        await #expect(throws: DataJSONShape.Failure.changed) { try await model.inspectDocument(3, in: away) }
        #expect(model.rowIndex == nil)
    }
}

@MainActor @Test func a4164_explicitAnalysisOnTheSelectedColumnOpensANonAdjacentMatchingRow() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    try await a4164Visit { spy, col in
        let model = spy.model
        let root = NSHostingView(rootView: DataCellInspector(model: model).buttonStyle(.plain))
        let window = host(root, size: NSSize(width: 300, height: 710))
        defer { window.close() }
        @MainActor func node(_ word: String) -> AnyObject? {
            root.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [root]
            var seen = Set<ObjectIdentifier>()
            while let item = pending.popLast() {
                guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
                if item.accessibilityIdentifier?() == "data.shape." + word { return item }
                pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await spy.wait { node("analyze") != nil }
        #expect(node("summary") == nil)
        try #require(node("analyze")?.accessibilityPerformPress?() == true)
        try await spy.wait { node("mixed.0") != nil && node("0.string") != nil }
        try #require(node("0.string")?.accessibilityPerformPress?() == true)
        try await spy.wait { node("0.string.row.3") != nil }
        #expect(node("0.string.row.0") == nil && model.rowIndex == 0)
        try #require(node("0.string.row.3")?.accessibilityPerformPress?() == true)
        try await spy.wait { model.rowIndex == 3 && node("summary") == nil }
        #expect(model.columnIndex == col && model.selectedRows == [3] && !window.isVisible)
    }
}

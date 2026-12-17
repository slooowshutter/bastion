import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4499Cell(_ text: String) -> BNDataCell {
    .with { $0.text = text; $0.bytes = UInt64(text.utf8.count) }
}

@Test func a4499_thresholdUsesEligibleParentsAndRejectsOmittedDocuments() throws {
    let denominator = 100 / Limits.dataFindingPercent
    var cells = Array(repeating: a4499Cell(#"{"p":{"a":2,"b":false}}"#), count: denominator - 1)
    cells.append(a4499Cell(#"{"p":{"b":null}}"#))
    cells.append(a4499Cell(#"{"p":[]}"#))
    cells.append(contentsOf: [#"{"p":{"a":"[masked]"}}"#, #"{"p":{"a":1,"\u0061":2}}"#, "{", "false"].map(a4499Cell))
    cells.append(.with { $0.isNull = true })
    cells.append(.with { $0.cut = true })
    let sample = try DataJSONShape(cells)
    #expect(sample.omitted == [.sqlNull: 1, .cut: 1, .masked: 1, .invalid: 1, .duplicate: 1, .nonobject: 1])
    #expect(sample.documents.count == denominator + 1)
    let missing = try #require(sample.findings[.missing]?.first)
    let null = try #require(sample.findings[.null]?.first)
    #expect(missing.path(in: sample) == #"$["p"]["a"]"# && missing.count == 1)
    #expect(null.path(in: sample) == #"$["p"]["b"]"# && null.count == 1)
    #expect(sample.groups[missing.group].documents.count == denominator)
    cells.append(a4499Cell(#"{"p":{"a":2,"b":false}}"#))
    let below = try DataJSONShape(cells)
    #expect(below.findings[.missing] == nil && below.findings[.null] == nil)
}

@Test func a4499_missingAncestorUsesRealEdgesInsteadOfDottedNamesOrUnicodeEquality() throws {
    let sample = try DataJSONShape([
        #"{"a":{"b":{"c":1}},"a.b":{"c":1},"é":{"n":1},"e\u0301":{"n":1}}"#,
        #"{"a":{"b":{}},"a.b":{},"é":{},"e\u0301":{}}"#,
        #"{"a.b":{},"e\u0301":{}}"#
    ].map(a4499Cell))
    let paths = try #require(sample.findings[.missing])
    let names = paths.map { Data($0.path(in: sample).utf8) }
    let expected = [#"$["a"]"#, #"$["é"]"#, #"$["a.b"]["c"]"#, "$[\"e\u{301}\"][\"n\"]"]
    #expect(names == expected.map { Data($0.utf8) })
    #expect(paths.map(\.count) == [1, 1, 2, 2])
}

@Test func a4499_comparisonsPreserveDecodedBytesTypesAndExactNumberSpellings() throws {
    let sample = try DataJSONShape([
        #"{"v":"é","kind":"1","text":"é","n":1,"big":9007199254740992,"b":true,"one":1,"repeat":2}"#,
        #"{"v":"\u00e9","kind":1,"text":"e\u0301","n":1.0,"big":9007199254740993,"b":true,"one":[],"repeat":2}"#,
        #"{"v":null,"kind":true,"one":{},"repeat":3}"#
    ].map(a4499Cell))
    let same = try #require(sample.findings[.same])
    let different = try #require(sample.findings[.different])
    #expect(same.map { sample.fields[$0.index].name } == ["v", "b"])
    #expect(same.first?.kinds == [.string] && same.first?.count == 2)
    #expect(different.map { sample.fields[$0.index].name } == ["kind", "text", "n", "big"])
    #expect(different.first?.kinds == [.string, .number, .boolean] && different.first?.count == 3)
    #expect(sample.findings[.mixed]?.map { sample.fields[$0.index].name } == ["v", "kind", "one"])
    #expect(!String(reflecting: sample).contains("9007199254740993"))
}

@Test func a4499_findingWorkCannotExceedThePageOrCellBudget() throws {
    let rows = Array(repeating: a4499Cell(#"{"field":"green"}"#), count: Limits.dataPageRows + 1)
    #expect(throws: DataJSONShape.Failure.limit) { try DataJSONShape(rows) }
    let oversized = a4499Cell(String(repeating: " ", count: Limits.dataCellMaxBytes) + "{}")
    #expect(throws: DataJSONShape.Failure.limit) { try DataJSONShape([oversized]) }
}

@MainActor @Test func a4499_findingRechecksTheVisitAndOpensOnlyItsLoadedRows() async throws {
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
    let column = try #require(rows.columns.firstIndex { $0.name == "preferences" })
    let samples = [#"{"order":{"cost":1}}"#, #"{"order":{"cost":null}}"#, #"{"order":[]}"#, #"{"order":{}}"#]
    try #require(rows.rows.count >= samples.count)
    rows.rows = Array(rows.rows.prefix(samples.count))
    for (i, text) in samples.enumerated() { rows.rows[i].cells[column] = a4499Cell(text) }
    model.rows = rows
    model.selectCell(row: 0, column: column)
    let server = A923Host()
    let link = try await a923Connect(server)
    model.explainConnection = { link }
    spy.bodies.removeAll()
    do {
        let root = NSHostingView(rootView: DataCellInspector(model: model).buttonStyle(.plain))
        let window = host(root, size: NSSize(width: 300, height: 900))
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
        try await press("analyze")
        try await press("findings")
        try await press("finding.missing.1.0")
        try await spy.wait { node("0.missing.row.3") != nil && node("path") != nil }
        #expect(node("0.missing.row.1") == nil && node("0.missing.row.2") == nil && node("0.null") == nil)
        try await press("finding.back")
        try await spy.wait { node("finding.null.1.0") != nil }
        model.explainConnection = { nil }
        try await press("finding.null.1.0")
        try await spy.wait { node("message") != nil && node("path") == nil }
        #expect(model.rowIndex == 0)
        model.explainConnection = { link }
        try await press("analyze")
        try await press("findings")
        try await press("finding.missing.1.0")
        try await press("0.missing.row.3")
        try await spy.wait { model.rowIndex == 3 && node("path") == nil }
        #expect(model.columnIndex == column && !window.isVisible)
        #expect(spy.bodies.isEmpty)
        #expect(await server.commands.isEmpty)
    } catch {
        await link.stop()
        throw error
    }
    await link.stop()
}

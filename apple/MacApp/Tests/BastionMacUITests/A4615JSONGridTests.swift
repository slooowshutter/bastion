import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4615Cell(_ text: String) -> BNDataCell {
    .with { $0.text = text; $0.bytes = UInt64(text.utf8.count) }
}

@Test func a4615_columnsKeepExactNamesAndOnlyDescribeEligibleObjects() throws {
    var cells = [
        #"{"é":null,"e\u0301":"apricot","child":{"x":1}}"#, #"{"\u00e9":true,"child":[]}"#,
        #"{"child":{}}"#, #"{"n":"[masked]"}"#, #"{"n":1,"\u006e":2}"#
    ].map(a4615Cell)
    cells.append(.with { $0.isNull = true })
    cells.append(.with { $0.cut = true })
    let shape = try DataJSONShape(cells)
    let root = try #require(shape.groups.first)
    #expect(Array(root.documents) == [0, 1, 2])
    #expect(shape.omitted == [.masked: 1, .duplicate: 1, .sqlNull: 1, .cut: 1])
    #expect(root.fields.map { Data($0.name.utf8) } == ["é", "e\u{301}", "child"].map { Data($0.utf8) })
    #expect(root.fields.map(\.mixed) == [true, false, true])
    #expect(root.kind(row: 0, column: 0) == .null)
    #expect(root.kind(row: 1, column: 0) == .boolean)
    #expect(root.kind(row: 0, column: 1) == .string)
    #expect(root.kind(row: 1, column: 1) == .missing)
    #expect(root.kind(row: 0, column: 2) == .object)
    #expect(root.kind(row: 1, column: 2) == .array)
    #expect(root.kind(row: 0, column: 3) == nil)
    for i in 3..<cells.count { #expect(root.kind(row: i, column: 0) == nil) }
    let child = try #require(root.fields.last?.children)
    let group = shape.groups[child]
    #expect(group.kind(row: 0, column: 0) == .number)
    #expect(group.kind(row: 1, column: 0) == nil)
    #expect(group.kind(row: 2, column: 0) == .missing)
    #expect(!String(reflecting: shape).contains("apricot"))
}

@MainActor @Test func a4615_gridFollowsTheInspectedColumnAndRetiresOldButtons() async throws {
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
    let other = try #require(rows.columns.indices.first { $0 != column })
    let samples = [#"{"v":null}"#, #"{"v":"[masked]"}"#, "{}", #"{"v":"apricot"}"#]
    try #require(rows.rows.count >= samples.count)
    rows.rows = Array(rows.rows.prefix(samples.count))
    for (index, item) in samples.enumerated() { rows.rows[index].cells[column] = a4615Cell(item) }
    rows.more = true
    model.rows = rows
    model.selectCell(row: 0, column: column)
    let server = A923Host()
    let connection = try await a923Connect(server)
    model.explainConnection = { connection }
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
        @MainActor func words(_ id: String) -> String? {
            guard let item = node(id) else { return nil }
            let value: (() -> Any?)? = item.accessibilityValue
            let label = item.accessibilityLabel?() ?? ""
            return label.isEmpty ? value?() as? String : label
        }
        @MainActor func press(_ id: String) async throws {
            try await spy.wait { node(id)?.isAccessibilityEnabled?() == true }
            try #require(node(id)?.accessibilityPerformPress?() == true)
        }
        @MainActor func grid() async throws {
            try await press("analyze")
            try await press("grid.toggle")
            try await spy.wait { node("grid.row.3") != nil }
        }

        try await grid()
        try await spy.wait { node("grid.mixed.0") != nil }
        #expect(words("summary") == "3 documents in 4 loaded rows · More available")
        #expect(node("grid.row.1") == nil && node("grid.cell.0.1") == nil)
        #expect(words("grid.cell.0.0") == #"Row 1, "v", JSON null"#)
        #expect(words("grid.cell.0.2") == #"Row 3, "v", Missing"#)
        #expect(words("grid.cell.0.3") == #"Row 4, "v", String"#)
        let old = try #require(node("grid.row.3"))
        try await press("grid.toggle")
        try await spy.wait { node("grid.row.3") == nil && node("field.0") != nil }
        _ = old.accessibilityPerformPress?()
        try await press("grid.toggle")
        try await spy.wait { node("grid.row.3") != nil }
        #expect(model.rowIndex == 0)
        let previousColumn = try #require(node("grid.row.3"))
        model.selectCell(row: 0, column: other)
        _ = previousColumn.accessibilityPerformPress?()
        try await spy.wait { node("grid.row.3") == nil }
        #expect(model.columnIndex == other && model.rowIndex == 0)

        model.selectCell(row: 0, column: column)
        try await grid()
        let previousSample = try #require(node("grid.row.3"))
        rows.rows[3].cells[column] = a4615Cell(#"{"v":true}"#)
        model.rows = rows
        model.selectCell(row: 0, column: column)
        _ = previousSample.accessibilityPerformPress?()
        try await grid()
        try await spy.wait { words("grid.cell.0.3") == #"Row 4, "v", Boolean"# }
        #expect(model.rowIndex == 0)
        model.explainConnection = { nil }
        try await press("grid.row.3")
        try await spy.wait { node("message") != nil && node("grid.row.3") == nil }
        #expect(model.rowIndex == 0)
        model.explainConnection = { connection }
        try await grid()
        try await press("grid.row.3")
        try await spy.wait { model.rowIndex == 3 && node("grid.row.3") == nil }
        #expect(model.columnIndex == column && !window.isVisible)
        #expect(spy.bodies.isEmpty)
        #expect(await server.commands.isEmpty)
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}

import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4639Cell(_ text: String) -> BNDataCell {
    .with { $0.text = text; $0.bytes = UInt64(text.utf8.count) }
}

@Test func a4639_plainFieldsComeFirstAndOnlyTheChosenObjectAndRowExpand() throws {
    let sample = try DataJSONShape([
        #"{"left":{"v":null},"":"violet","right":{},"list":[{"v":1}]}"#,
        #"{"left":{"v":true},"right":[]}"#,
        #"{"v":"[masked]"}"#, "{}"
    ].map(a4639Cell))
    let left = DataJSONShape.CardLine.field(group: 0, column: 0, kind: .object)
    let right = DataJSONShape.CardLine.field(group: 0, column: 2, kind: .object)
    let plain = DataJSONShape.CardLine.field(group: 0, column: 1, kind: .string)
    let list = DataJSONShape.CardLine.field(group: 0, column: 3, kind: .array)
    let null = DataJSONShape.CardLine.field(group: 1, column: 0, kind: .null)
    let missing = DataJSONShape.CardLine.absent(group: 0, count: 4)
    var open = Set<DataJSONShape.Fold>()
    func lines(_ row: Int) -> [DataJSONShape.CardLine] {
        sample.cardLines(row: row, group: 0, folds: open)
    }
    try #require(sample.groups.count == 3 && sample.fields.count == 4)
    #expect(sample.fields[1].quotedName == "\"\"")
    #expect(sample.groups[1].fields.first?.mixed == true)
    #expect(lines(0) == [plain, list, left, right])
    open.insert(.init(row: 0, line: right))
    #expect(lines(0) == [plain, list, left, right, .empty(group: 2)])
    open.insert(.init(row: 0, line: left))
    #expect(lines(0) == [plain, list, left, null, right, .empty(group: 2)])
    #expect(lines(1) == [.field(group: 0, column: 2, kind: .array), left, .absent(group: 0, count: 2)])
    #expect(lines(2).isEmpty)
    #expect(lines(3) == [.empty(group: 0), missing])
    open.insert(.init(row: 3, line: missing))
    #expect(lines(3).last == .field(group: 0, column: 3, kind: .missing))
    #expect(!String(reflecting: sample).contains("violet"))
    #expect(!String(reflecting: lines(0)).contains("violet"))
}

@Test func a4639_childCardsStayWithinTheirParentAndKeepEquivalentNamesSeparate() throws {
    let sample = try DataJSONShape([
        #"{"a":{"é":{"leaf":2},"e\u0301":{"leaf":null}}}"#, #"{"a":[]}"#
    ].map(a4639Cell))
    let group = try #require(sample.fields.first?.children)
    let first = DataJSONShape.CardLine.field(group: group, column: 0, kind: .object)
    let second = DataJSONShape.CardLine.field(group: group, column: 1, kind: .object)
    let open: Set<DataJSONShape.Fold> = [.init(row: 0, line: second)]
    let lines = sample.cardLines(row: 0, group: group, folds: open)
    let child = try #require(sample.groups[group].fields.last?.children)
    #expect(lines == [first, second, .field(group: child, column: 0, kind: .null)])
    #expect(sample.cardLines(row: 1, group: group, folds: open).isEmpty)
}

@MainActor @Test func a4639_onlyPlainArrowsThatChangeTheFocusedFoldAreHandled() {
    #expect(DataJSONCards.moves(.rightArrow, modifiers: [], expanded: false))
    #expect(DataJSONCards.moves(.leftArrow, modifiers: [], expanded: true))
    #expect(!DataJSONCards.moves(.rightArrow, modifiers: [], expanded: true))
    #expect(!DataJSONCards.moves(.leftArrow, modifiers: [], expanded: false))
    #expect(!DataJSONCards.moves(.leftArrow, modifiers: .command, expanded: true))
    #expect(!DataJSONCards.moves(.return, modifiers: [], expanded: false))
}

@MainActor @Test func a4639_compactCardsRetireOnGridReloadAndConnectionChange() async throws {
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
    let documents = [#"{"a":{"v":null},"b":{"x":true}}"#, #"{"a":"[masked]"}"#, #"{"a":{"v":"violet"}}"#]
    try #require(rows.rows.count >= documents.count)
    rows.rows = Array(rows.rows.prefix(documents.count))
    for (row, text) in documents.enumerated() { rows.rows[row].cells[column] = a4639Cell(text) }
    model.rows = rows
    model.selectCell(row: 0, column: column)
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
        @MainActor func cards() async throws {
            try await press("analyze")
            try await press("cards.toggle")
            try await spy.wait { node("cards.2.inspect") != nil }
        }

        try await cards()
        #expect(node("cards.1.inspect") == nil)
        try await press("cards.0.0.0")
        try await spy.wait { node("cards.0.1.0") != nil }
        #expect(node("cards.0.1.0")?.accessibilityLabel?() == #"Row 1, $["a"]["v"], JSON null, mixed types in sample"#)
        #expect(node("cards.2.1.0") == nil && node("cards.0.2.0") == nil)
        try await press("cards.0.0.1")
        try await spy.wait { node("cards.0.2.0") != nil }
        try await press("cards.0.0.0")
        try await spy.wait { node("cards.0.1.0") == nil }
        #expect(node("cards.0.2.0") != nil)
        try await press("cards.2.0.missing")
        try await spy.wait { node("cards.2.0.1") != nil }
        #expect(node("cards.2.0.1")?.accessibilityLabel?() == #"Row 3, "b", Missing"#)

        let hidden = try #require(node("cards.2.inspect"))
        try await press("grid.toggle")
        try await spy.wait { node("grid.row.2") != nil && node("cards.2.inspect") == nil }
        _ = hidden.accessibilityPerformPress?()
        try await press("cards.toggle")
        try await spy.wait { node("cards.2.inspect") != nil }
        #expect(model.rowIndex == 0 && node("cards.0.2.0") == nil)
        let old = try #require(node("cards.2.inspect"))
        rows.rows[2].cells[column] = a4639Cell("{}")
        model.rows = rows
        model.selectCell(row: 0, column: column)
        _ = old.accessibilityPerformPress?()
        try await cards()
        #expect(node("cards.2.0.empty") != nil && model.rowIndex == 0)
        let generation = await connection.chatActionGeneration
        await server.cut(1)
        try await a923Until("new connection generation") {
            guard let next = await connection.chatActionGeneration else { return false }
            return next != generation
        }
        try await press("cards.0.0.0")
        try await spy.wait { node("message") != nil && node("cards.2.inspect") == nil }
        #expect(model.rowIndex == 0)
        try await cards()
        try await press("cards.2.inspect")
        try await spy.wait { model.rowIndex == 2 && node("cards.2.inspect") == nil }
        #expect(model.columnIndex == column && !window.isVisible)
        #expect(spy.bodies.isEmpty)
        #expect(await server.commands.isEmpty)
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}

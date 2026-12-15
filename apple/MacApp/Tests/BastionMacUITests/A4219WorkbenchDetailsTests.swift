import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4219_detailsUseOnlyDisplayedNamesAndReportedCatalogFacts() async throws {
    let spy = DataRequests()
    let model = spy.model
    model.connections = DataSample.connections
    try await spy.openBrowser()
    model.show(.console)
    func workbench(_ schema: BNDataSchema) throws -> DataWorkbenchSchema {
        model.schemas[model.selectedID] = schema
        let kind = try #require(model.selected?.kind)
        let catalog = try #require(DataSQLSuggestion.Catalog(schema, id: model.structureID, kind: kind))
        return try #require(DataWorkbenchSchema(model, catalog: catalog))
    }
    var schema = DataSample.schema
    var table = DataSample.fights
    table.columns.append(.with { $0.name = "photo"; $0.type = "bytea" })
    table.columns.append(.with { $0.name = "portrait"; $0.type = "text\ninvalid" })
    schema.namespaces[0].objects = [table]
    let names = try workbench(schema)
    let facts = try #require(names.tables.first)
    #expect(facts.detail() == "Table · About 64 rows")
    #expect(facts.detail(column: "photo") == nil && facts.detail(column: "portrait") == nil)
    #expect(facts.detail(column: "id") == "uuid · Primary key · Not null")
    #expect(facts.detail(column: "goal") == "integer · Nullable")
    let narrowed = try #require(names.matching("goal").first)
    #expect(narrowed.detail(column: "id") == nil && narrowed.detail(column: "goal") == "integer · Nullable")

    schema.namespaces[0].objects[0].hasEstimate_p = false
    #expect(try workbench(schema).tables.first?.detail() == "Table")
    schema.namespaces[0].objects[0].hasEstimate_p = true
    schema.namespaces[0].objects[0].rowEstimate = .max
    #expect(try workbench(schema).tables.first?.detail() == "Table")
    schema.namespaces[0].objects[0].columns.append(.with { $0.name = "ID"; $0.type = "text" })
    #expect(try workbench(schema).tables.isEmpty)
    #expect(spy.bodies.isEmpty)

    model.open(DataSample.sqlite.connectionID)
    try await spy.settled()
    spy.bodies.removeAll()
    model.show(.console)
    var sqlite = try #require(model.schema)
    let space = try #require(sqlite.namespaces.firstIndex { $0.name == "main" })
    sqlite.namespaces[space].objects = [table]
    #expect(try workbench(sqlite).tables.first?.detail() == "Table")
    #expect(spy.bodies.isEmpty)
}

@MainActor @Test func a4219_inspectionNeverChangesTheEditorOrOpensAConnection() async throws {
    let spy = DataRequests()
    let model = spy.model
    model.connections = DataSample.connections
    try await spy.openBrowser()
    model.show(.console)
    model.sql = "SELECT 1;"
    var schema = DataSample.schema
    schema.namespaces[0].objects = [DataSample.fights]
    model.schemas[model.selectedID] = schema

    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
    let root = NSHostingView(rootView: DataConsoleView(model: model, sizes: DataConsoleSplit(defaults: MemoryDefaults())))
    let window = host(root, size: NSSize(width: 1370, height: 760))
    defer { window.close() }
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    let selection = text.selectedRange()
    let undo = text.undoManager
    let prefix = "data.console.workbench"
    @MainActor func node(_ word: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let item = stack.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == word || item.accessibilityLabel?() == word { return item }
            if item.accessibilityIdentifier?() == prefix + ".detail" {
                let read: (() -> Any?)? = item.accessibilityValue
                if read?() as? String == word { return item }
            }
            stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    @MainActor func press(_ word: String) async throws {
        try await spy.wait { node(word)?.isAccessibilityEnabled?() == true }
        try #require(node(word)?.accessibilityPerformPress?() == true)
    }
    @MainActor func search(_ view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable, !field.isHiddenOrHasHiddenAncestor { return field }
        for child in view.subviews {
            if let field = search(child) { return field }
        }
        return nil
    }

    try await press(prefix)
    try await press("public.fights")
    try await spy.wait { node("Table · About 64 rows") != nil }
    try await press("id")
    try await spy.wait { node("uuid · Primary key · Not null") != nil }
    #expect(node("Table · About 64 rows") == nil && node("data.console.complete.detail") == nil)
    let old = try #require(node("id"))
    let searchField = try #require(search(root))
    try #require(window.makeFirstResponder(searchField))
    let input = try #require(window.firstResponder as? NSTextView)
    if #available(macOS 15, *) { input.writingToolsBehavior = .none }
    input.insertText("goal", replacementRange: input.selectedRange())
    try await spy.wait { node("id") == nil && node(prefix + ".detail") == nil }
    _ = old.accessibilityPerformPress?()
    #expect(node(prefix + ".detail") == nil)
    try await press("goal")
    try await spy.wait { node("integer · Nullable") != nil }
    #expect(window.firstResponder !== text)
    model.schemas[model.selectedID] = schema
    try await spy.wait { node(prefix + ".detail") == nil && node("public.fights") != nil }

    window.setContentSize(NSSize(width: 840, height: 660))
    try await spy.wait { node(prefix + ".inspector") == nil }
    try await press("public.fights")
    try await spy.wait { node("Table · About 64 rows") != nil }
    window.setContentSize(NSSize(width: 480, height: 660))
    try await spy.wait { node("public.fights") == nil && node(prefix + ".detail") == nil }
    window.setContentSize(NSSize(width: 1370, height: 760))
    try await spy.wait { node("public.fights") != nil && node(prefix + ".detail") == nil }
    try await press("public.fights")
    try await spy.wait { node(prefix + ".detail") != nil }
    model.schemas[model.selectedID]?.cut = true
    try await spy.wait { node(prefix + ".unavailable") != nil && node(prefix + ".detail") == nil }
    model.workspaceID = "another"
    #expect(!DataWorkbenchSchema.current(model))
    #expect(text.string == "SELECT 1;" && model.sql == text.string && text.selectedRange() == selection)
    #expect(find(root, CodeViewID.text) === text && text.undoManager === undo)
    #expect(spy.bodies.isEmpty && !window.isVisible)
}

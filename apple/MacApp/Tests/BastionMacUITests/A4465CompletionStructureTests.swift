import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4465_onlyTheExplicitlyReadRelationContributesFacts() async throws {
    let spy = DataRequests()
    let model = spy.model
    model.connections = DataSample.connections
    try await spy.opened("fights")
    var schema = DataSample.schema
    schema.namespaces.append(.with { $0.name = "archive"; $0.objects = [DataSample.fights] })
    model.schemas[model.selectedID] = schema
    model.show(.console)
    let before = try #require(DataSQLSuggestion.Catalog(schema, id: model.structureID, kind: .postgres))
    #expect(DataSQLCompletionMenu.structureDetails(model, catalog: before).isEmpty)
    model.show(.structure)
    try await spy.settled()
    model.show(.console)
    let loaded = try #require(DataSQLSuggestion.Catalog(schema, id: model.structureID, kind: .postgres))
    #expect(DataSQLCompletionMenu.structureDetails(model, catalog: before).isEmpty)
    let details = DataSQLCompletionMenu.structureDetails(model, catalog: loaded)
    #expect(details == [
        "public.fights": "Size on disk · " + DataStorageBreakdown.size(DataSample.fightStructure.totalBytes),
        "public.fights.created_by": "Points to public.profiles.id",
    ])
    #expect(details["archive.fights"] == nil && details["archive.fights.created_by"] == nil)
    model.schemas[model.selectedID] = schema
    #expect(DataSQLCompletionMenu.structureDetails(model, catalog: loaded).isEmpty)
    #expect(spy.bodies.count == 2)
}

@MainActor @Test func a4465_inconsistentSizesAndUnverifiedReferencesAreIndependent() async throws {
    let spy = DataRequests()
    let model = spy.model
    model.connections = DataSample.connections
    try await spy.opened("fights")
    model.show(.console)
    @MainActor func details(_ table: BNDataStructure) throws -> [String: String] {
        model.structure = table
        let schema = try #require(model.schema)
        let catalog = try #require(DataSQLSuggestion.Catalog(schema, id: model.structureID, kind: .postgres))
        return DataSQLCompletionMenu.structureDetails(model, catalog: catalog)
    }
    var table = DataSample.fightStructure
    table.totalBytes -= 1
    #expect(try details(table) == ["public.fights.created_by": "Points to public.profiles.id"])
    table.totalBytes = .max
    #expect(try details(table)["public.fights"] == nil)
    table.hasSize_p = false
    table.totalBytes = DataSample.fightStructure.totalBytes
    #expect(try details(table)["public.fights"] == nil)
    table.hasSize_p = true
    table.tableBytes = 0
    table.indexBytes = 0
    table.totalBytes = 0
    table.keysOut[0].fromNamespace = "other"
    #expect(try details(table) == ["public.fights": "Size on disk · " + DataStorageBreakdown.size(0)])
    var schema = DataSample.schema
    let target = try #require(schema.namespaces[0].objects.firstIndex { $0.name == "profiles" })
    schema.namespaces[0].objects[target].columns[0].name = "api_key"
    model.schemas[model.selectedID] = schema
    table.keysOut[0].fromNamespace = "public"
    table.keysOut[0].toColumns = ["api_key"]
    #expect(try details(table)["public.fights.created_by"] == nil)
    #expect(spy.bodies.count == 1)
}

@MainActor @Test func a4465_completionShowsTheSelectedFactAndHidesItInWorkbench() async throws {
    let spy = DataRequests()
    let model = spy.model
    model.connections = DataSample.connections
    try await spy.opened("fights")
    model.show(.structure)
    try await spy.settled()
    model.show(.console)
    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let old = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: old), with: field) }
    let root = NSHostingView(rootView: DataConsoleView(model: model))
    let window = host(root, size: NSSize(width: 1370, height: 760))
    defer { window.close() }
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    if #available(macOS 15, *) { text.writingToolsBehavior = .none }
    @MainActor func node(_ id: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [root]
        var visited = Set<ObjectIdentifier>()
        while let item = stack.popLast() {
            guard visited.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == "data.console." + id { return item }
            stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    @MainActor func fact() -> String? {
        guard let item = node("complete.structure") else { return nil }
        let read: (() -> Any?)? = item.accessibilityValue
        return read?() as? String ?? item.accessibilityLabel?()
    }
    let wire = A923Host()
    let link = try await a923Connect(wire)
    model.explainConnection = { link }
    do {
        try #require(window.makeFirstResponder(text))
        text.insertText("SELECT * FROM public.figh", replacementRange: text.selectedRange())
        try await a923Until("the first proposal is fight_members") { node("complete.0") != nil }
        #expect(fact() == nil)
        text.doCommand(by: #selector(NSResponder.moveDown(_:)))
        try await a923Until("the selected table has a measured size") { fact()?.contains("Size on disk") == true }
        let sql = "SELECT * FROM public.fights f WHERE f.created_b"
        text.insertText(sql, replacementRange: NSRange(location: 0, length: text.string.utf16.count))
        try await a923Until("the selected column has a verified destination") { fact() == "Points to public.profiles.id" }
        try #require(node("workbench")?.accessibilityPerformPress?() == true)
        try await a923Until("Workbench omits the link") {
            node("workbench.inspector") != nil && node("complete.structure") == nil
        }
        #expect(model.sql == sql && !window.isVisible && spy.bodies.count == 2 && model.statements.isEmpty)
        #expect(await wire.commands.isEmpty)
    } catch {
        await link.stop()
        throw error
    }
    await link.stop()
}

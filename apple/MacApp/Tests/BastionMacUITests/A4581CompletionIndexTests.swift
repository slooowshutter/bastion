import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func indexed4581() -> BNDataStructure {
    var table = DataSample.fightStructure
    table.indexActivity = [
        .with { $0.name = "fights_status_ends_at_idx"; $0.accessMethod = "btree"; $0.keys = ["status", "ends_at"] },
        .with { $0.name = "fights_created_by_idx"; $0.accessMethod = "hash"; $0.keys = ["created_by"] },
        .with { $0.name = "fights_pkey"; $0.accessMethod = "btree"; $0.keys = ["id"] }
    ]
    return table
}

@MainActor @Test func a4581_onlyTheCurrentPostgresCatalogContributesIndexPositions() async throws {
    let spy = DataRequests()
    let model = spy.model
    model.connections = DataSample.connections
    try await spy.opened("fights")
    var schema = DataSample.schema
    schema.namespaces.append(.with { $0.name = "archive"; $0.objects = [DataSample.fights] })
    model.schemas[model.selectedID] = schema
    model.show(.console)
    model.structure = indexed4581()
    let catalog = try #require(DataSQLSuggestion.Catalog(schema, id: model.structureID, kind: .postgres))
    let facts = DataSQLCompletionMenu.structureDetails(model, catalog: catalog)
    #expect(facts["public.fights.id"] == "btree index · key 1 of 1")
    #expect(facts["public.fights.status"] == "btree index · key 1 of 2")
    #expect(facts["public.fights.ends_at"] == "btree index · key 2 of 2")
    #expect(facts["public.fights.created_by"] == "Points to public.profiles.id\nhash index · key 1 of 1")
    #expect(facts["archive.fights.id"] == nil)
    model.schemas[model.selectedID] = schema
    #expect(DataSQLCompletionMenu.structureDetails(model, catalog: catalog).isEmpty)
    #expect(spy.bodies.count == 1)

    model.open(DataSample.sqlite.connectionID)
    try await spy.settled()
    model.showTable(namespace: "main", name: "activities")
    try await spy.settled()
    model.show(.console)
    var unrelated = indexed4581()
    unrelated.object = try #require(model.object)
    model.structure = unrelated
    let sqlite = try #require(model.schema)
    let other = try #require(DataSQLSuggestion.Catalog(sqlite, id: model.structureID, kind: .sqlite))
    #expect(DataSQLCompletionMenu.structureDetails(model, catalog: other).isEmpty)
}

@MainActor @Test func a4581_ambiguousMissingSensitiveOrComputedKeysDoNotProduceHints() async throws {
    let spy = DataRequests()
    let model = spy.model
    model.connections = DataSample.connections
    try await spy.opened("fights")
    model.show(.console)
    @MainActor func hints(_ table: BNDataStructure) throws -> [String: String] {
        var schema = DataSample.schema
        schema.namespaces[0].objects = [table.object]
        model.schemas[model.selectedID] = schema
        model.object = table.object
        model.structure = table
        let catalog = try #require(DataSQLSuggestion.Catalog(schema, id: model.structureID, kind: .postgres))
        return DataSQLCompletionMenu.structureDetails(model, catalog: catalog)
    }
    for key in ["missing", "STATUS", "status DESC", "lower(status)", "\"status\"", "status::text", "ends_at"] {
        var table = indexed4581()
        table.indexActivity[0].keys[0] = key
        let facts = try hints(table)
        #expect(facts["public.fights.status"] == nil && facts["public.fights.ends_at"] == nil)
        #expect(facts["public.fights.id"] != nil)
    }
    var ambiguous = indexed4581()
    ambiguous.indexActivity[1].keys = ["status"]
    #expect(try hints(ambiguous)["public.fights.status"] == nil)
    var duplicate = indexed4581()
    duplicate.object.columns.append(.with { $0.name = "status"; $0.type = "text" })
    #expect(try hints(duplicate)["public.fights.status"] == nil)
    var dangerous = indexed4581()
    dangerous.object.columns.append(.with { $0.name = "api_key"; $0.type = "text" })
    dangerous.object.columns.append(.with { $0.name = "avatar"; $0.type = "bytea" })
    dangerous.indexActivity[0].keys = ["api_key"]
    dangerous.indexActivity[1].keys = ["avatar"]
    dangerous.indexActivity[2].accessMethod = "secret"
    let facts = try hints(dangerous)
    #expect(facts["public.fights.api_key"] == nil && facts["public.fights.avatar"] == nil && facts["public.fights.id"] == nil)
    #expect(spy.bodies.count == 1)
}

@MainActor @Test func a4581_selectedIndexDetailLeavesTabInsertionAndUndoIntact() async throws {
    let spy = DataRequests()
    let model = spy.model
    model.connections = DataSample.connections
    try await spy.opened("fights")
    model.structure = indexed4581()
    model.show(.console)
    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let old = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: old), with: field) }
    let root = NSHostingView(rootView: DataConsoleView(model: model))
    let window = host(root, size: NSSize(width: 840, height: 680))
    defer { window.close() }
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    if #available(macOS 15, *) { text.writingToolsBehavior = .none }
    @MainActor func detail() -> String? {
        root.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let item = stack.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == "data.console.complete.structure" {
                let read: (() -> Any?)? = item.accessibilityValue
                return read?() as? String ?? item.accessibilityLabel?()
            }
            stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    let wire = A923Host()
    let link = try await a923Connect(wire)
    model.explainConnection = { link }
    do {
        try #require(window.makeFirstResponder(text))
        let draft = "SELECT * FROM public.fights f WHERE f.ends_"
        text.insertText(draft, replacementRange: text.selectedRange())
        try await spy.wait { detail() == "btree index · key 2 of 2" }
        text.doCommand(by: #selector(NSResponder.insertTab(_:)))
        try await spy.wait { text.string == draft + "at" && detail() == nil }
        let undo = try #require(text.undoManager)
        undo.undo()
        #expect(text.string == draft && model.sql == draft)
        #expect(spy.bodies.count == 1 && model.statements.isEmpty && !window.isVisible)
        #expect(await wire.commands.isEmpty)
    } catch {
        await link.stop()
        throw error
    }
    await link.stop()
}

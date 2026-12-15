import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4413_headersUseLoadedStructureAndNeverGuessASecondDestination() async throws {
    let spy = DataRequests()
    try await spy.opened("fights")
    let model = spy.model
    let column = try #require(model.rowColumns?.firstIndex { $0.name == "created_by" })
    #expect(DataColumnReveal.foreignKeyHints(in: model).isEmpty)
    model.selectCell(row: 0, column: column)
    let selection = try #require(model.keySelection)
    model.loadForeignKeys(selection)
    try await spy.settled()
    #expect(DataColumnReveal.foreignKeyHints(in: model) == [column: "Points to public.profiles.id"])
    let original = try #require(model.currentStructure)
    var other = try #require(original.keysOut.first)
    other.name = "second_reference"
    other.toName = "fight_members"
    other.toColumns = ["user_id"]
    model.structure?.keysOut.append(other)
    #expect(DataColumnReveal.foreignKeyHints(in: model) == [column: "Foreign key"])
    model.structure = original
    model.show(.console)
    #expect(DataColumnReveal.foreignKeyHints(in: model).isEmpty)
    model.show(.rows)
    model.cut = true
    #expect(DataColumnReveal.foreignKeyHints(in: model).isEmpty)
    model.cut = false
    model.hostID = "replacement"
    #expect(DataColumnReveal.foreignKeyHints(in: model).isEmpty)
    #expect(spy.bodies.count == 2)
}

@MainActor @Test func a4413_rejectsDuplicateRoutesAndNamesPartialKeysAndPrivateOrStaleMetadata() async throws {
    let spy = DataRequests()
    try await spy.opened("fights")
    let model = spy.model
    var table = DataSample.fightStructure
    let first = try #require(table.keysOut.first)
    var duplicate = first
    duplicate.name = "same_route"
    var collision = first
    collision.fromColumns = ["id"]
    var partial = first
    partial.fromColumns.append("id")
    var missing = first
    missing.toColumns = ["ID"]
    for keys in [[], [first, first], [first, duplicate], [first, collision], [partial], [missing]] {
        table.keysOut = keys
        model.structure = table
        #expect(DataColumnReveal.foreignKeyHints(in: model).isEmpty)
    }
    model.structure = DataSample.fightStructure
    let rows = try #require(model.rows)
    model.rows?.columns.swapAt(0, 1)
    #expect(DataColumnReveal.foreignKeyHints(in: model).isEmpty)
    model.rows = rows
    #expect(!DataColumnReveal.foreignKeyHints(in: model).isEmpty)
    var schema = DataSample.schema
    let target = try #require(schema.namespaces[0].objects.firstIndex { $0.name == "profiles" })
    schema.namespaces[0].objects[target].columns[0].name = "api_key"
    model.schemas[model.selectedID] = schema
    #expect(DataColumnReveal.foreignKeyHints(in: model).isEmpty)
    model.showTable(namespace: "public", name: "fights")
    try await spy.settled()
    table.keysOut = [first]
    table.keysOut[0].toColumns = ["api_key"]
    model.structure = table
    #expect(DataColumnReveal.foreignKeyHints(in: model).isEmpty)
    #expect(spy.bodies.count == 2)
}

@MainActor @Test func a4413_narrowGridKeepsBothKeyLabelsAndSortsOnlyOnPress() async throws {
    let app: NSObject = NSApplication.shared
    let attribute = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: attribute)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: attribute)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: attribute) }

    let spy = DataRequests()
    spy.respond = { body in
        if case .readDataStructure = body {
            var table = DataSample.fightStructure
            table.keysOut[0].fromColumns = ["created_by", "id"]
            table.keysOut[0].toName = "fight_members"
            table.keysOut[0].toColumns = ["fight_id", "user_id"]
            return .dataStructure(table)
        }
        return try DataSample.answer(body)
    }
    try await spy.opened("fights")
    let model = spy.model
    let root = NSHostingView(rootView: DataRowsView(model: model).buttonStyle(.plain))
    let window = host(root, size: NSSize(width: 420, height: 380))
    defer { window.close() }
    @MainActor func header() -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var queue: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        var index = 0
        while index < queue.count {
            let item = queue[index]
            index += 1
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == "data.sort.0" { return item }
            queue += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    try await spy.wait { header() != nil }
    #expect(header()?.accessibilityLabel?()?.contains("Foreign key") == false)
    #expect(spy.bodies.count == 1)
    model.selectCell(row: 0, column: 0)
    let selection = try #require(model.keySelection)
    model.loadForeignKeys(selection)
    try await spy.wait { header()?.accessibilityLabel?()?.contains("Foreign key") == true }
    #expect(header()?.accessibilityLabel?()?.contains("Primary key") == true)
    let other = try #require(model.rowColumns?.firstIndex { $0.name == "created_by" })
    #expect(DataColumnReveal.foreignKeyHints(in: model) == [
        0: "Points to public.fight_members.user_id", other: "Points to public.fight_members.fight_id",
    ])
    #expect(spy.bodies.count == 2)
    try #require(header()?.accessibilityPerformPress?() == true)
    try await spy.wait { spy.reads.count == 2 && !model.busy }
    #expect(spy.reads.last?.sortColumn == "id" && spy.bodies.count == 3)
    #expect(!window.isVisible)
}

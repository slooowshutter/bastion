import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a4463Link(_ root: NSView, to table: String) -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    var queue: [AnyObject] = [root]
    var seen = Set<ObjectIdentifier>()
    while let item = queue.popLast() {
        guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
        if item.accessibilityLabel?()?.hasPrefix("Open in public.\(table), ") == true { return item }
        queue += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a4463_wideAndCompactInspectorsOpenOneFilteredTableAndReturn() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    for compact in [false, true] {
        let spy = DataRequests()
        try await spy.opened("fights")
        let model = spy.model
        let column = try #require(model.rowColumns?.firstIndex { $0.name == "created_by" })
        model.selectCell(row: 0, column: column)
        let sourceValue = try #require(model.cell?.text)
        let root = NSHostingView(rootView: Group {
            if compact {
                DataBrowserPopover(model: model, presented: .constant(true), panel: .cell)
            } else {
                DataCellInspector(model: model, wide: true)
            }
        }.buttonStyle(.plain))
        let window = host(root, size: NSSize(width: 300, height: 440))
        defer { window.close() }
        #expect(a4463Link(root, to: "profiles") == nil && spy.bodies.count == 1)
        let selection = try #require(model.keySelection)
        model.loadForeignKeys(selection)
        try await spy.wait { a4463Link(root, to: "profiles") != nil }
        #expect(spy.bodies.count == 2)
        let node = try #require(a4463Link(root, to: "profiles"))
        #expect(node.accessibilityLabel?() == "Open in public.profiles, created_by to id")
        #expect(node.accessibilityIdentifier?()?.contains(sourceValue) != true)
        let grid = model.gridID
        try #require(node.accessibilityPerformPress?() == true)
        try await spy.wait { spy.reads.last?.name == "profiles" && !model.busy }
        let filter = BNDataFilter.with { $0.column = "id"; $0.op = .equal; $0.value = sourceValue }
        #expect(spy.bodies.count == 3 && spy.reads.last?.filters == [filter])
        // DataBrowserView closes the compact inspector on a grid change.
        #expect(model.gridID != grid && model.keySelection == nil && model.relatedFilter)
        try await spy.wait { a4463Link(root, to: "profiles") == nil }
        model.backToTable(grid: model.gridID, revision: model.structureID)
        try await spy.settled()
        #expect(spy.reads.map(\.name) == ["fights", "profiles", "fights"])
        #expect(spy.bodies.count == 4 && model.filters.isEmpty && !model.relatedFilter && !window.isVisible)
    }
}

@MainActor @Test func a4463_compositeInspectorActionRefusesStaleAndPrivateComponents() async throws {
    let spy = DataRequests()
    try await spy.opened("fights")
    let model = spy.model
    let column = try #require(model.rowColumns?.firstIndex { $0.name == "created_by" })
    var structure = DataSample.fightStructure
    var key = try #require(structure.keysOut.first)
    key.fromColumns = ["created_by", "id"]
    key.toName = "fight_members"
    key.toColumns = ["user_id", "fight_id"]
    structure.keysOut = [key]
    model.structure = structure
    model.selectCell(row: 0, column: column)
    let original = try #require(model.keySelection)
    #expect(model.outgoingKeys(from: original) == [key])
    model.selectCell(row: 0, column: 0)
    model.followForeignKey(key, from: original)
    #expect(!model.busy && spy.bodies.count == 1)
    model.rows?.rows[0].cells[0].cut = true
    model.selectCell(row: 0, column: column)
    let incomplete = try #require(model.keySelection)
    #expect(model.outgoingKeys(from: incomplete).isEmpty)
    model.followForeignKey(key, from: original)
    #expect(!model.busy && spy.bodies.count == 1)

    var schema = DataSample.schema
    let table = try #require(schema.namespaces[0].objects.firstIndex { $0.name == "fight_members" })
    let index = try #require(schema.namespaces[0].objects[table].columns.firstIndex { $0.name == "fight_id" })
    schema.namespaces[0].objects[table].columns[index].name = "api_key"
    model.schemas[model.selectedID] = schema
    model.showTable(namespace: "public", name: "fights")
    try await spy.settled()
    structure.keysOut[0].toColumns[1] = "api_key"
    model.structure = structure
    model.selectCell(row: 0, column: column)
    let current = try #require(model.keySelection)
    #expect(model.outgoingKeys(from: current).isEmpty)
    model.followForeignKey(structure.keysOut[0], from: current)
    #expect(!model.busy && spy.bodies.count == 2)
}

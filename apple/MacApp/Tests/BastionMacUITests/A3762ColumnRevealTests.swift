import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a3762Loaded(_ change: (inout BNDataStructure) -> Void = { _ in }) async throws -> DataRequests {
    let spy = DataRequests()
    var table = DataSample.fightStructure
    change(&table)
    let reply = table
    spy.respond = { body in
        if case .readDataStructure = body { return .dataStructure(reply) }
        return try DataSample.answer(body)
    }
    try await spy.opened("fights")
    spy.model.show(.structure)
    try await spy.settled()
    try #require(spy.model.currentStructure == table)
    return spy
}

@MainActor @Test func a3762_liveCompositeKeyRevealsItsFirstColumnAndColumnLinkRevealsOnlyItsPartner() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let spy = try await a3762Loaded {
        $0.keysOut[0].fromColumns = ["starts_at", "ends_at"]
        $0.keysOut[0].toColumns = ["updated_at", "created_at"]
    }
    let model = spy.model
    let size = NSSize(width: 640, height: 680)
    let root = NSHostingView(rootView: DataBrowserView(model: model).frame(width: size.width, height: size.height))
    let owner = host(root, size: size)
    defer { owner.close() }
    @MainActor func link(_ name: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var queue: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let item = queue.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == "data.structure.link", item.accessibilityLabel?() == name { return item }
            queue += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    let first = try #require(DataSample.profiles.columns.firstIndex { $0.name == "updated_at" })
    let second = try #require(DataSample.profiles.columns.firstIndex { $0.name == "created_at" })
    for (name, indices) in [("profiles.updated_at, created_at", [first, second]), ("profiles.created_at", [second])] {
        let composite = indices.count > 1
        model.showStructureFact(composite ? .keys : .columns, grid: model.gridID, revision: model.structureID)
        try await a923Until("the requested key link") { link(name) != nil }
        let count = spy.bodies.count
        try #require(link(name)?.accessibilityPerformPress?() == true)
        try await spy.wait { model.page == .rows && model.object == DataSample.profiles && !model.busy }
        try #require(model.columnReveal?.indices == indices)
        let target = DataGridKeys.cellRect(row: 0, column: indices[0])
        try await a923Until("the real grid scrolled to the first referenced column") {
            root.layoutSubtreeIfNeeded()
            guard let keys = find(root, "data.grid.keys") as? DataGridKeys else { return false }
            return keys.visibleRect.minX > 0 && keys.visibleRect.minX <= target.minX && keys.visibleRect.maxX >= target.maxX
        }
        #expect(model.selectedRows.isEmpty && model.cell == nil && model.rowIndex == nil && model.columnIndex == nil)
        #expect(model.filters.isEmpty && model.sortColumn.isEmpty && spy.bodies.count == count + 1)
        #expect(spy.reads.last?.name == "profiles" && spy.reads.last?.offset == 0)
        Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3762-\(indices.count).png")
        model.backToTable(grid: model.gridID, revision: model.structureID)
        try await spy.wait { model.page == .structure && model.currentStructure != nil && !model.busy }
        #expect(model.columnReveal == nil && spy.bodies.count == count + 2)
    }
}

@MainActor @Test func a3762_incomingAndSelfLinksKeepSelectionAndOnlyRevealForThisGrid() async throws {
    let spy = try await a3762Loaded()
    let model = spy.model
    model.showStructureKey(0, outgoing: false, position: nil, grid: model.gridID, revision: model.structureID)
    try await spy.settled()
    #expect(spy.bodies.count == 3 && spy.reads.last?.name == "fight_members")
    #expect(model.columnReveal?.indices == [0] && model.rows?.columns.first?.name == "fight_id")
    model.sort("fight_id")
    try await spy.settled()
    #expect(model.columnReveal == nil)
    let own = try await a3762Loaded { $0.keysOut[0].toName = "fights" }
    let same = own.model
    same.selectCell(row: 1, column: 2)
    let selected = try #require(same.cell)
    same.showStructureKey(0, outgoing: true, position: nil, grid: same.gridID, revision: same.structureID)
    #expect(same.page == .rows && same.columnReveal?.indices == [0] && same.cell == selected)
    #expect(own.bodies.count == 2)
    same.show(.structure)
    #expect(same.columnReveal == nil)
}

@MainActor @Test func a3762_unverifiedColumnsStillOpenTheTableWithoutGuessing() async throws {
    for names in [[], ["missing"], ["ID"], ["id, username"], ["id", "id"]] {
        let spy = try await a3762Loaded {
            $0.keysOut[0].toColumns = names
            if names.count == 2 { $0.keysOut[0].fromColumns = ["id", "created_by"] }
        }
        let model = spy.model
        model.showStructureKey(0, outgoing: true, position: nil, grid: model.gridID, revision: model.structureID)
        try await spy.settled()
        #expect(model.object == DataSample.profiles && model.columnReveal == nil && spy.bodies.count == 3)
    }
    let spy = try await a3762Loaded()
    let model = spy.model
    spy.respond = { body in
        guard case .dataResult(var page) = try DataSample.answer(body) else { throw DataModel.unexpected }
        page.columns.swapAt(0, 1)
        return .dataResult(page)
    }
    model.showStructureKey(0, outgoing: true, position: nil, grid: model.gridID, revision: model.structureID)
    try await spy.settled()
    #expect(model.rows != nil && model.rowColumns == nil && model.columnReveal == nil)
}

@MainActor @Test func a3762_retiredSourceAndDestinationNeverRevealAReplacementColumn() async throws {
    for change in ["workspace", "reply", "page", "host", "connection"] {
        let spy = try await a3762Loaded()
        let model = spy.model
        let grid = model.gridID, revision = model.structureID
        switch change {
        case "workspace": model.workspaceID = "elsewhere"
        case "reply": model.structure = model.currentStructure
        case "page": model.show(.rows)
        case "host": model.hostID = "elsewhere"
        default: model.selectedID = DataSample.preview.connectionID
        }
        model.showStructureKey(0, outgoing: true, position: nil, grid: grid, revision: revision)
        #expect(!model.busy && model.columnReveal == nil && spy.bodies.count == 2)
    }
    let spy = try await a3762Loaded()
    let model = spy.model
    var pending: CheckedContinuation<Void, Never>?
    var returned = false
    spy.respond = { body in
        if case .readDataRows = body {
            await withCheckedContinuation { pending = $0 }
            returned = true
        }
        return try DataSample.answer(body)
    }
    model.showStructureKey(0, outgoing: true, position: nil, grid: model.gridID, revision: model.structureID)
    try await spy.wait { pending != nil }
    model.schemas[model.selectedID] = DataSample.schema
    pending?.resume()
    try await spy.wait { returned && !model.busy }
    #expect(model.rows == nil && model.columnReveal == nil)
}

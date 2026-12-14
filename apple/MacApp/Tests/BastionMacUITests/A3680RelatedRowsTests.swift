import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3680_keyboardSelectionAndRealControlsLoadOnlyTheChosenReferenceThenBack() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let spy = DataRequests()
    try await spy.opened("fights")
    let model = spy.model
    model.sql = "SELECT 12"
    let filter = BNDataFilter.with { $0.column = "status"; $0.op = .equal; $0.value = "active" }
    model.apply([filter])
    try await spy.settled()
    model.sort("name")
    try await spy.settled()
    let size = NSSize(width: 1320, height: 720)
    let root = NSHostingView(rootView: DataBrowserView(model: model).frame(width: size.width, height: size.height))
    let owner = host(root, size: size)
    defer { owner.close() }
    @MainActor func node(_ id: String, named name: String = "") -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var queue: [AnyObject] = [root]
        var next = 0
        var seen = Set<ObjectIdentifier>()
        while next < queue.count {
            let item = queue[next]
            next += 1
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            let label = item.accessibilityLabel?() ?? ""
            // SwiftUI can expose the grid's parent identifier on nested controls.
            let identified = item.accessibilityIdentifier?() == id ||
                (id == "data.related.load" && label == "Load foreign keys") ||
                (id == "data.related.open" && label.hasPrefix("Follow ")) ||
                (id == "data.related.clear" && label == "Clear filter") ||
                (id == "data.filter" && label == "Filter rows") ||
                (id == "data.apply" && label == "Apply")
            if identified, name.isEmpty || label.contains(name) {
                return item
            }
            queue += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    let keys = try #require(find(root, "data.grid.keys") as? DataGridKeys)
    let column = try #require(model.rows?.columns.firstIndex { $0.name == "created_by" })
    keys.pick(row: 0, column: column - 1, revision: model.gridID, modifiers: [])
    let arrow = try #require(UnicodeScalar(NSEvent.SpecialKey.rightArrow.rawValue))
    owner.sendEvent(try #require(keyEvent(String(arrow))))
    try #require(model.keySelection?.column == column)
    try await a923Until("the selected cell’s explicit structure action") {
        model.columnIndex == column && node("data.related.load") != nil
    }
    let sourceValue = try #require(model.cell?.text)
    #expect(spy.bodies.count == 3 && node("data.related.open") == nil)
    try #require(node("data.related.load")?.accessibilityPerformPress?() == true)
    try await a923Until("the outgoing key") { node("data.related.open", named: "public.profiles") != nil }
    let read = BNReadDataStructure.with {
        $0.workspaceID = model.workspaceID
        $0.connectionID = model.selectedID
        $0.namespace = "public"
        $0.name = "fights"
    }
    #expect(model.page == .rows && model.columnIndex == column && spy.bodies.count == 4)
    #expect(spy.bodies.last == .readDataStructure(read))
    #expect(node("data.related.open", named: sourceValue) == nil)
    #expect(node("data.related.open", named: "fight_members") == nil)
    Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3680-related.png")
    try #require(node("data.related.open")?.accessibilityPerformPress?() == true)
    try await spy.wait { spy.reads.last?.name == "profiles" && !model.busy }
    let request = try #require(spy.reads.last)
    let expected = BNReadDataRows.with {
        $0.workspaceID = model.workspaceID
        $0.connectionID = model.selectedID
        $0.namespace = "public"
        $0.name = "profiles"
        $0.runID = request.runID
        $0.filters = [.with { $0.column = "id"; $0.op = .equal; $0.value = sourceValue }]
    }
    #expect(!request.runID.isEmpty && request == expected && spy.bodies.count == 5)
    #expect(model.rows?.rows.count == 1 && model.relatedFilter && model.sql == "SELECT 12")
    try await a923Until("the target filter") { node("data.filter") != nil }
    try #require(node("data.filter")?.accessibilityPerformPress?() == true)
    try await a923Until("the read-only filter summary") { node("data.related.clear") != nil }
    #expect(node("data.apply") == nil && spy.bodies.count == 5)
    try #require(node("data.table.back")?.accessibilityPerformPress?() == true)
    try await spy.wait { spy.reads.last?.name == "fights" && !model.busy }
    #expect(!model.relatedFilter && spy.bodies.count == 6)
    #expect(spy.reads.last?.sortColumn == "name" && spy.reads.last?.filters == [filter])
}

@MainActor private func a3680Fights() async throws -> (DataRequests, Int) {
    let spy = DataRequests()
    try await spy.opened("fights")
    let model = spy.model
    let index = try #require(model.rows?.columns.firstIndex { $0.name == "created_by" })
    model.selectCell(row: 0, column: index)
    model.structure = DataSample.fightStructure
    return (spy, index)
}

@MainActor @Test func a3680_distinctOutgoingRoutesUseEveryCompositeColumnInOrderAndNeverOfferIncomingRows() async throws {
    let (spy, i) = try await a3680Fights()
    let model = spy.model
    model.selectCell(row: 0, column: 0)
    let incoming = try #require(model.keySelection)
    #expect(model.outgoingKeys(from: incoming).isEmpty)
    var key = try #require(DataSample.fightStructure.keysOut.first)
    key.name = "membership"
    key.fromColumns = ["created_by", "id"]
    key.toName = "fight_members"
    key.toColumns = ["user_id", "fight_id"]
    model.structure?.keysOut.append(key)
    model.selectCell(row: 0, column: i)
    let selected = try #require(model.keySelection)
    let values = try #require(model.rows?.rows.first?.cells)
    #expect(model.outgoingKeys(from: selected).map(\.toName) == ["profiles", "fight_members"])
    model.followForeignKey(key, from: selected)
    try await spy.settled()
    let filters = [
        BNDataFilter.with { $0.column = "user_id"; $0.op = .equal; $0.value = values[i].text },
        BNDataFilter.with { $0.column = "fight_id"; $0.op = .equal; $0.value = values[0].text },
    ]
    #expect(spy.reads.map(\.name) == ["fights", "fight_members"] && spy.reads.last?.filters == filters)
    #expect(model.rows?.rows.count == 1 && spy.bodies.count == 2)
}

@MainActor @Test func a3680_rejectsNullCutMaskedMissingMismatchedAndAmbiguousKeys() async throws {
    let (spy, i) = try await a3680Fights()
    let model = spy.model
    let page = try #require(model.rows)
    let original = try #require(DataSample.fightStructure.keysOut.first)
    for problem in ["null", "cut", "partial", "masked", "invalid", "column", "duplicate", "columns", "target", "type", "origin", "spoof"] {
        var row = page
        var structure = DataSample.fightStructure
        var key = original
        switch problem {
        case "null": row.rows[0].cells[i].isNull = true
        case "cut": row.rows[0].cells[i].cut = true
        case "partial": row.rows[0].cells[i].bytes += 1
        case "masked":
            row.rows[0].cells[i].text = "[omitted]"
            row.rows[0].cells[i].bytes = UInt64(row.rows[0].cells[i].text.utf8.count)
        case "invalid": row.rows[0].cells[i].text = String(repeating: "z", count: row.rows[0].cells[i].text.utf8.count)
        case "column": row.columns[i].type = "text"
        case "duplicate": structure.keysOut.append(key)
        case "columns": key.toColumns = ["id", "id"]
        case "target": key.toName = "unknown"
        case "type": key.toColumns = ["username"]
        case "origin": key.fromNamespace = "another"
        default: key.toName = "fight_standings"
        }
        structure.keysOut[0] = key
        model.structure = structure
        model.rows = row
        model.selectCell(row: 0, column: i)
        if let selection = model.keySelection {
            #expect(model.outgoingKeys(from: selection).isEmpty)
            model.followForeignKey(key, from: selection)
        }
        #expect(!model.busy && model.object == DataSample.fights && spy.bodies.count == 1)
    }
}

@MainActor @Test func a3680_rejectedReadsNeverDisplayReplayedFilterValuesOrRetryUnfiltered() async throws {
    for rejected in [true, false] {
        let (spy, _) = try await a3680Fights()
        let model = spy.model
        let selection = try #require(model.keySelection)
        let key = try #require(model.outgoingKeys(from: selection).first)
        let value = try #require(model.cell?.text)
        spy.respond = { _ in
            if rejected { throw CommandError(code: .invalidArgument, message: value) }
            return .dataResult(.with { $0.error.message = value })
        }
        model.followForeignKey(key, from: selection)
        try await spy.settled()
        let error = try #require(model.error)
        #expect(!error.isEmpty && !error.contains(value))
        #expect(model.rows == nil && model.relatedFilter && spy.bodies.count == 2)
    }
}

@MainActor @Test func a3680_staleGridCatalogAndSelectionActionsDoNotDispatch() async throws {
    for change in ["host", "workspace", "schema", "connection", "structure", "tab", "row", "cell", "multiple", "value", "transport"] {
        let (spy, i) = try await a3680Fights()
        let model = spy.model
        let selection = try #require(model.keySelection)
        let key = try #require(model.outgoingKeys(from: selection).first)
        switch change {
        case "host": model.hostID = "another"
        case "workspace": model.workspaceID = "second"
        case "schema": model.schemas[model.selectedID] = DataSample.schema
        case "connection": model.selectedID = DataSample.preview.connectionID
        case "structure": model.structure = nil
        case "tab": model.show(.console)
        case "row": model.selectCell(row: 1, column: i)
        case "cell": model.selectCell(row: 0, column: 0)
        case "multiple": model.selectCell(row: 1, column: i, mode: .range)
        case "value":
            model.rows?.rows[0].cells[i].text = "changed"
            model.selectCell(row: 0, column: i)
        default: model.request = { try DataSample.answer($0) }
        }
        model.loadForeignKeys(selection)
        model.followForeignKey(key, from: selection)
        #expect(!model.busy && spy.bodies.count == 1 && model.previousTable == nil)
    }
}

@MainActor @Test func a3680_sqliteUnnamedSelfReferenceCanClearAndReturnWithoutLosingTheOriginalSort() async throws {
    let spy = DataRequests()
    let model = spy.model
    model.open(DataSample.sqlite.connectionID)
    try await spy.settled()
    model.showTable(namespace: "main", name: "activities")
    try await spy.settled()
    model.sort("name")
    try await spy.settled()
    let object = try #require(model.object)
    let key = BNDataForeignKey.with {
        $0.fromNamespace = "main"
        $0.fromName = object.name
        $0.fromColumns = ["id"]
        $0.toNamespace = "main"
        $0.toName = object.name
        $0.toColumns = ["id"]
    }
    model.structure = .with { $0.object = object; $0.keysOut = [key] }
    model.selectCell(row: 0, column: 0)
    let selection = try #require(model.keySelection)
    let value = try #require(model.cell?.text)
    model.followForeignKey(key, from: selection)
    try await spy.settled()
    #expect(model.relatedFilter && spy.reads.last?.filters.first?.value == value)
    model.apply([])
    try await spy.settled()
    #expect(!model.relatedFilter && model.filters.isEmpty)
    model.backToTable(grid: model.gridID, revision: model.structureID)
    try await spy.settled()
    #expect(spy.reads.last?.sortColumn == "name" && spy.reads.count == 5)
}

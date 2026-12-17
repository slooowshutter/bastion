import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor
private func a4672Access() -> () -> Void {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    return { _ = app.perform(set, with: NSNumber(value: before), with: key) }
}

@MainActor
private func a4672Nodes(_ root: NSView, _ identifier: String) -> [AnyObject] {
    root.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [root]
    var seen = [ObjectIdentifier: AnyObject]()
    var found: [AnyObject] = []
    while let node = stack.popLast() {
        guard seen.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { continue }
        if node.accessibilityIdentifier?() == identifier { found.append(node) }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return found
}

@MainActor
private func a4672Button(_ root: NSView, _ id: String, line: Int = #line) async throws -> AnyObject {
    try await a923Until("enabled \(id) at line \(line)", seconds: 5) {
        a4672Nodes(root, id).first?.isAccessibilityEnabled?() == true
    }
    let nodes = a4672Nodes(root, id)
    try #require(nodes.count == 1)
    return try #require(nodes.first)
}

@MainActor @Test func a4672_onePinnedCellAndHeaderFollowBothAxesWithoutPaging() async throws {
    let restore = a4672Access()
    defer { restore() }
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let rows = try #require(model.rows)
    let last = rows.rows.count - 1, end = rows.columns.count - 1
    try #require(rows.more && last > 1 && end > 1)
    let root = NSHostingView(rootView: DataBrowserView(model: model))
    let window = host(root, size: NSSize(width: 960, height: 560))
    defer { window.close() }
    let keys = try #require(find(root, "data.grid.keys") as? DataGridKeys)
    #expect(keys.numberWidth == 0)
    let pin = try await a4672Button(root, "data.rows.pinFirst")
    try #require(pin.accessibilityPerformPress?() == true)
    try await a923Until("the pin toggle is reflected in the row gutter", seconds: 5) { root.layoutSubtreeIfNeeded(); return keys.numberWidth > 0 }
    let initial = try await a4672Button(root, "data.cell.0.0")
    let initialFrame = try #require(initial.accessibilityFrame?())
    let x = initialFrame.minX
    try #require(initial.accessibilityPerformPress?() == true)
    try await a923Until("the first column is selected", seconds: 5) { model.columnIndex == 0 && model.rowIndex == 0 }
    let first = try #require(model.inspectorFieldVisit)
    model.inspectField(end, from: model.filterSource, visit: first)
    let visibleWidth = DataLook.column + keys.numberWidth
    let lastX = keys.numberWidth + CGFloat(end) * DataLook.column
    try await a923Until("the final column fits beside the pinned column", seconds: 5) {
        root.layoutSubtreeIfNeeded()
        return keys.visibleRect.minX > 0 && keys.visibleRect.maxX >= lastX + DataLook.column
            && keys.visibleRect.minX + visibleWidth <= lastX
    }
    let pinned = try await a4672Button(root, "data.cell.0.0")
    let pinnedFrame = try #require(pinned.accessibilityFrame?())
    #expect(pinnedFrame.minX == x)
    let header = try await a4672Button(root, "data.sort.0")
    let headerFrame = try #require(header.accessibilityFrame?())
    #expect(headerFrame.minX == x)
    keys.pick(row: last - 1, column: end, revision: model.gridID, modifiers: [])
    keys.revealCell(row: last - 1, column: end, revision: model.gridID)
    let before = DataGridKeys.cellRect(row: last - 1, column: end)
    try await a923Until("the row above the last one is visible", seconds: 5) {
        root.layoutSubtreeIfNeeded()
        return keys.visibleRect.maxY >= before.maxY
    }
    let scalar = try #require(UnicodeScalar(NSEvent.SpecialKey.downArrow.rawValue))
    window.sendEvent(try #require(keyEvent(String(scalar))))
    // This window stays offscreen, so reflect the clip and draw the newly visible lazy rows.
    if let scroll = keys.enclosingScrollView { scroll.reflectScrolledClipView(scroll.contentView) }
    let target = DataGridKeys.cellRect(row: last, column: end)
    try await a923Until("the last row is selected and visible", seconds: 5) {
        root.layoutSubtreeIfNeeded()
        return keys.visibleRect.maxY >= target.maxY && model.rowIndex == last && model.columnIndex == end
    }
    let pixels = try #require(root.bitmapImageRepForCachingDisplay(in: root.bounds))
    root.cacheDisplay(in: root.bounds, to: pixels)
    let corner = try await a4672Button(root, "data.cell.\(last).0")
    let cornerFrame = try #require(corner.accessibilityFrame?())
    #expect(cornerFrame.minX == x)
    try #require(corner.accessibilityPerformPress?() == true)
    try await a923Until("the pinned cell is selected after scrolling", seconds: 5) { model.rowIndex == last && model.columnIndex == 0 }
    #expect(model.cell == rows.rows[last].cells[0] && window.firstResponder === keys)
    keys.revealCell(row: last, column: 0, revision: model.gridID)
    #expect(keys.visibleRect.minX > 0)
    let right = try #require(UnicodeScalar(NSEvent.SpecialKey.rightArrow.rawValue))
    window.sendEvent(try #require(keyEvent(String(right))))
    try await a923Until("the first unpinned column is fully visible", seconds: 5) {
        root.layoutSubtreeIfNeeded()
        return model.columnIndex == 1 && keys.visibleRect.minX == 0
    }
    #expect(spy.bodies.count == 1 && !model.busy && !window.isVisible)
}

@MainActor @Test func a4672_narrowFallbackUnpinAndSortKeepTheOriginalTableScope() async throws {
    let restore = a4672Access()
    defer { restore() }
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    model.selectCell(row: 1, column: 1)
    let root = NSHostingView(rootView: DataRowsView(model: model).buttonStyle(.plain))
    root.sizingOptions = []
    let window = host(root, size: NSSize(width: 560, height: 560))
    defer { window.close() }
    let keys = try #require(find(root, "data.grid.keys") as? DataGridKeys)
    let pin = try await a4672Button(root, "data.rows.pinFirst")
    try #require(pin.accessibilityPerformPress?() == true)
    try await spy.wait { root.layoutSubtreeIfNeeded(); return keys.numberWidth > 0 }
    window.setContentSize(NSSize(width: DataLook.column * 2, height: 560))
    try await spy.wait { root.layoutSubtreeIfNeeded(); return keys.numberWidth == 0 }
    window.setContentSize(NSSize(width: 560, height: 560))
    try await spy.wait { root.layoutSubtreeIfNeeded(); return keys.numberWidth > 0 }
    let unpin = try await a4672Button(root, "data.rows.pinFirst")
    try #require(unpin.accessibilityPerformPress?() == true)
    try await spy.wait { root.layoutSubtreeIfNeeded(); return keys.numberWidth == 0 }
    #expect(model.selectedRows == [1] && model.columnIndex == 1 && spy.bodies.count == 1)
    let again = try await a4672Button(root, "data.rows.pinFirst")
    try #require(again.accessibilityPerformPress?() == true)
    try await spy.wait { root.layoutSubtreeIfNeeded(); return keys.numberWidth > 0 }
    let old = model.gridID
    let sort = try await a4672Button(root, "data.sort.0")
    try #require(sort.accessibilityPerformPress?() == true)
    try await spy.wait { !model.busy && model.sortColumn == "id" }
    try await spy.wait {
        root.layoutSubtreeIfNeeded()
        guard let current = find(root, "data.grid.keys") as? DataGridKeys else { return false }
        return current.revision == model.gridID && current.numberWidth > 0
    }
    keys.pick(row: 1, column: 0, revision: old, modifiers: [])
    #expect(model.selectedRows.isEmpty && spy.reads.count == 2)
    model.showTable(namespace: "public", name: "fights")
    try await spy.settled()
    try await spy.wait {
        root.layoutSubtreeIfNeeded()
        guard let current = find(root, "data.grid.keys") as? DataGridKeys else { return false }
        return current.revision == model.gridID && current.numberWidth == 0
    }
    #expect(spy.bodies.count == 3 && !window.isVisible)
}

@MainActor @Test func a4672_onlyCompleteVerifiedCompositePositionsMarkTheSelectedCell() async throws {
    let restore = a4672Access()
    defer { restore() }
    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    var schema = DataSample.schema
    let index = try #require(schema.namespaces[0].objects.firstIndex { $0.name == "profiles" })
    schema.namespaces[0].objects[index].columns[1].keyPosition = 2
    model.schemas[model.selectedID] = schema
    model.showTable(namespace: "public", name: "profiles")
    try await spy.settled()
    model.selectCell(row: 0, column: 0)
    let root = NSHostingView(rootView: DataCellInspector(model: model).buttonStyle(.plain))
    let window = host(root, size: NSSize(width: 300, height: 440))
    defer { window.close() }
    try await spy.wait { a4672Nodes(root, "data.cell.primary").count == 1 }
    model.selectCell(row: 0, column: 2)
    try await spy.wait { a4672Nodes(root, "data.cell.primary").isEmpty }
    model.selectCell(row: 0, column: 1)
    try await spy.wait { a4672Nodes(root, "data.cell.primary").count == 1 }
    model.schemas[model.selectedID] = schema
    try await spy.wait { a4672Nodes(root, "data.cell.primary").isEmpty }
    schema.namespaces[0].objects[index].columns[1].keyPosition = 1
    model.schemas[model.selectedID] = schema
    model.showTable(namespace: "public", name: "profiles")
    try await spy.settled()
    model.selectCell(row: 0, column: 0)
    try await spy.wait { a4672Nodes(root, "data.cell.position").count == 1 }
    #expect(a4672Nodes(root, "data.cell.primary").isEmpty)
    #expect(spy.bodies.count == 2 && !window.isVisible)
}

@MainActor @Test func a4672_pinningAfterAStructureJumpKeepsTheReferenceInView() async throws {
    let restore = a4672Access()
    defer { restore() }
    let spy = DataRequests()
    let model = spy.model
    spy.respond = { body in
        if case .readDataStructure = body {
            var table = DataSample.fightStructure
            table.keysOut[0].toColumns = ["created_at"]
            return .dataStructure(table)
        }
        return try DataSample.answer(body)
    }
    try await spy.opened("fights")
    model.show(.structure)
    try await spy.settled()
    model.showStructureKey(0, outgoing: true, position: nil, grid: model.gridID, revision: model.structureID)
    try await spy.settled()
    let column = try #require(model.columnReveal?.indices.first)
    try #require(model.rows?.columns[column].name == "created_at")
    let root = NSHostingView(rootView: DataRowsView(model: model).buttonStyle(.plain))
    let window = host(root, size: NSSize(width: 540, height: 480))
    defer { window.close() }
    let keys = try #require(find(root, "data.grid.keys") as? DataGridKeys)
    try await spy.wait { root.layoutSubtreeIfNeeded(); return keys.visibleRect.minX > 0 }
    let pin = try await a4672Button(root, "data.rows.pinFirst")
    try #require(pin.accessibilityPerformPress?() == true)
    try await spy.wait {
        root.layoutSubtreeIfNeeded()
        let x = keys.numberWidth + CGFloat(column) * DataLook.column
        return keys.numberWidth > 0 && keys.visibleRect.minX + keys.numberWidth + DataLook.column <= x
            && keys.visibleRect.maxX >= x + DataLook.column
    }
    #expect(model.cell == nil && spy.bodies.count == 3 && !window.isVisible)
}

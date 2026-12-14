import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor
private func a4136Access() -> () -> Void {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    return { _ = app.perform(set, with: NSNumber(value: before), with: key) }
}

@MainActor
private func a4136Node(_ root: NSView, _ suffix: String) -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    var queue: [AnyObject] = [root]
    var seen = Set<ObjectIdentifier>()
    var index = 0
    while index < queue.count {
        let element = queue[index]
        index += 1
        guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
        if element.accessibilityIdentifier?() == "data.cell." + suffix { return element }
        queue += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a4136_wideInspectorRevealsLastLoadedCellAndHandsBackToKeyboard() async throws {
    let restore = a4136Access()
    defer { restore() }
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let rows = try #require(model.rows)
    let i = rows.rows.count - 1
    let j = rows.columns.count - 1
    try #require(rows.more && i > 1 && j > 1)
    model.selectCell(row: i - 1, column: j)
    let root = NSHostingView(rootView: DataBrowserView(model: model))
    let window = host(root, size: NSSize(width: 960, height: 560))
    defer { window.close() }
    let keys = try #require(find(root, "data.grid.keys") as? DataGridKeys)
    try await waitUntil("the mounted inspector's Next row control", seconds: 5) {
        a4136Node(root, "next")?.isAccessibilityEnabled?() == true
    }
    try #require(a4136Node(root, "next")?.accessibilityPerformPress?() == true)
    let target = DataGridKeys.cellRect(row: i, column: j)
    try await waitUntil("last row and full cell in view, viewport \(keys.visibleRect), cell \(target), reads \(spy.reads.count)", seconds: 5) {
        a4136Node(root, "next")?.isAccessibilityEnabled?() == false && keys.visibleRect.contains(target)
    }
    #expect(keys.visibleRect.minX > 0 && keys.visibleRect.minY > 0)
    #expect(model.cell == rows.rows[i].cells[j] && model.selectedRows == IndexSet(integer: i))
    #expect(model.rowIndex == i && model.columnIndex == j)
    try #require(a4136Node(root, "previous")?.accessibilityPerformPress?() == true)
    try await waitUntil("Previous row kept the column", seconds: 5) { model.rowIndex == i - 1 && model.columnIndex == j }
    try #require(window.makeFirstResponder(keys))
    let scalar = try #require(UnicodeScalar(NSEvent.SpecialKey.upArrow.rawValue))
    window.sendEvent(try #require(keyEvent(String(scalar))))
    try await waitUntil("keyboard moved up after inspector navigation", seconds: 5) {
        a4136Node(root, "next")?.isAccessibilityEnabled?() == true && model.rowIndex == i - 2
    }
    #expect(model.columnIndex == j && model.cell == rows.rows[i - 2].cells[j])
    #expect(spy.bodies.count == 1 && !model.busy && !window.isVisible)
}

@MainActor @Test func a4136_compactInspectorShowsOnlyLoadedFilteredRowsAndStopsAtRaggedCells() async throws {
    let restore = a4136Access()
    defer { restore() }
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    var rows = try #require(model.rows)
    rows.rows = Array(rows.rows.prefix(3))
    rows.rows[1].cells[1] = BNDataCell()
    rows.rows[2].cells = [rows.rows[2].cells[0]]
    rows.more = true
    model.filters = [.with { $0.column = "id"; $0.op = .notNull }]
    model.rows = rows
    model.selectCell(row: 0, column: 1)
    let root = NSHostingView(rootView: DataCellInspector(model: model).buttonStyle(.plain))
    let window = host(root, size: NSSize(width: 300, height: 440))
    defer { window.close() }
    try await spy.wait {
        a4136Node(root, "position") != nil && a4136Node(root, "previous")?.isAccessibilityEnabled?() == false
    }
    let position = DataCellInspector.position(0, rows: rows, filtered: true)
    #expect(position == "Row 1 of 3 loaded · Filtered · More available")
    let next = try #require(a4136Node(root, "next"))
    let frame = try #require(next.accessibilityFrame?())
    #expect(frame.width > 0 && frame.intersects(window.frame))
    try #require(next.accessibilityPerformPress?() == true)
    try await spy.wait {
        model.rowIndex == 1 && a4136Node(root, "next")?.isAccessibilityEnabled?() == false
    }
    #expect(model.cell?.text.isEmpty == true && model.columnIndex == 1)
    try #require(a4136Node(root, "previous")?.accessibilityPerformPress?() == true)
    try await spy.wait { model.rowIndex == 0 }
    rows.rows.removeAll()
    rows.more = false
    model.rows = rows
    try await spy.wait { a4136Node(root, "next") == nil && a4136Node(root, "position") == nil }
    #expect(model.cell == nil && spy.bodies.count == 1 && !window.isVisible)
}

@MainActor @Test func a4136_rejectStepsFromStaleSelectionsPendingReadsAndIdenticalReplacements() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    model.selectCell(row: 0, column: 1)
    let first = model.filterSource
    model.selectCell(row: 0, column: 2)
    model.stepInspector(to: 1, from: first)
    #expect(model.rowIndex == 0 && model.columnIndex == 2)
    let pending = model.filterSource
    model.sort("username")
    try #require(model.busy)
    model.stepInspector(to: 1, from: pending)
    #expect(model.rowIndex == 0)
    try await spy.settled()
    model.selectCell(row: 0, column: 2)
    let replacement = model.filterSource
    let page = try #require(model.rows)
    model.rows = page
    model.selectCell(row: 0, column: 2)
    model.stepInspector(to: 1, from: replacement)
    #expect(model.rowIndex == 0)
    let current = model.filterSource
    model.stepInspector(to: 2, from: current)
    #expect(model.rowIndex == 0)
    model.stepInspector(to: 1, from: current)
    #expect(model.rowIndex == 1 && model.columnIndex == 2)
    let old = model.filterSource
    model.show(.console)
    model.stepInspector(to: 2, from: old)
    #expect(model.cell == nil && spy.bodies.count == 2)
}

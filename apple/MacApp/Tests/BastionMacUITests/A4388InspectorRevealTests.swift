import AppKit
import BastionKit
import Combine
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a4388Field(_ root: NSView, name: String) -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [root]
    var seen = Set<ObjectIdentifier>()
    while let node = stack.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityRole?() == NSAccessibility.Role.button,
           node.accessibilityIdentifier?()?.hasPrefix("data.sort.") != true,
           node.accessibilityLabel?()?.hasPrefix(name) == true { return node }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a4388_inspectorFieldRevealsTheDistantColumnOnTheSameRow() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let rows = try #require(model.rows)
    let column = rows.columns.count - 1
    let row = 1
    let name = rows.columns[column].name
    model.selectCell(row: row, column: 0)
    let root = NSHostingView(rootView: DataBrowserView(model: model))
    let window = host(root, size: NSSize(width: 960, height: 720))
    defer { window.close() }
    let keys = try #require(find(root, "data.grid.keys") as? DataGridKeys)
    let target = DataGridKeys.cellRect(row: row, column: column)
    try await spy.wait { a4388Field(root, name: name)?.isAccessibilityEnabled?() == true }
    try #require(!keys.visibleRect.intersects(target))
    var moves: [DataKeySelection] = []
    let watch = model.inspectorMoves.sink { moves.append($0) }
    defer { watch.cancel() }
    try #require(a4388Field(root, name: name)?.accessibilityPerformPress?() == true)
    try await spy.wait { model.columnIndex == column }
    #expect(model.rowIndex == row && model.selectedRows == IndexSet(integer: row))
    #expect(model.cell == rows.rows[row].cells[column])
    try #require(moves == [.init(grid: model.gridID, revision: model.structureID, row: row, column: column)])
    try await spy.wait {
        root.layoutSubtreeIfNeeded()
        return keys.visibleRect.contains(target)
    }
    #expect(spy.bodies.count == 1 && !model.busy && !window.isVisible)
}

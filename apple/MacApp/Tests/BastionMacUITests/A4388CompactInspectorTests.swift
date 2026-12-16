import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4388_compactInspectorPopoverMovesTheGridAndDisablesAnIncompleteRow() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    model.selectCell(row: 1, column: 1)
    var page = try #require(model.rows)
    let column = page.columns.count - 2
    // Mount the popover's content beside the compact browser without showing a separate window.
    let root = NSHostingView(rootView: HStack(spacing: 0) {
        DataBrowserView(model: model).frame(width: 600)
        DataBrowserPopover(model: model, presented: .constant(true), panel: .cell)
    }.buttonStyle(.plain))
    let window = host(root, size: NSSize(width: 900, height: 540))
    defer { window.close() }
    let keys = try #require(find(root, "data.grid.keys") as? DataGridKeys)
    @MainActor func field() -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let next = stack.popLast() {
            guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
            if next.accessibilityIdentifier?() == "data.cell.field.\(column)" { return next }
            stack += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    try await spy.wait { field()?.isAccessibilityEnabled?() == true }
    try #require(field()?.accessibilityPerformPress?() == true)
    try await spy.wait {
        root.layoutSubtreeIfNeeded()
        return model.columnIndex == column && keys.visibleRect.contains(DataGridKeys.cellRect(row: 1, column: column))
    }
    #expect(model.rowIndex == 1 && model.selectedRows == [1])
    page.rows[1].cells.removeLast()
    model.rows = page
    model.selectCell(row: 1, column: 1)
    try await spy.wait { field()?.isAccessibilityEnabled?() == false }
    #expect(model.rowIndex == 1 && model.columnIndex == 1)
    #expect(spy.bodies.count == 1 && !model.busy && !window.isVisible)
}

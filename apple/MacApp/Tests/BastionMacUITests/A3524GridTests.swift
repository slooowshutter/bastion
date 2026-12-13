import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor
private func a3524Key(_ key: NSEvent.SpecialKey, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
    let scalar = try #require(UnicodeScalar(key.rawValue))
    return try #require(keyEvent(String(scalar), flags))
}

@MainActor
private func a3524Host(_ view: some View, width: Int = 960) throws -> (NSWindow, DataGridKeys) {
    let root = NSHostingView(rootView: view)
    let window = host(root, size: NSSize(width: width, height: 480))
    let keys = try #require(find(root, "data.grid.keys") as? DataGridKeys)
    return (window, keys)
}

@MainActor
private func a3524PressCell(_ root: NSView) throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    root.layoutSubtreeIfNeeded()
    var pending: [AnyObject] = [root]
    while let element = pending.popLast() {
        if element.accessibilityIdentifier?() == "data.cell.0.0" {
            let label = try #require(element.accessibilityLabel?())
            #expect(label.contains("Row 1") && label.contains("id"))
            try #require(element.accessibilityPerformPress?() == true)
            return
        }
        pending += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    Issue.record("Missing accessible first cell.")
}

@MainActor @Test func a3524_accessibleCellFocusArrowsTabEscapeAndInertEdits() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let (window, keys) = try a3524Host(DataBrowserView(model: model))
    defer { window.close() }
    let root = try #require(window.contentView)
    try a3524PressCell(root)
    #expect(window.firstResponder === keys && model.rowIndex == 0 && model.columnIndex == 0)
    window.sendEvent(try a3524Key(.upArrow))
    window.sendEvent(try a3524Key(.leftArrow))
    #expect(model.rowIndex == 0 && model.columnIndex == 0)
    window.sendEvent(try a3524Key(.downArrow))
    window.sendEvent(try a3524Key(.rightArrow))
    #expect(model.rowIndex == 1 && model.columnIndex == 1)
    window.sendEvent(try a3524Key(.tab))
    #expect(model.columnIndex == 2)
    window.sendEvent(try a3524Key(.tab, .shift))
    #expect(model.columnIndex == 1)
    for action: NSEvent.SpecialKey in [.enter, .carriageReturn, .delete, .deleteForward, .backspace] {
        window.sendEvent(try a3524Key(action))
    }
    #expect(model.cell == model.rows?.rows[1].cells[1])
    window.sendEvent(try #require(keyEvent("\u{1b}", code: escapeKey)))
    #expect(window.firstResponder !== keys)
    _ = keys.performKeyEquivalent(with: try a3524Key(.rightArrow))
    #expect(model.columnIndex == 1 && spy.bodies.count == 1)
}

@MainActor @Test func a3524_rangesAndTogglesFollowTheCursorAndRejectOldClicks() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let (window, keys) = try a3524Host(DataRowsView(model: model))
    defer { window.close() }
    let revision = model.gridID
    keys.pick(row: 4, column: 0, revision: revision, modifiers: [])
    keys.pick(row: 1, column: 1, revision: revision, modifiers: .shift)
    #expect(model.selectedRows == IndexSet(integersIn: 1...4))
    keys.pick(row: 7, column: 2, revision: revision, modifiers: .command)
    keys.pick(row: 2, column: 3, revision: revision, modifiers: .command)
    #expect(model.selectedRows == [1, 3, 4, 7])
    #expect(model.cell == model.rows?.rows[2].cells[3] && spy.bodies.count == 1)
    model.apply([.with { $0.column = "city"; $0.op = .equal; $0.value = "Paris" }])
    try await spy.settled()
    window.contentView?.layoutSubtreeIfNeeded()
    keys.pick(row: 0, column: 0, revision: revision, modifiers: [])
    #expect(model.selectedRows.isEmpty && model.cell == nil && spy.reads.count == 2)
}

@MainActor @Test func a3524_cursorScrollsToTheLastLoadedCellWithoutFetchingMore() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let (window, keys) = try a3524Host(DataRowsView(model: model), width: 530)
    defer { window.close() }
    let rows = try #require(model.rows)
    try #require(rows.more)
    let i = rows.rows.count - 1
    let j = rows.columns.count - 1
    keys.pick(row: i - 1, column: j - 1, revision: model.gridID, modifiers: [])
    window.contentView?.layoutSubtreeIfNeeded()
    window.sendEvent(try a3524Key(.downArrow))
    window.sendEvent(try a3524Key(.rightArrow))
    window.contentView?.layoutSubtreeIfNeeded()
    let target = DataGridKeys.cellRect(row: i, column: j)
    #expect(keys.visibleRect.contains(target))
    #expect(keys.visibleRect.minY > 0 && keys.visibleRect.minX > 0)
    window.sendEvent(try a3524Key(.downArrow))
    #expect(model.rowIndex == i && model.columnIndex == j && spy.bodies.count == 1 && !model.busy)
    window.sendEvent(try a3524Key(.tab))
    #expect(window.firstResponder !== keys)
}

@MainActor @Test func a3524_spaceOpensCompactInspectorWithoutFetchingAndRejectsStaleKeys() async throws {
    @MainActor final class Open { var value = false }
    let state = Open()
    let open = Binding(get: { state.value }, set: { state.value = $0 })
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let (window, keys) = try a3524Host(DataRowsView(model: model, inspecting: open), width: 500)
    defer { window.close() }
    keys.pick(row: 1, column: 4, revision: model.gridID, modifiers: [])
    window.sendEvent(try #require(keyEvent(" ")))
    #expect(state.value && model.cell?.cut == true && spy.bodies.count == 1)
    window.sendEvent(try #require(keyEvent("\u{1b}", code: escapeKey)))
    #expect(!state.value)
    model.show(.console)
    _ = keys.performKeyEquivalent(with: try a3524Key(.downArrow))
    #expect(model.selectedRows.isEmpty && spy.bodies.count == 1)
}

@MainActor @Test func a3524_missingCellsAndChangedContextsClearTheCursor() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    model.selectCell(row: 0, column: 0)
    model.rows?.rows[1].cells = []
    model.selectCell(row: 1, column: 2)
    #expect(model.selectedRows.isEmpty && model.cell == nil)
    model.selectCell(row: 0, column: 0)
    model.workspaceID = "elsewhere"
    #expect(model.cell == nil)
    model.selectCell(row: 0, column: 0)
    model.hostID = "other"
    #expect(model.cell == nil && spy.bodies.count == 1)
}

@MainActor @Test func a3524_editorOwnsItsKeysAndTableSwitchInvalidatesPreviousCallbacks() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let (window, keys) = try a3524Host(DataRowsView(model: model))
    defer { window.close() }
    let old = model.gridID
    keys.pick(row: 1, column: 1, revision: old, modifiers: [])
    for modifier: NSEvent.ModifierFlags in [.command, .option, .shift, .control] {
        let event = try a3524Key(.rightArrow, modifier)
        #expect(!keys.performKeyEquivalent(with: event))
    }
    let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 120, height: 40))
    if #available(macOS 15, *) { editor.writingToolsBehavior = .none }
    window.contentView?.addSubview(editor)
    try #require(window.makeFirstResponder(editor))
    editor.insertText("name", replacementRange: editor.selectedRange())
    window.sendEvent(try a3524Key(.leftArrow))
    #expect(editor.string == "name" && editor.selectedRange().location == 3)
    #expect(model.rowIndex == 1 && model.columnIndex == 1 && spy.bodies.count == 1)
    model.showTable(namespace: "public", name: "fights")
    try await spy.settled()
    window.contentView?.layoutSubtreeIfNeeded()
    keys.pick(row: 1, column: 1, revision: old, modifiers: [])
    #expect(model.cell == nil && model.selectedRows.isEmpty && spy.reads.last?.name == "fights")
}

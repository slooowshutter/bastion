import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a4281Rows(_ spy: DataRequests) async throws -> Int {
    try await spy.opened()
    var rows = try #require(spy.model.rows)
    let column = try #require(rows.columns.firstIndex { $0.name == "avatar_url" })
    let text = iconPNG(36, 24).base64EncodedString()
    let cell = BNDataCell.with { $0.text = text; $0.bytes = UInt64(text.utf8.count) }
    rows.rows[0].cells[column] = cell
    rows.rows[1].cells[column] = cell
    spy.model.rows = rows
    spy.model.selectCell(row: 0, column: column)
    spy.bodies.removeAll()
    return column
}

@MainActor private func a4281Mount(_ model: DataModel) throws -> (NSWindow, DataGridKeys, DataGridImage) {
    let area = NSRect(x: 0, y: 0, width: 1000, height: 640)
    let page = NSHostingView(rootView: DataBrowserView(model: model))
    let container = NSView(frame: area)
    page.frame = area
    container.addSubview(page)
    let window = host(container, size: area.size)
    let keys = try #require(find(page, "data.grid.keys") as? DataGridKeys)
    let image = try #require(model.imageControl)
    try #require(image.window === window && !window.isVisible && !window.isKeyWindow)
    try #require(window.makeFirstResponder(keys))
    return (window, keys, image)
}

@MainActor @Test func a4281_spaceOpensInlineAndEscapeClosesBeforeLeavingGrid() async throws {
    let spy = DataRequests()
    _ = try await a4281Rows(spy)
    let model = spy.model
    let original = model.rows
    let (window, keys, control) = try a4281Mount(model)
    defer { window.close() }
    let source = try #require(model.inspectedImage)
    let space = try #require(keyEvent(" "))
    let escape = try #require(keyEvent("\u{1b}", code: escapeKey))
    let initialHeight = control.bounds.height
    #expect(!control.isOpen(source))
    for flag: NSEvent.ModifierFlags in [.shift, .command, .option, .control, .function] {
        _ = keys.performKeyEquivalent(with: try #require(keyEvent(" ", flag)))
        #expect(!control.isOpen(source))
    }
    window.sendEvent(space)
    try #require(control.isOpen(source))
    try await a923Until("the inline preview replaces View as Image") {
        window.contentView?.layoutSubtreeIfNeeded()
        return control.bounds.height > initialHeight
    }
    #expect(model.rows == original && window.firstResponder === keys)
    window.sendEvent(escape)
    #expect(!control.isOpen(source) && window.firstResponder === keys)
    window.sendEvent(escape)
    #expect(window.firstResponder !== keys)
    _ = keys.performKeyEquivalent(with: space)
    #expect(!control.isOpen(source) && spy.bodies.isEmpty && !window.isVisible)
}

@MainActor @Test func a4281_retiredControlCannotFollowMatchingBytesOrGridChanges() async throws {
    let spy = DataRequests()
    let column = try await a4281Rows(spy)
    let model = spy.model
    let (window, keys, control) = try a4281Mount(model)
    defer { window.close() }
    let original = try #require(model.inspectedImage)
    control.present(true, for: original)
    try #require(control.isOpen(original))
    let down = try #require(UnicodeScalar(NSEvent.SpecialKey.downArrow.rawValue))
    window.sendEvent(try #require(keyEvent(String(down))))
    #expect(model.rowIndex == 1 && model.columnIndex == column && !control.isOpen(original))
    model.selectCell(row: 0, column: column)
    let reselected = try #require(model.inspectedImage)
    #expect(reselected != original && reselected.source == original.source)
    control.present(true, for: original)
    #expect(!control.isOpen(original))
    try await a923Until("a new image control mounted for the reselected cell") {
        window.contentView?.layoutSubtreeIfNeeded()
        guard let current = model.imageControl else { return false }
        return current !== control && current.window === window && !current.bounds.isEmpty
    }
    let fresh = try #require(model.imageControl)
    try #require(fresh !== control && !fresh.isOpen(reselected))
    window.sendEvent(try #require(keyEvent(" ")))
    try #require(fresh.isOpen(reselected))
    control.present(false, for: original)
    #expect(fresh.isOpen(reselected))
    let rows = model.rows
    model.rows = rows
    model.selectCell(row: 0, column: column)
    fresh.present(true, for: reselected)
    #expect(!fresh.isOpen(reselected) && model.inspectedImage?.cell.grid != reselected.cell.grid)
    model.schemas.removeAll()
    #expect(model.inspectedImage == nil)
    model.selectedID = DataSample.preview.connectionID
    _ = keys.performKeyEquivalent(with: try #require(keyEvent(" ")))
    #expect(!fresh.isOpen(reselected) && model.cell == nil && spy.bodies.isEmpty && !window.isVisible)
}

@MainActor @Test func a4281_coveredOrUnfocusedInspectorAndRejectedCellsStayClosed() async throws {
    let spy = DataRequests()
    let column = try await a4281Rows(spy)
    let model = spy.model
    let (window, keys, control) = try a4281Mount(model)
    defer { window.close() }
    let content = try #require(window.contentView)
    let image = try #require(model.inspectedImage)
    let space = try #require(keyEvent(" "))
    let cover = NSView(frame: content.bounds)
    content.addSubview(cover)
    window.sendEvent(space)
    control.present(true, for: image)
    #expect(!control.isOpen(image))
    cover.removeFromSuperview()
    let editor = NSTextView(frame: content.bounds)
    if #available(macOS 15, *) { editor.writingToolsBehavior = .none }
    content.addSubview(editor)
    try #require(window.makeFirstResponder(editor))
    _ = keys.performKeyEquivalent(with: space)
    control.present(true, for: image)
    #expect(!control.isOpen(image))
    editor.removeFromSuperview()
    try #require(window.makeFirstResponder(keys))

    model.selectCell(row: 1, column: column, mode: .range)
    window.sendEvent(space)
    #expect(model.inspectedImage == nil && !control.isOpen(image))
    model.selectCell(row: 0, column: 0)
    window.sendEvent(space)
    #expect(model.inspectedImage == nil)
    let original = try #require(model.rows?.rows.first?.cells[column])
    #expect(!DataImage.Source.cell(original, .with { $0.name = "access_token" }).completeCell)
    var cut = original, empty = original, wrongSize = original
    cut.cut = true
    empty.isNull = true
    wrongSize.bytes += 1
    for invalid in [cut, empty, wrongSize] {
        model.rows?.rows[0].cells[column] = invalid
        model.selectCell(row: 0, column: column)
        window.contentView?.layoutSubtreeIfNeeded()
        window.sendEvent(space)
        #expect(model.inspectedImage == nil && !control.isOpen(image))
    }
    #expect(model.cell == wrongSize && spy.bodies.isEmpty && !window.isVisible)
}

@MainActor @Test func a4281_compactSpaceOpensOnlyTheInspectorAndShowAllStaysExplicit() async throws {
    @MainActor final class State { var open = false }
    let state = State()
    let inspecting = Binding(get: { state.open }, set: { state.open = $0 })
    let spy = DataRequests()
    let column = try await a4281Rows(spy)
    let model = spy.model
    let full = try #require(model.cell)
    let root = NSHostingView(rootView: DataRowsView(model: model, inspecting: inspecting))
    let window = host(root, size: NSSize(width: 520, height: 480))
    defer { window.close() }
    let keys = try #require(find(root, "data.grid.keys") as? DataGridKeys)
    try #require(window.makeFirstResponder(keys))
    window.sendEvent(try #require(keyEvent(" ")))
    #expect(state.open && model.imageControl == nil && spy.bodies.isEmpty)
    window.sendEvent(try #require(keyEvent("\u{1b}", code: escapeKey)))
    #expect(!state.open && window.firstResponder === keys)
    model.rows?.rows[0].cells[column].cut = true
    model.selectCell(row: 0, column: column)
    root.layoutSubtreeIfNeeded()
    window.sendEvent(try #require(keyEvent(" ")))
    #expect(state.open && model.inspectedImage == nil && model.canShowAll && spy.bodies.isEmpty)
    spy.respond = { _ in .dataResult(.with { $0.rows = [.with { $0.cells = [full] }] }) }
    model.showAll()
    try await spy.settled()
    let image = try #require(model.inspectedImage)
    guard case .cell(let loaded, _, let expanded) = image.source else {
        Issue.record("Expected a complete table cell")
        return
    }
    #expect(expanded && loaded == full && model.imageControl == nil && spy.bodies.count == 1 && !window.isVisible)
}

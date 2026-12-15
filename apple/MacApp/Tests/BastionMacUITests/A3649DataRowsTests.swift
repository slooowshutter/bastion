import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func cell49(_ text: String, cut: Bool = false) -> BNDataCell {
    .with { $0.text = text; $0.cut = cut }
}

@Test func a3649_onlyExplicitCompleteInstantsGetLocalAndUTCReadings() throws {
    let source = cell49("2026-01-02 01:15:12.005400+05:30")
    let zone = try #require(TimeZone(identifier: "Europe/Paris"))
    let first = try #require(DataCellPresentation.time(source, type: "timestamp(6) with time zone", zone: zone))
    #expect(first.utc == "2026-01-01T19:45:12.005400Z")
    let second = try #require(DataCellPresentation.time(cell49("2026-01-01T19:45:12Z"), type: "timestamptz", zone: zone))
    #expect(!first.local.isEmpty && first.local == second.local)
    #expect(DataCellPresentation.time(cell49("2026-01-01 19:45:12-04"), type: "timestamptz")?.utc == "2026-01-01T23:45:12Z")
    #expect(DataCellPresentation.time(source, type: "timestamp without time zone") == nil)
    #expect(DataCellPresentation.time(source, type: "text") == nil)
    #expect(DataCellPresentation.time(cell49(source.text, cut: true), type: "timestamptz") == nil)
    for invalid in ["2026-02-29 12:00:00+00", "2026-02-28 12:00:00", "2026-02-28 12:00:00-00:00",
                    "2026-02-28 12:00:00+01:62", "2026-02-28 12:00:00+99", "infinity", "2026-02-28 12:00:00 CET"] {
        #expect(DataCellPresentation.time(cell49(invalid), type: "timestamptz") == nil)
    }
}

@MainActor @Test func a3649_detailDistinguishesNullEmptyAndTruncationWithoutChangingValue() {
    #expect(DataCellPresentation.detail(.with { $0.isNull = true }, type: "text") == "This cell is empty.")
    #expect(DataCellPresentation.detail(cell49(""), type: "text") == "Empty string")
    #expect(DataCellPresentation.detail(cell49("é🐻"), type: "text") == "2 characters")
    var preview = cell49("é", cut: true)
    #expect(DataCellPresentation.detail(preview, type: "text") == "Partial value. Total size unavailable.")
    preview.bytes = 19
    #expect(DataCellPresentation.detail(preview, type: "text") == "2 of 19 bytes")
    #expect(DataCellPresentation.detail(preview, type: "BLOB") == "Partial value · 19 bytes total")
    #expect(DataCellLabel.singleLine(preview) == "é…")
    #expect(DataCellPresentation.numeric(cell49("-120.30"), type: "numeric(9,2)"))
    #expect(DataCellPresentation.numeric(cell49("1e+20"), type: "REAL"))
    #expect(!DataCellPresentation.numeric(cell49("not a number"), type: "integer"))
    #expect(!DataCellPresentation.numeric(cell49("123"), type: "text"))
    #expect(!DataCellPresentation.numeric(cell49("123", cut: true), type: "integer"))
}

@MainActor
private func enhance49() -> () -> Void {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    return { _ = app.perform(set, with: NSNumber(value: before), with: key) }
}

@MainActor
private func node49(_ root: NSView, _ id: String) -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    // Keep AX wrappers alive while traversing. AppKit may otherwise reuse
    // an address in another branch of the newly populated grid.
    var queue: [AnyObject] = [root]
    var next = 0
    var seen = Set<ObjectIdentifier>()
    while next < queue.count {
        let item = queue[next]
        next += 1
        guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
        if item.accessibilityIdentifier?() == id { return item }
        if id == "data.apply", item.accessibilityLabel?() == "Apply" { return item }
        queue += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor
private func press49(_ root: NSView, _ id: String) throws {
    let button = try #require(node49(root, id))
    try #require(button.accessibilityPerformPress?() == true)
}

@MainActor @Test func a3649_thirdHeaderClickRestoresDefaultOrderBeforePaging() async throws {
    let restore = enhance49()
    defer { restore() }
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let grid = NSHostingView(rootView: DataRowsView(model: model).buttonStyle(.plain))
    let owner = host(grid, size: NSSize(width: 940, height: 480))
    defer { owner.close() }
    model.selectCell(row: 0, column: 1)
    for count in 2...4 {
        try press49(grid, "data.sort.1")
        try await spy.wait { spy.reads.count == count && !model.busy }
        #expect(model.cell == nil && model.selectedRows.isEmpty)
    }
    #expect(spy.reads.map(\.sortColumn) == ["", "username", "username", ""])
    #expect(spy.reads.map(\.descending) == [false, false, true, false])
    let previous = try #require(model.rows?.rows.count)
    model.more()
    try await spy.settled()
    #expect(spy.reads.map(\.offset) == [0, 0, 0, 0, UInt64(previous)])
    #expect(spy.reads.last?.sortColumn.isEmpty == true)
}

@MainActor @Test func a3649_noMatchesCanResetTheVisibleFilterAndItsEditor() async throws {
    let restore = enhance49()
    defer { restore() }
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    model.apply([.with { $0.column = "city"; $0.op = .equal; $0.value = "Nowhere in the fixture" }])
    try await spy.settled()
    try #require(model.rows?.rows.isEmpty == true)
    model.filterOpen = true
    let grid = NSHostingView(rootView: DataRowsView(model: model).buttonStyle(.plain).background(DataLook.work))
    let owner = host(grid, size: NSSize(width: 940, height: 480))
    defer { owner.close() }
    try await spy.wait { node49(grid, "data.filter.reset") != nil }
    Attachment.record(try Snapshotter.png(of: grid, size: grid.frame.size, scale: 1), named: "a3649-empty.png")
    try press49(grid, "data.filter.reset")
    try await spy.wait { spy.reads.count == 3 && !model.busy && node49(grid, "data.apply") != nil }
    #expect(node49(grid, "data.filter.reset") == nil)
    #expect(model.filters.isEmpty && model.rows?.rows.isEmpty == false)
    try press49(grid, "data.apply")
    try await spy.wait { spy.reads.count == 4 && !model.busy }
    #expect(spy.reads.suffix(2).allSatisfy { $0.filters.isEmpty && $0.offset == 0 })
}

@MainActor @Test func a3649_inspectorFollowsTheCellAndWithholdsStaleSchemaFacts() async throws {
    let restore = enhance49()
    defer { restore() }
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    var rows = try #require(model.rows)
    let index = try #require(rows.columns.firstIndex { $0.name == "created_at" })
    rows.rows[0].cells[index] = cell49("2026-06-20 11:15:12+01")
    model.rows = rows
    model.selectCell(row: 0, column: 1)
    let root = NSHostingView(rootView: DataCellInspector(model: model).buttonStyle(.plain).background(DataLook.work))
    let owner = host(root, size: NSSize(width: 336, height: 610))
    defer { owner.close() }
    try await spy.wait { node49(root, "data.cell.comment") != nil }
    #expect(model.rowColumns?[1].comment == DataSample.profiles.columns[1].comment)
    model.selectCell(row: 0, column: index)
    try await spy.wait { node49(root, "data.cell.comment") == nil && model.cell?.text == "2026-06-20 11:15:12+01" }
    Attachment.record(try Snapshotter.png(of: root, size: root.frame.size, scale: 1), named: "a3649-time.png")
    let unchanged = rows == model.rows
    #expect(unchanged && spy.bodies.count == 1)
    rows.columns[1].type = "integer"
    model.rows = rows
    #expect(model.rowColumns == nil)
    rows.columns[1].type = DataSample.profiles.columns[1].type
    model.rows = rows
    #expect(model.rowColumns != nil)
    model.workspaceID = "another"
    #expect(model.rowColumns == nil && model.cell == nil && spy.bodies.count == 1)
}

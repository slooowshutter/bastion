import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a4674Open(_ spy: DataRequests) async throws {
    try await spy.opened()
    spy.model.selectCell(row: 1, column: 4)
    try #require(spy.model.canShowAll)
    spy.bodies.removeAll()
}

@MainActor @Test func a4674_showAllNeedsTheSameOwnerSelectionAndUnambiguousKey() async throws {
    let spy = DataRequests()
    let other = DataRequests()
    try await a4674Open(spy)
    try await a4674Open(other)
    let model = spy.model
    let original = try #require(model.fullCell)
    other.model.showAll(original, presentation: UUID())
    model.selectCell(row: 0, column: 4)
    model.selectCell(row: 1, column: 4)
    model.showAll(original, presentation: UUID())
    let second = try #require(model.fullCell)
    model.filterOpen.toggle()
    model.filterOpen.toggle()
    model.showAll(second, presentation: UUID())
    let page = try #require(model.rows)
    var invalid = page
    invalid.columns[0].name = page.columns[1].name
    model.rows = invalid
    model.selectCell(row: 1, column: 4)
    #expect(!model.canShowAll)
    model.rows = page
    model.selectCell(row: 1, column: 4)
    model.selectCell(row: 0, column: 4, mode: .range)
    model.selectCell(row: 1, column: 4, mode: .range)
    #expect(!model.canShowAll)
    model.selectCell(row: 1, column: 4)
    model.cellConnection = { nil }
    model.showAll()
    #expect(!model.canShowAll && !model.busy && !other.model.busy)
    #expect(spy.bodies.isEmpty && other.bodies.isEmpty)
}

@MainActor @Test func a4674_showAllRequiresCompleteOrderedKeyPositionsAndLiteralNames() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    var page = try #require(model.rows)
    page.columns[0].name = "café"
    let names = page.columns
    for positions: [UInt32] in [[1, 1], [1, 3], [2, 1]] {
        var table = DataSample.profiles
        table.columns[0].name = names[0].name
        table.columns[0].keyPosition = positions[0]
        table.columns[1].keyPosition = positions[1]
        let namespace = BNDataNamespace.with { $0.name = "public"; $0.objects = [table] }
        model.schemas[model.selectedID] = .with { $0.namespaces = [namespace] }
        spy.respond = { _ in .dataResult(page) }
        model.showTable(namespace: "public", name: table.name)
        try await spy.settled()
        model.selectCell(row: 1, column: 4)
        spy.bodies.removeAll()
        if positions != [2, 1] {
            model.showAll()
            #expect(!model.busy && !model.canShowAll && spy.bodies.isEmpty)
            continue
        }
        model.rows?.columns[0].name = "cafe\u{301}"
        model.selectCell(row: 1, column: 4)
        #expect(!model.canShowAll)
        model.rows = page
        model.selectCell(row: 1, column: 4)
        spy.respond = { _ in .dataResult(.init()) }
        model.showAll()
        try await spy.settled()
        try #require(spy.bodies.count == 1)
        guard case .readDataCell(let query) = spy.bodies.first else { Issue.record("Missing cell request"); return }
        #expect(query.key == [page.rows[1].cells[1].text, page.rows[1].cells[0].text])
        #expect(model.error == "This row is no longer available." && model.cell?.cut == true)
    }
}

@MainActor @Test(arguments: ["selection", "catalog", "reconnect", "rows", "page", "sheet", "offline"])
func a4674_oldRepliesCannotReplaceTheCurrentValue(_ change: String) async throws {
    let spy = DataRequests()
    try await a4674Open(spy)
    let model = spy.model
    let shown = try #require(model.fullCell)
    let view = UUID()
    var hold: CheckedContinuation<Void, Never>?
    var returned = false
    spy.respond = { body in
        if case .readDataCell = body {
            await withCheckedContinuation { hold = $0 }
            returned = true
        }
        return try DataSample.answer(body)
    }
    defer { hold?.resume() }
    model.showAll(shown, presentation: view)
    model.showAll(shown, presentation: view)
    try await spy.wait { hold != nil }
    try #require(spy.bodies.count == 1)
    guard case .readDataCell(let read) = spy.bodies.first else { Issue.record("No read"); return }
    model.dismissFullCell(UUID())
    #expect(model.busy)
    switch change {
    case "selection":
        model.selectCell(row: 1, column: 0)
        model.selectCell(row: 1, column: 4)
    case "catalog":
        let current = model.schemas
        model.schemas = current
    case "reconnect": model.request = { try DataSample.answer($0) }
    case "rows":
        let rows = model.rows
        model.rows = rows
        model.selectCell(row: 1, column: 4)
    case "page":
        model.page = .structure
        model.page = .rows
    case "offline":
        model.failures[model.selectedID] = "Disconnected"
        model.failures = [:]
    default: model.dismissFullCell(view)
    }
    #expect(!model.busy && !model.isRunning)
    model.showAll(shown, presentation: view)
    hold?.resume()
    hold = nil
    try await spy.wait { returned && spy.bodies.count == 2 }
    #expect(spy.bodies.last == .stopDataRun(.with { $0.runID = read.runID }))
    #expect(model.cell?.cut == true && model.error == nil && !model.busy)
}

@MainActor @Test func a4674_malformedCellsNeverExpandOrReplaceTheGrid() async throws {
    let spy = DataRequests()
    try await a4674Open(spy)
    let model = spy.model
    let page = try #require(model.rows)
    let column = page.columns[4]
    let value = BNDataCell.with { $0.text = "whole"; $0.bytes = 5 }
    let row = BNDataRow.with { $0.cells = [value] }
    let complete = BNDataResult.with { $0.columns = [column]; $0.rows = [row] }
    let mutations: [(inout BNDataResult) -> Void] = [
        { $0.columns.append(column) }, { $0.columns[0].type = "other" }, { $0.columns[0].name = "id" },
        { $0.more = true }, { $0.rows.append(row) }, { $0.rows[0].cells.removeAll() },
        { $0.rows[0].cells.append(value) }, { $0.rows[0].cells[0].isNull = true }
    ]
    for mutate in mutations {
        var wrong = complete
        mutate(&wrong)
        spy.respond = { _ in .dataResult(wrong) }
        model.showAll()
        try await spy.settled()
        #expect(model.cell?.cut == true && model.rows == page)
        #expect(model.error == DataModel.unexpected.message)
    }
    spy.respond = { _ in .dataResult(complete) }
    model.showAll()
    try await spy.settled()
    #expect(model.cell == value && model.error == nil && model.rows == page)
    #expect(spy.bodies.count == mutations.count + 1)
}

@MainActor @Test(arguments: [true, false])
func a4674_onlyTheMountedInspectorCanFinishARead(_ sheet: Bool) async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
    let spy = DataRequests()
    try await a4674Open(spy)
    let model = spy.model
    let root = NSHostingView(rootView: AnyView(DataCellInspector(model: model, wide: sheet).buttonStyle(.plain)))
    let window = host(root, size: NSSize(width: 300, height: 680))
    defer { window.close() }
    @MainActor func button() -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let node = pending.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == "data.showAll" { return node }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    var hold: CheckedContinuation<Void, Never>?
    var returned = false
    spy.respond = { body in
        if case .readDataCell = body {
            await withCheckedContinuation { hold = $0 }
            returned = true
        }
        return try DataSample.answer(body)
    }
    defer { hold?.resume() }
    try await spy.wait { button() != nil }
    try #require(button()?.accessibilityPerformPress?() == true)
    try await spy.wait { hold != nil }
    try #require(model.busy && spy.bodies.count == 1)
    if sheet {
        NotificationCenter.default.post(name: NSWindow.willBeginSheetNotification, object: window)
    } else {
        root.rootView = AnyView(EmptyView())
        root.layoutSubtreeIfNeeded()
    }
    try await spy.wait { !model.busy && spy.bodies.count == 2 }
    hold?.resume()
    hold = nil
    try await spy.wait { returned }
    #expect(model.cell?.cut == true && model.error == nil && !window.isVisible)
}

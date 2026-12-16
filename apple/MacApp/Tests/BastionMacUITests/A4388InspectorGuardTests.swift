import BastionKit
import Combine
import Testing
@testable import BastionMacUI

@MainActor @Test func a4388_leavingAndReturningOrReplacingTheGridInvalidatesTheInspectorField() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let rows = try #require(model.rows)
    model.selectCell(row: 0, column: 1)
    let original = model.filterSource
    let visit = try #require(model.inspectorFieldVisit)
    var moves: [DataKeySelection] = []
    let watch = model.inspectorMoves.sink { moves.append($0) }
    defer { watch.cancel() }

    model.selectCell(row: 1, column: 1)
    model.inspectField(2, from: original, visit: visit)
    #expect(model.rowIndex == 1 && model.columnIndex == 1)
    model.selectCell(row: 0, column: 1)
    #expect(model.filterSource == original)
    model.inspectField(2, from: original, visit: visit)
    let second = try #require(model.inspectorFieldVisit)
    model.filterOpen.toggle()
    model.filterOpen.toggle()
    model.inspectField(2, from: original, visit: second)
    let restored = model.filterSource
    model.rows = rows
    model.selectCell(row: 0, column: 1)
    model.inspectField(2, from: restored, visit: second)
    #expect(model.rowIndex == 0 && model.columnIndex == 1 && moves.isEmpty)

    let current = model.filterSource
    let latest = try #require(model.inspectorFieldVisit)
    for column in [-1, rows.columns.count] {
        model.inspectField(column, from: current, visit: latest)
    }
    #expect(moves.isEmpty && model.columnIndex == 1)
    model.sort("username")
    try #require(model.busy)
    model.inspectField(2, from: current, visit: latest)
    try await spy.settled()
    #expect(moves.isEmpty && spy.bodies.count == 2)
}

@MainActor @Test func a4388_incompleteRowsChangedSchemaOrInactiveConnectionRefuseFieldMoves() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let rows = try #require(model.rows)
    model.selectCell(row: 0, column: 1)
    let source = model.filterSource
    let visit = try #require(model.inspectorFieldVisit)
    model.error = "Table changed"
    model.inspectField(2, from: source, visit: visit)
    #expect(model.columnIndex == 1 && model.inspectorFieldVisit == nil)
    model.error = nil
    model.failures[model.selectedID] = "Disconnected"
    #expect(model.inspectorFieldVisit == nil)
    model.failures.removeAll()
    model.selectCell(row: 1, column: 1, mode: .range)
    #expect(model.inspectorFieldVisit == nil)
    var changed = rows
    changed.rows[0].cells.removeLast()
    model.rows = changed
    model.selectCell(row: 0, column: 1)
    #expect(model.inspectorFieldVisit == nil)
    changed = rows
    changed.columns[1].type = "integer"
    model.rows = changed
    model.selectCell(row: 0, column: 1)
    #expect(model.inspectorFieldVisit == nil)
    model.rows = rows
    model.selectCell(row: 0, column: 1)
    let valid = try #require(model.inspectorFieldVisit)
    let current = model.filterSource
    model.schemas.removeAll()
    model.inspectField(2, from: current, visit: valid)
    #expect(model.columnIndex == 1 && model.inspectorFieldVisit == nil)
    #expect(spy.bodies.count == 1)
}

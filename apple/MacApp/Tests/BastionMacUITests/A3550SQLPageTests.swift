import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor
private func a3550Table(_ name: String, on connection: BNDataConnection = DataSample.local) async throws -> DataRequests {
    let spy = DataRequests()
    let model = spy.model
    model.open(connection.connectionID)
    try await spy.settled()
    model.showTable(namespace: model.namespace, name: name)
    try await spy.settled()
    try #require(model.rows != nil)
    spy.bodies.removeAll()
    return spy
}

@MainActor
private func a3550Read(_ root: NSView, _ inspect: ([String: AnyObject]) throws -> Void) throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    root.layoutSubtreeIfNeeded()
    var pending: [AnyObject] = [root]
    var nodes: [String: AnyObject] = [:]
    while let item = pending.popLast() {
        let value: (() -> Any?)? = item.accessibilityValue
        if let text = value?() as? String { nodes[text] = item }
        if let text = item.accessibilityLabel?() { nodes[text] = item }
        pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    try inspect(nodes)
}

@MainActor @Test func a3550_SQLButtonLoadsRealDefinitionsCopiesExactBytesAndPreservesGridAndDraft() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    for (name, source, width, title) in [
        ("fight_standings", DataSample.production, 420, "Postgres view SELECT"),
        ("weekly_leaderboard", DataSample.local, 1260, "Postgres materialized view SELECT"),
        ("activities", DataSample.sqlite, 640, "SQLite CREATE statement"),
    ] {
        let spy = try await a3550Table(name, on: source)
        let model = spy.model
        model.sql = "SELECT 12"
        model.selectCell(row: 0, column: 0)
        let rows = model.rows
        let root = NSHostingView(rootView: DataBrowserView(model: model) { DataDefinition.copy($0, to: board) })
        let size = NSSize(width: width, height: 520)
        let window = host(root, size: size)
        defer { window.close() }
        let before = board.changeCount
        try a3550Read(root) { nodes in
            let labels = try ["Rows", "Structure", "SQL", "Console"].map { name in
                try #require(nodes[name]?.accessibilityFrame?())
            }
            #expect(labels.map(\.midX) == labels.map(\.midX).sorted())
            #expect(labels.allSatisfy { window.frame.contains($0) })
            try #require(nodes["SQL"]?.accessibilityPerformPress?() == true)
        }
        try await spy.settled()
        try #require(model.page == .sql && model.selected == source && model.object?.name == name)
        let request = BNReadDataStructure.with {
            $0.workspaceID = model.workspaceID
            $0.connectionID = source.connectionID
            $0.namespace = model.namespace
            $0.name = name
        }
        try #require(spy.bodies == [.readDataStructure(request)])
        let definition = try #require(model.structure?.definition)
        let picture = try Snapshotter.png(of: root, size: size, scale: 1)
        Attachment.record(picture, named: "a3550-\(width).png")
        if source.tag == .production {
            let bitmap = try #require(NSBitmapImageRep(data: picture))
            let edge = try #require(bitmap.colorAt(x: 1, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
            #expect(edge.redComponent > 1.4 * edge.greenComponent)
        }
        try a3550Read(root) { nodes in
            #expect(nodes["SQL"]?.isAccessibilitySelected?() == true)
            #expect(nodes[title] != nil && nodes[definition] != nil)
            #expect(nodes[source.name] != nil && nodes[DataTagMark.name(source.tag)] != nil)
            #expect(board.changeCount == before)
            try #require(nodes["Copy definition"]?.accessibilityPerformPress?() == true)
            try #require(nodes["Structure"]?.accessibilityPerformPress?() == true)
        }
        #expect(board.string(forType: .string)?.utf8.elementsEqual(definition.utf8) == true)
        #expect(model.page == .structure)
        model.show(.sql)
        model.show(.rows)
        #expect(model.rows == rows && model.rowIndex == 0 && model.columnIndex == 0 && model.selectedRows == [0])
        #expect(model.sql == "SELECT 12" && model.console == nil && spy.bodies.count == 1)
        root.layoutSubtreeIfNeeded()
        let keys = try #require(find(root, "data.grid.keys") as? DataGridKeys)
        keys.pick(row: 0, column: 0, revision: model.gridID, modifiers: [])
        let arrow = try #require(UnicodeScalar(NSEvent.SpecialKey.rightArrow.rawValue))
        window.sendEvent(try #require(keyEvent(String(arrow))))
        #expect(model.rowIndex == 0 && model.columnIndex == 1 && spy.bodies.count == 1)
    }
}

@MainActor @Test func a3550_unknownUnsupportedAndEmptyDefinitionsGiveReasonsAndNoCopyAction() async throws {
    for (name, unknown, reason) in [
        ("fights", false, "For Postgres, the host returns view definitions only. It doesn’t supply a CREATE statement for this table."),
        ("fight_standings", false, "The host returned no definition for this object."),
        ("fight_standings", true, "No SQL definition is available for this object or server."),
    ] {
        let spy = try await a3550Table(name)
        if unknown { spy.model.connections[0].kind = .unspecified }
        spy.respond = { body in
            guard case .dataStructure(var details) = try DataSample.answer(body) else { throw DataModel.unexpected }
            if !unknown { details.definition = " \t\n" }
            return .dataStructure(details)
        }
        spy.model.show(.sql)
        try await spy.settled()
        let root = NSHostingView(rootView: DataBrowserView(model: spy.model) { _ in Issue.record("Unexpected write"); return false })
        let window = host(root, size: NSSize(width: 440, height: 460))
        defer { window.close() }
        try a3550Read(root) { nodes in
            #expect(nodes[reason] != nil && nodes["Copy definition"] == nil)
        }
        #expect(spy.bodies.count == 1 && spy.model.page == .sql)
    }
}

@MainActor @Test func a3550_switchingDuringStructureReadSharesOneReplyAndPreservesJump() async throws {
    let spy = try await a3550Table("fight_standings")
    let model = spy.model
    var held: CheckedContinuation<Void, Never>?
    spy.respond = { body in
        await withCheckedContinuation { held = $0 }
        return try DataSample.answer(body)
    }
    model.showStructure(namespace: "public", name: "fight_standings", part: .definition, revision: model.structureID)
    try await spy.wait { held != nil }
    model.show(.sql)
    model.show(.structure)
    model.show(.sql)
    held?.resume()
    try await spy.settled()
    #expect(model.page == .sql && model.structureTarget?.part == .definition)
    model.show(.structure)
    #expect(model.page == .structure && model.structureTarget?.part == .definition)
    #expect(spy.bodies.count == 1 && !model.busy)
}

@MainActor @Test func a3550_wrongMissingAndDelayedDefinitionsNeverReplaceTheCurrentPage() async throws {
    let empty = DataRequests()
    try await empty.openBrowser()
    empty.model.show(.sql)
    #expect(empty.bodies.isEmpty && empty.model.page == .rows)
    for reply: BNDataStructure in [BNDataStructure(), DataSample.fightStructure] {
        let spy = try await a3550Table("fight_standings")
        spy.respond = { _ in .dataStructure(reply) }
        spy.model.show(.sql)
        try await spy.settled()
        #expect(spy.model.error != nil && spy.model.page == .rows && spy.model.structure == nil)
    }
    let changes: [(DataModel) -> Void] = [
        { $0.hostID = "another" }, { $0.workspaceID = "other" }, { $0.show(.rows) },
        { $0.connections[0].tag = .production }, { $0.schemas.removeAll() },
        { $0.namespace = "new" }, { $0.object = DataSample.profiles },
        { $0.selectedID = DataSample.production.connectionID }, { $0.request = { try DataSample.answer($0) } },
    ]
    for change in changes {
        let spy = try await a3550Table("fight_standings")
        var held: CheckedContinuation<Void, Never>?
        var returned = false
        spy.respond = { body in
            await withCheckedContinuation { held = $0 }
            returned = true
            return try DataSample.answer(body)
        }
        spy.model.show(.sql)
        spy.model.show(.sql)
        try await spy.wait { held != nil }
        change(spy.model)
        held?.resume()
        try await spy.wait { returned && !spy.model.busy }
        #expect(spy.model.page == .rows && spy.model.structure == nil && spy.bodies.count == 1)
    }
}

@MainActor @Test func a3550_loadedSQLCannotBeCopiedAfterTheConnectionChanges() async throws {
    let spy = try await a3550Table("fight_standings")
    let model = spy.model
    model.show(.sql)
    try await spy.settled()
    let table = try #require(model.structure)
    let source = try #require(model.selected)
    var writes: [String] = []
    let block = DataDefinition(model: model, table: table, source: source, revision: model.gridID) {
        writes.append($0)
        return true
    }
    let root = NSHostingView(rootView: block)
    let window = host(root, size: NSSize(width: 460, height: 300))
    defer { window.close() }
    try a3550Read(root) { nodes in
        let action = try #require(nodes["Copy definition"])
        model.request = { try DataSample.answer($0) }
        try #require(action.accessibilityPerformPress?() == true)
    }
    #expect(writes.isEmpty && model.structure == nil && spy.bodies.count == 1)
}

@MainActor @Test func a3550_rebindingHidesPreviouslyLoadedMetadataAndForcesAFreshRead() async throws {
    let spy = try await a3550Table("fight_standings")
    let model = spy.model
    model.show(.sql)
    try await spy.settled()
    let prior = try #require(model.currentStructure?.definition)
    model.hostID = "elsewhere"
    #expect(model.currentStructure == nil)
    for page: DataPage in [.sql, .structure] {
        model.page = page
        let root = NSHostingView(rootView: DataBrowserView(model: model))
        let window = host(root, size: NSSize(width: 460, height: 480))
        defer { window.close() }
        try a3550Read(root) { nodes in
            #expect(nodes[prior] == nil && nodes["Copy definition"] == nil)
        }
    }
    model.show(.sql)
    try await spy.settled()
    #expect(model.page == .sql && model.currentStructure != nil && spy.bodies.count == 2)
}

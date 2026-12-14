import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private func a3972Filter(_ column: String, _ op: BNDataFilterOp, _ value: String = "") -> BNDataFilter {
    .with { $0.column = column; $0.op = op; $0.value = value }
}

@Test func a3972_roundTripsBytesAndIdentifiersWithoutChangingDialect() throws {
    let name = "He said \"hé\" 🌐"
    let columns: [BNDataColumn] = ["city", name].map { name in .with { $0.name = name; $0.type = "text" } }
    let filters = [
        a3972Filter(name, .equal, "e\u{301}' AND '雪\\😀\nline"), a3972Filter("city", .notEqual, ""),
        a3972Filter("city", .less, "003"), a3972Filter("city", .greater, "%_"),
        a3972Filter("city", .isNull), a3972Filter(name, .notNull),
    ]
    for kind in [BNDataKind.postgres, .sqlite] {
        let codec = try DataRowFilterSQL(kind: kind, columns: columns)
        let sql = try codec.render(filters)
        #expect(sql.contains(Connection.quotedDataName(name)))
        #expect(sql.contains("E'") == (kind == .postgres))
        let restored = try codec.parse(sql)
        #expect(restored.elementsEqual(filters, by: DataRowFilter.same))
        #expect(try codec.parse("where CITY != 'D''Arcy' aNd city IS not NULL") ==
                [a3972Filter("city", .notEqual, "D'Arcy"), a3972Filter("city", .notNull)])
        #expect(try codec.parse("city = 'OR a; -- /* text */'") == [a3972Filter("city", .equal, "OR a; -- /* text */")])
    }
    let sqlite = try DataRowFilterSQL(kind: .sqlite, columns: columns)
    #expect(try sqlite.parse("city = 'a\\b'") == [a3972Filter("city", .equal, "a\\b")])
    #expect(throws: DataRowFilterSQL.Failure.self) { try sqlite.parse("city = E'a\\\\b'") }
    #expect(throws: DataRowFilterSQL.Failure.self) { try sqlite.parse("city = 003") }
}

@Test func a3972_rejectsUnrepresentableExpressionsAndLimits() throws {
    let columns: [BNDataColumn] = [.with { $0.name = "city"; $0.type = "text" }]
    let codec = try DataRowFilterSQL(kind: .postgres, columns: columns)
    let clause = "city = 'A'"
    for text in [
        "", "WHERE", "missing = 'A'", "city", "city IS NOT", "city = ", "city = '' 'extra'",
        "city <= 'A'", "city = NULL", "city = 'x\\b'", "city = E'x\\b'", "city = 'unfinished",
        "city ILIKE '%y%'", "city IN ('x', 'y')", "city = 'A' OR city = 'B'", "city = 'A' and",
        "\(clause); SELECT 1", "/* note */ \(clause)", "\(clause) -- rest", "\(clause) ORDER BY city",
        "city = 'a\0b'", "city = 'a\u{202e}b'", "city = 'A' AND (city IS NULL)",
        Array(repeating: clause, count: Limits.dataFiltersMax + 1).joined(separator: " AND "),
        String(repeating: " ", count: Limits.dataSqlMaxBytes) + clause,
    ] {
        #expect(throws: DataRowFilterSQL.Failure.self) { try codec.parse(text) }
    }
    for op in [BNDataFilterOp.contains, .startsWith, .isNull] {
        #expect(throws: DataRowFilterSQL.Failure.self) { try codec.render([a3972Filter("city", op, "x")]) }
    }
    let limit = String(repeating: "a", count: Limits.dataFilterValueMaxBytes)
    #expect(try codec.parse("city = '\(limit)'").first?.value == limit)
    #expect(throws: DataRowFilterSQL.Failure.self) { try codec.parse("city = '\(limit)🙂'") }
    #expect(throws: DataRowFilterSQL.Failure.self) { try DataRowFilterSQL(kind: .postgres, columns: columns + columns) }
    #expect(throws: DataRowFilterSQL.Failure.self) { try DataRowFilterSQL(kind: .unspecified, columns: columns) }
}

@MainActor private final class A3972Scene {
    let spy = DataRequests()
    let wire = A923Host()
    var model: DataModel { spy.model }
    let root: NSView
    let window: NSWindow

    init(width: CGFloat = 840) {
        root = NSHostingView(rootView: DataRowsView(model: spy.model)
            .frame(width: width, height: 610).buttonStyle(.plain).background(DataLook.work))
        window = host(root, size: NSSize(width: width, height: 610))
    }

    func run(_ table: String = "profiles", _ exercise: @MainActor (Connection) async throws -> Void) async throws {
        defer { window.close() }
        let app: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        _ = app.perform(set, with: NSNumber(value: true), with: key)
        defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
        model.connections = DataSample.connections
        try await spy.opened(table)
        let link = try await a923Connect(wire)
        model.explainConnection = { link }
        do {
            try await exercise(link)
            #expect(spy.bodies.count == spy.reads.count)
            #expect(model.statements.isEmpty)
            #expect(await wire.commands.isEmpty)
        } catch {
            await link.stop()
            Attachment.record(try Snapshotter.png(of: root, size: root.frame.size, scale: 1), named: "a3972-failure.png")
            throw error
        }
        await link.stop()
    }

    func element(_ label: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let item = stack.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityLabel?() == label { return item }
            if let object = item as? NSObject {
                let value = NSSelectorFromString("accessibilityValue")
                if object.responds(to: value), object.perform(value)?.takeUnretainedValue() as? String == label {
                    return item
                }
            }
            stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func press(_ label: String) async throws {
        try await a923Until(label) { self.element(label) != nil }
        try #require(element(label)?.accessibilityPerformPress?() == true)
    }

    var field: DataRowFilterText? {
        root.layoutSubtreeIfNeeded()
        @MainActor func find(_ view: NSView) -> DataRowFilterText? {
            if let text = view as? DataRowFilterText { return text }
            for child in view.subviews {
                if let result = find(child) { return result }
            }
            return nil
        }
        return find(root)
    }

    func open() async throws -> DataRowFilterText {
        model.filterOpen = true
        try await press("Write the filter as SQL")
        try await a923Until("the WHERE editor") { self.field != nil }
        let text = try #require(field)
        try #require(window.makeFirstResponder(text))
        return text
    }

    func replace(_ text: DataRowFilterText, _ value: String) {
        text.insertText(value, replacementRange: NSRange(location: 0, length: text.string.utf16.count))
    }
}

@MainActor @Test func a3972_keyboardAppliesOnceAfterRoundTripWithNoOtherQueries() async throws {
    let scene = A3972Scene()
    try await scene.run { _ in
        let model = scene.model
        model.sort("username")
        try await scene.spy.settled()
        let field = try await scene.open()
        scene.replace(field, "where city = 'Montréal' AND username IS NOT NULL")
        try await scene.press("Conditions")
        try await a923Until("draft rows") { scene.field == nil && scene.element("Discard draft condition 2") != nil }
        let again = try await scene.open()
        let target = "WHERE \"city\" = 'Montréal'\n  AND \"username\" IS NOT NULL"
        #expect(again.string == target && scene.spy.reads.count == 2 && model.filters.isEmpty)
        Attachment.record(try Snapshotter.png(of: scene.root, size: scene.root.frame.size, scale: 1), named: "a3972-where.png")
        let enter = try #require(keyEvent("\r", .command, code: 36))
        let repeatKey = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: true, keyCode: 36))
        _ = again.performKeyEquivalent(with: repeatKey)
        try #require(scene.window.makeFirstResponder(nil))
        _ = again.performKeyEquivalent(with: enter)
        try #require(scene.window.makeFirstResponder(again))
        #expect(!model.busy && scene.spy.reads.count == 2)
        try #require(again.performKeyEquivalent(with: enter))
        try await scene.spy.wait { scene.spy.reads.count == 3 && !model.busy && scene.field == nil }
        let request = try #require(scene.spy.reads.last)
        #expect(request.filters == [a3972Filter("city", .equal, "Montréal"), a3972Filter("username", .notNull)])
        #expect(model.filters == request.filters && !request.runID.isEmpty && request.name == "profiles")
        #expect(request.workspaceID == model.workspaceID && request.connectionID == model.selectedID)
        #expect(request.sortColumn == "username" && request.offset == 0 && request.namespace == "public")
    }
}

@MainActor @Test func a3972_buttonRejectsUnsupportedSyntaxAndRetainsDraftOnFailure() async throws {
    let scene = A3972Scene(width: 440)
    try await scene.run { _ in
        let field = try await scene.open()
        let bad = "WHERE city = 'Lyon' OR city = 'Paris'"
        scene.replace(field, bad)
        try await scene.press("Apply")
        try await scene.spy.wait { scene.element(DataRowFilterSQL.Failure.syntax.rawValue) != nil }
        #expect(field.string == bad && scene.spy.reads.count == 1)
        Attachment.record(try Snapshotter.png(of: scene.root, size: scene.root.frame.size, scale: 1), named: "a3972-error.png")
        let query = "WHERE city = 'Lyon'"
        scene.replace(field, query)
        try await scene.spy.wait { scene.element(DataRowFilterSQL.Failure.syntax.rawValue) == nil }
        let before = scene.model.rows
        scene.spy.respond = { _ in throw CommandError(code: .toolFailed, message: "Unavailable") }
        try await scene.press("Apply")
        try await scene.spy.wait { scene.spy.reads.count == 2 && !scene.model.busy }
        #expect(scene.model.rows == before && scene.model.filters.isEmpty && scene.field?.string == query)
        #expect(scene.model.error == "Unavailable")
        scene.spy.respond = { try DataSample.answer($0) }
        try await scene.press("Apply")
        try await scene.spy.wait { scene.spy.reads.count == 3 && !scene.model.busy }
        #expect(scene.model.filters == [a3972Filter("city", .equal, "Lyon")])
    }
}

@MainActor @Test func a3972_staleOriginAndReconnectedLinkRejectEdits() async throws {
    for reconnect in [true, false] {
        let scene = A3972Scene()
        try await scene.run { link in
            let field = try await scene.open()
            let query = "WHERE city = 'Lyon'"
            scene.replace(field, query)
            if reconnect {
                let first = try #require(await link.chatActionGeneration)
                await scene.wire.cut(1)
                try await a923Until("a new connection generation") {
                    guard let next = await link.chatActionGeneration else { return false }
                    return next != first
                }
            } else {
                let previous = scene.model.rows
                scene.model.rows = previous
            }
            try await scene.press("Apply")
            try await scene.spy.wait { scene.element(DataRowFilterSQL.Failure.changed.rawValue) != nil }
            #expect(scene.model.filters.isEmpty && scene.spy.reads.count == 1 && field.string == query)
        }
    }
}

@MainActor @Test func a3972_relatedFiltersNeverEnterTheFieldAndBackKeepsUnsupportedConditions() async throws {
    let scene = A3972Scene()
    try await scene.run("fights") { _ in
        let model = scene.model
        let active = a3972Filter("status", .contains, "active")
        model.apply([active])
        try await scene.spy.settled()
        model.filterOpen = true
        try await scene.press("Write the filter as SQL")
        try await scene.spy.wait { scene.element(DataRowFilterSQL.Failure.match.rawValue) != nil }
        #expect(scene.field == nil && scene.spy.reads.count == 2)
        let index = try #require(model.rows?.columns.firstIndex { $0.name == "created_by" })
        model.selectCell(row: 0, column: index)
        model.structure = DataSample.fightStructure
        let selection = try #require(model.keySelection)
        let key = try #require(model.outgoingKeys(from: selection).first)
        model.followForeignKey(key, from: selection)
        try await scene.spy.settled()
        model.filterOpen = true
        try await scene.spy.wait { scene.element("Clear filter") != nil }
        #expect(model.relatedFilter && scene.field == nil && scene.element("Write the filter as SQL") == nil)
        model.backToTable(grid: model.gridID, revision: model.structureID)
        try await scene.spy.settled()
        try await scene.press("Write the filter as SQL")
        try await scene.spy.wait { scene.element(DataRowFilterSQL.Failure.match.rawValue) != nil }
        #expect(scene.field == nil && model.filters == [active] && scene.spy.reads.count == 4)
    }
}

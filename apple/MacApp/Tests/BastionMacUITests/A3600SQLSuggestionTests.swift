import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private func a3600Schema(_ names: [String], in namespace: String = "public") -> BNDataSchema {
    BNDataSchema.with {
        $0.namespaces = [.with {
            $0.name = namespace
            $0.objects = names.map { name in .with { $0.name = name; $0.kind = .table } }
        }]
    }
}

private func a3600Match(
    _ sql: String, _ schema: BNDataSchema, kind: BNDataKind = .postgres, selection: NSRange? = nil
) throws -> DataSQLSuggestion.Edit? {
    guard let catalog = DataSQLSuggestion.Catalog(schema, id: UUID(), kind: kind) else { return nil }
    do {
        return try DataSQLFormatter.suggestion(
            sql, selection: selection ?? NSRange(location: sql.utf16.count, length: 0), kind: kind, catalog: catalog
        )
    } catch is DataSQLFormatter.Failure {
        return nil
    }
}

@Test func a3600_onlyOneVerifiedIdentifierInASimpleRead() throws {
    let schema = a3600Schema(["fights", "fight_members"])
    for typo in ["fight_member", "fight_memberrs", "fight_memberz"] {
        let sql = "SELECT '🌏', $1, $$FROM fight_member$$ FROM fights f JOIN /* comment */ public.\(typo) fm ON fm.id = f.id;"
        let match = try #require(try a3600Match(sql, schema))
        #expect(match.name == "fight_members" && match.namespace == "public")
        #expect(match.old == typo && match.range == (sql as NSString).range(of: typo, options: .backwards))
    }
    let sqlite = a3600Schema(["Activities"], in: "main")
    let table = try a3600Match("SELECT * FROM main.activitis AS a WHERE a.id = ?", sqlite, kind: .sqlite)
    #expect(table?.name == "Activities")
}

@Test func a3600_ignoresAliasesCtesQuotedOrPartialInputsAndParameterNames() throws {
    let schema = a3600Schema(["fights", "fight_members"])
    for sql in [
        "SELECT * FROM fights AS fight_member", "SELECT fight_member FROM fights", "SELECT * FROM FIGHT_MEMBERS",
        "WITH fight_member AS (SELECT * FROM fights) SELECT * FROM fight_member",
        "SELECT * FROM (SELECT * FROM fight_member) t", "SELECT * FROM \"fight_member\"",
        "SELECT 'FROM fight_member' FROM fights", "SELECT * FROM fights -- JOIN fight_member",
        "SELECT * FROM fights /* JOIN fight_member */", "SELECT 1 IS DISTINCT FROM fight_member",
        "SELECT * FROM fight_member();", "SELECT * FROM other.fight_member", "SELECT * FROM :fight_member",
        "SELECT * FROM fight_member; SELECT 1", "SELECT * FROM fight_member\n\nSELECT 1",
        "SELECT * FROM fight_member JOIN fighs f ON true", "SELECT * FROM fight_member, fights",
        "SELECT * FROM fight_me", "SELECT * FROM fight_member WHERE x = 'unfinished",
        "DELETE FROM fight_member", "SELECT * FROM fight_member /*", "SELECT * FROM fight_member AS",
        "SELECT * FROM fight_member WHERE a IN (SELECT 1)"
    ] {
        #expect(try a3600Match(sql, schema) == nil)
    }
    for sql in ["SELECT * FROM [fight_member]", "SELECT * FROM `fight_member`"] {
        #expect(try a3600Match(sql, schema, kind: .sqlite) == nil)
    }
}

@Test func a3600_uncertainSchemaAndMultipleOneEditMatchesOfferNothing() throws {
    let sql = "SELECT * FROM fight_member"
    var schema = a3600Schema(["fight_members"])
    schema.cut = true
    #expect(try a3600Match(sql, schema) == nil)
    schema.cut = false
    schema.namespaces += a3600Schema(["fight_members"], in: "archive").namespaces
    #expect(try a3600Match(sql, schema) == nil)
    #expect(try a3600Match("SELECT * FROM public.fight_member", schema)?.name == "fight_members")
    #expect(try a3600Match(sql, a3600Schema(["fight_members", "fight_member2"])) == nil)
    #expect(try a3600Match(sql, a3600Schema(["fight_members", "fight_member"])) == nil)
    #expect(try a3600Match(sql, a3600Schema(["fight_memberS"])) == nil)
    #expect(try a3600Match(sql, a3600Schema(["fight_members"]), kind: .unspecified) == nil)
}

@MainActor
private struct A3600Scene {
    let spy = DataRequests()
    let wire = A923Host()

    func use(_ action: @MainActor (DataSQLEditor, NSTextView, NSWindow, NSView) async throws -> Void) async throws {
        spy.model.connections = DataSample.connections
        try await spy.openBrowser()
        spy.model.show(.console)
        let root = NSHostingView(rootView: DataConsoleView(model: spy.model).background(DataLook.work))
        let window = host(root, size: NSSize(width: 590, height: 620))
        defer { window.close() }
        let text = try #require(find(root, CodeViewID.text) as? NSTextView)
        if #available(macOS 15, *) { text.writingToolsBehavior = .none }
        var parent = text.superview
        while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
        let editor = try #require(parent as? DataSQLEditor)
        let link = try await a923Connect(wire)
        spy.model.explainConnection = { link }
        do {
            try #require(window.makeFirstResponder(text))
            text.insertText(DataSample.invalidQuery, replacementRange: text.selectedRange())
            try await spy.wait { editor.suggestion != nil }
            try await action(editor, text, window, root)
        } catch {
            await link.stop()
            throw error
        }
        await link.stop()
    }

    func pressUse(in root: NSView, shot: String) throws {
        let app: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
        defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
        root.layoutSubtreeIfNeeded()
        Attachment.record(try Snapshotter.png(of: root, size: root.frame.size, scale: 1), named: "a3600-\(shot).png")
        var seen = Set<ObjectIdentifier>()
        var stack: [AnyObject] = [root]
        while let item = stack.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == "data.console.correct" {
                #expect(item.accessibilityLabel?() == "Use fight_members")
                try #require(item.accessibilityPerformPress?() == true)
                return
            }
            stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        Issue.record("The visible table suggestion has no accessible replacement action")
    }
}

@MainActor @Test func a3600_trueActionChangesOnlyTheNameAndUndoRestoresTheDraftWithoutRunning() async throws {
    let scene = A3600Scene()
    try await scene.use { editor, text, _, root in
        let match = try #require(editor.suggestion)
        let manager = try #require(text.layoutManager)
        let underline = manager.temporaryAttribute(.underlineStyle, atCharacterIndex: match.edit.range.location, effectiveRange: nil)
        #expect(underline != nil)
        try scene.pressUse(in: root, shot: "editor")
        try await scene.spy.wait { text.string == "SELECT * FROM fight_members;" }
        #expect(text.selectedRange() == NSRange(location: text.string.utf16.count, length: 0))
        let undo = try #require(text.undoManager)
        undo.undo()
        #expect(text.string == DataSample.invalidQuery && scene.spy.model.sql == text.string)
        #expect(scene.spy.bodies.isEmpty && scene.spy.model.statements.isEmpty)
        #expect(await scene.wire.commands.isEmpty)
    }
}

@MainActor @Test func a3600_escapeFocusSelectionAndStaleSchemaBlockOldActions() async throws {
    let scene = A3600Scene()
    try await scene.use { editor, text, window, _ in
        let first = try #require(editor.suggestion)
        let escape = try #require(keyEvent("\u{1b}", code: escapeKey))
        try #require(editor.performKeyEquivalent(with: escape))
        #expect(editor.suggestion == nil)
        editor.use(first)
        try #require(window.makeFirstResponder(nil))
        try await scene.spy.wait { !editor.focused }
        try #require(window.makeFirstResponder(text))
        try await scene.spy.wait { editor.suggestion != nil }
        let next = try #require(editor.suggestion)
        text.setSelectedRange(NSRange(location: 0, length: 0))
        editor.use(next)
        try await scene.spy.wait { editor.suggestion?.source.selection.location == 0 }
        let old = try #require(editor.suggestion)
        var partial = DataSample.schema
        partial.cut = true
        scene.spy.model.schemas[DataSample.local.connectionID] = partial
        editor.use(old)
        try await scene.spy.wait { editor.suggestion == nil }
        #expect(text.string == DataSample.invalidQuery && scene.spy.bodies.isEmpty)
        #expect(await scene.wire.commands.isEmpty)
    }
}

@MainActor @Test func a3600_requiresTheOriginalErrorPositionAndNeverRepeatsTheFailedQuery() async throws {
    let scene = A3600Scene()
    try await scene.use { editor, text, _, root in
        let model = scene.spy.model
        scene.spy.respond = { _ in
            var error = DataSample.failure
            error.error.position += 1
            return .dataResult(error)
        }
        editor.submit()
        try await scene.spy.settled()
        try await scene.spy.wait { editor.suggestion == nil }
        #expect(model.console?.hasError == true)
        scene.spy.respond = { try DataSample.answer($0) }
        editor.submit()
        try await scene.spy.wait { editor.suggestion?.source.error != nil }
        let match = try #require(editor.suggestion)
        #expect(match.edit.range == model.consoleStatement?.errorRange(DataSample.failure.error.position, in: text.string))
        try scene.pressUse(in: root, shot: "server")
        try await scene.spy.wait { text.string == "SELECT * FROM fight_members;" }
        #expect(model.statements == [DataSample.invalidQuery, DataSample.invalidQuery])
        #expect(scene.spy.bodies.count == 2)
        #expect(await scene.wire.commands.isEmpty)
    }
}

import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func correction02(
    _ marked: String, _ schema: BNDataSchema? = nil, kind: BNDataKind = .postgres
) throws -> DataSQLSuggestion.Edit? {
    let caret = (marked as NSString).range(of: "|").location
    let sql = marked.replacingOccurrences(of: "|", with: "")
    guard let catalog = DataSQLSuggestion.Catalog(schema ?? DataSample.schema, id: UUID(), kind: kind) else { return nil }
    do {
        return try DataSQLFormatter.advice(sql, selection: NSRange(location: caret, length: 0), kind: kind, catalog: catalog)?.correction
    } catch is DataSQLFormatter.Failure {
        return nil
    }
}

@MainActor @Test func a4002_onlyTheUnknownBareColumnAtTheCaretIsOffered() throws {
    let sql = "SELECT DISTINCT /* 🌏 */ id, us|ernme FROM public.profiles;"
    let edit = try #require(try correction02(sql))
    #expect(edit.old == "usernme" && edit.name == "username" && edit.isColumn)
    #expect(edit.namespace == "public.profiles")
    #expect(edit.range == ("SELECT DISTINCT /* 🌏 */ id, usernme FROM public.profiles;" as NSString).range(of: "usernme"))
    #expect(try correction02("SELECT USERnme| FROM profiles")?.name == "username")
    #expect(try correction02("SELECT |usernme FROM profiles")?.name == "username")
    #expect(try correction02("SELECT usernme FROM profiles|") == nil)
    #expect(try correction02("SELECT us|ernme FROM profile")?.isColumn == false)
    #expect(try correction02("SELECT p.usernme FROM profiles p|")?.name == "username")
}

@MainActor @Test func a4002_aliasesExpressionsAndUncertainSiblingsLeaveTheDraftAlone() throws {
    for sql in [
        "SELECT id|, usernme FROM profiles", "SELECT id, user|name FROM profiles",
        "SELECT ixx, usernme| FROM profiles", "SELECT id, usernme|, FROM profiles",
        "SELECT usernme| FROM profiles p", "SELECT usernme| FROM profiles AS p",
        "SELECT usernme| AS other FROM profiles", "SELECT usernme| other FROM profiles",
        "SELECT usernme| FROM profiles JOIN fights f ON true", "SELECT usernme| FROM profiles, fights",
        "SELECT usernme| FROM profiles WHERE true", "SELECT usernme| FROM profiles ORDER BY id",
        "SELECT usernme| FROM (SELECT * FROM profiles) p", "SELECT usernme| FROM profiles; SELECT 1",
        "SELECT usernme| FROM profiles UNION SELECT username FROM profiles", "SELECT usernme| FROM profiles /*",
        "SELECT lower(usernme|) FROM profiles", "SELECT usernme|::text FROM profiles", "SELECT usernme| + 1 FROM profiles",
        "SELECT 'usernme|' FROM profiles", #"SELECT "usernme|" FROM profiles"#, #"SELECT usernme| FROM "profiles""#,
        "SELECT :usernme| FROM profiles", "SELECT /* usernme| */ username FROM profiles",
        "SELECT usernme| FROM profiles\u{202e}", "SELECT usernme| FROM profiles WHERE",
    ] {
        #expect(try correction02(sql) == nil)
    }
    var schema = DataSample.schema
    schema.namespaces.append(.with { $0.name = "archive"; $0.objects = [DataSample.profiles] })
    #expect(try correction02("SELECT usernme| FROM profiles", schema) == nil)
    #expect(try correction02("SELECT usernme| FROM public.profiles", schema)?.name == "username")
    schema.namespaces[0].objects[0].columns.append(.with { $0.name = "usernmes"; $0.type = "text" })
    #expect(try correction02("SELECT usernme| FROM public.profiles", schema) == nil)
    schema = DataSample.schema
    schema.cut = true
    #expect(try correction02("SELECT usernme| FROM profiles", schema) == nil)
}

@MainActor @Test func a4002_neverChangesSQLValuesOrImplicitRowsInEitherDialect() throws {
    let reserved = ["current_date", "current_timestamp", "current_time", "localtime", "localtimestamp",
                    "current_user", "session_user", "current_catalog", "current_role", "current_schema", "profiles"]
    var schema = BNDataSchema()
    schema.server = "PostgreSQL 16"
    schema.namespaces = [.with { space in
        space.name = "public"
        space.objects = [.with { object in
            object.name = "profiles"
            object.kind = .table
            object.columns = (reserved + ["ctid", "tableoid"]).map { name in
                .with { $0.name = name + "s"; $0.type = "text" }
            }
        }]
    }]
    for word in reserved + ["ctid", "tableoid"] {
        #expect(try correction02("SELECT \(word)| FROM profiles", schema) == nil)
    }
    schema.server = "SQLite 3"
    schema.namespaces[0].name = "main"
    schema.namespaces[0].objects[0].columns = ["UserName", "id", "row_id", "o_id", "ranks", "current_date"].map { name in
        .with { $0.name = name }
    }
    #expect(try correction02("SELECT usernme| FROM main.profiles", schema, kind: .sqlite)?.name == "UserName")
    for word in ["rowid", "rank", "oid", "current_dat", "[usernme]", "\u{60}usernme\u{60}"] {
        #expect(try correction02("SELECT \(word)| FROM profiles", schema, kind: .sqlite) == nil)
    }
}

@MainActor @Test func a4002_mountedCaretEscapeUndoAndStaleConnectionNeverSend() async throws {
    let spy = DataRequests()
    spy.model.connections = DataSample.connections
    try await spy.openBrowser()
    spy.model.show(.console)
    let root = NSHostingView(rootView: DataConsoleView(model: spy.model).background(DataLook.work))
    let window = host(root, size: NSSize(width: 720, height: 600))
    defer { window.close() }
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    if #available(macOS 15, *) { text.writingToolsBehavior = .none }
    var parent = text.superview
    while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
    let editor = try #require(parent as? DataSQLEditor)
    let wire = A923Host()
    let link = try await a923Connect(wire)
    spy.model.explainConnection = { link }
    do {
        try #require(window.makeFirstResponder(text))
        let sql = "SELECT /* 🌏 */ id, usernme FROM public.profiles;"
        let target = (sql as NSString).range(of: "usernme")
        let caret = NSRange(location: target.location + 2, length: 0)
        text.insertText(sql, replacementRange: text.selectedRange())
        text.setSelectedRange(caret)
        try await spy.wait { editor.suggestion?.edit.range == target }
        let first = try #require(editor.suggestion)
        text.setSelectedRange(NSRange(location: sql.utf16.count, length: 0))
        editor.use(first)
        try await spy.wait { editor.suggestion == nil }
        #expect(text.string == sql)
        text.setSelectedRange(caret)
        try await spy.wait { editor.suggestion != nil }
        let escape = try #require(keyEvent("\u{1b}", code: escapeKey))
        try #require(editor.performKeyEquivalent(with: escape))
        #expect(editor.suggestion == nil && text.string == sql)
        text.setSelectedRange(NSRange(location: NSMaxRange(target), length: 0))
        try await spy.wait { editor.suggestion != nil }
        let proposed = try #require(editor.suggestion)
        let layout = try #require(text.layoutManager)
        #expect(layout.temporaryAttribute(.underlineStyle, atCharacterIndex: target.location, effectiveRange: nil) != nil)
        root.layoutSubtreeIfNeeded()
        Attachment.record(try Snapshotter.png(of: root, size: root.frame.size, scale: 1), named: "a4002-column.png")
        editor.use(proposed)
        try await spy.wait { text.string == "SELECT /* 🌏 */ id, username FROM public.profiles;" }
        #expect(text.selectedRange() == NSRange(location: NSMaxRange(target) + 1, length: 0))
        let undo = try #require(text.undoManager)
        undo.undo()
        #expect(text.string == sql && spy.model.sql == sql)
        text.setSelectedRange(caret)
        try await spy.wait { editor.suggestion?.source.selection == caret }
        let beforeError = try #require(editor.suggestion)
        spy.model.consoleStatement = try #require(DataStatement(sql, selection: caret))
        var failure = DataSample.failure
        failure.error.code = "42703"
        spy.model.console = failure
        editor.use(beforeError)
        try await spy.wait { editor.suggestion == nil }
        #expect(text.string == sql && DataSQLSuggestion.Source(spy.model, selection: caret) == nil)
        spy.model.consoleStatement = nil
        spy.model.console = nil
        try await spy.wait { editor.suggestion?.source.selection == caret }
        let stale = try #require(editor.suggestion)
        await link.stop()
        editor.use(stale)
        try await spy.wait { editor.suggestion == nil }
        #expect(text.string == sql && spy.model.sql == sql)
        #expect(spy.bodies.isEmpty && spy.model.statements.isEmpty)
        #expect(await wire.commands.isEmpty)
    } catch {
        await link.stop()
        throw error
    }
}

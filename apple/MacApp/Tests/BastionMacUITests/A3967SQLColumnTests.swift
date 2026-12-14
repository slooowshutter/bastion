import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor
private func a3967Edit(
    _ sql: String, _ schema: BNDataSchema? = nil, kind: BNDataKind = .postgres
) throws -> DataSQLSuggestion.Edit? {
    guard let catalog = DataSQLSuggestion.Catalog(schema ?? DataSample.schema, id: UUID(), kind: kind) else { return nil }
    do {
        return try DataSQLFormatter.suggestion(
            sql, selection: NSRange(location: sql.utf16.count, length: 0), kind: kind, catalog: catalog
        )
    } catch is DataSQLFormatter.Failure {
        return nil
    }
}

@MainActor @Test func a3967_offersOneFieldAndPreservesScopeAndPriority() throws {
    let sql = "SELECT DISTINCT /* 🌏 */ p.id, p.usernme FROM public.profiles AS p;"
    let edit = try #require(try a3967Edit(sql))
    #expect(edit.isColumn && edit.name == "username" && edit.namespace == "public.profiles")
    #expect(edit.old == "usernme" && edit.range == (sql as NSString).range(of: "usernme"))
    #expect(try a3967Edit("SELECT public.profiles.usernme FROM public.profiles")?.name == "username")
    #expect(try a3967Edit("SELECT profiles.USERNME FROM profiles")?.name == "username")
    let table = try #require(try a3967Edit("SELECT p.usernme FROM profile p"))
    #expect(!table.isColumn && table.name == "profiles")
    let catalog = try #require(DataSQLSuggestion.Catalog(DataSample.schema, id: UUID(), kind: .postgres))
    let prefix = "SELECT p.usernam"
    let advice = try #require(try DataSQLFormatter.advice(
        prefix + " FROM profiles p", selection: NSRange(location: prefix.utf16.count, length: 0),
        kind: .postgres, catalog: catalog
    ))
    #expect(advice.choices?.items.first?.name == "username" && advice.correction == nil)
}

@MainActor @Test func a3967_noGuessForUncertainQueriesOrCatalogs() throws {
    for sql in [
        "SELECT p.username FROM profiles p", "SELECT p.USERNAME FROM profiles p",
        "SELECT p.userme FROM profiles p", "SELECT usernme FROM profiles",
        "SELECT p.usernme FROM profiles q", "SELECT profiles.usernme FROM profiles AS p",
        "SELECT x.profiles.usernme FROM public.profiles", "SELECT public.p.usernme FROM public.profiles AS p",
        "SELECT p.usernme, p.ix FROM profiles p", "SELECT p.usernme, FROM profiles p",
        "SELECT p.usernme FROM profiles p JOIN fights f ON true", "SELECT p.usernme FROM profiles AS",
        #"SELECT p."usernme" FROM profiles p"#, #"SELECT p.usernme FROM "profiles" p"#,
        "SELECT p.usernme FROM (SELECT * FROM profiles) p", "SELECT p.usernme FROM profiles p; SELECT 1",
        "SELECT 'p.usernme' FROM profiles p", "SELECT p.usernme FROM profiles p /*",
        "SELECT p.usernme FROM profiles p WHERE", "SELECT p.usernme FROM profiles p\u{202e}",
        "SELECT p.oid FROM profiles p",
    ] {
        #expect(try a3967Edit(sql) == nil)
    }
    let sql = "SELECT p.usernme FROM profiles p"
    for extra in ["usernmes", "username", "UserName", "user-name", "user\u{202e}name", ""] {
        var schema = DataSample.schema
        schema.namespaces[0].objects[0].columns.append(.with { $0.name = extra; $0.type = "text" })
        #expect(try a3967Edit(sql, schema) == nil)
    }
    var schema = DataSample.schema
    schema.namespaces.append(.with { $0.name = "other"; $0.objects = [DataSample.profiles] })
    #expect(try a3967Edit(sql, schema) == nil)
    let qualified = "SELECT p.usernme FROM public.profiles p"
    #expect(try a3967Edit(qualified, schema)?.name == "username")
    schema.namespaces[0].objects[0].columns[1].type = ""
    #expect(try a3967Edit(qualified, schema) == nil)
    schema = DataSample.schema
    schema.cut = true
    #expect(try a3967Edit(sql, schema) == nil)
    #expect(try a3967Edit(sql, kind: .sqlite) == nil)
}

@MainActor @Test func a3967_sqliteKeepsSpellingAndLeavesImplicitNamesAlone() throws {
    let object = BNDataObject.with {
        $0.name = "profiles"
        $0.kind = .table
        $0.columns = ["UserName", "id", "row_id", "_row_id_", "ranks", "profile"].map { name in .with { $0.name = name } }
    }
    var schema = BNDataSchema()
    schema.server = "SQLite 3"
    schema.namespaces = [.with { $0.name = "main"; $0.objects = [object] }]
    let sql = "SELECT p.usernme FROM main.profiles p"
    #expect(try a3967Edit(sql, schema, kind: .sqlite)?.name == "UserName")
    for field in ["username", "rowid", "OID", "_rowid_", "rank", "profiles", "[usernme]", "`usernme`"] {
        #expect(try a3967Edit("SELECT p.\(field) FROM profiles p", schema, kind: .sqlite) == nil)
    }
}

@MainActor @Test func a3967_explicitEditUndoDismissAndStaleSchemaNeverSend() async throws {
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
        let sql = "SELECT /* 🌏 */ p.id, p.usernme FROM public.profiles AS p;"
        text.insertText(sql, replacementRange: text.selectedRange())
        try await spy.wait { editor.suggestion != nil }
        let first = try #require(editor.suggestion)
        #expect(first.edit.isColumn && text.string == sql)
        let manager = try #require(text.layoutManager)
        #expect(manager.temporaryAttribute(.underlineStyle, atCharacterIndex: first.edit.range.location, effectiveRange: nil) != nil)
        root.layoutSubtreeIfNeeded()
        Attachment.record(try Snapshotter.png(of: root, size: root.frame.size, scale: 1), named: "a3967-column.png")
        editor.use(first)
        try await spy.wait { text.string == "SELECT /* 🌏 */ p.id, p.username FROM public.profiles AS p;" }
        #expect(text.selectedRange() == NSRange(location: text.string.utf16.count, length: 0))
        let undo = try #require(text.undoManager)
        undo.undo()
        #expect(text.string == sql && spy.model.sql == sql)
        text.setSelectedRange(NSRange(location: text.string.utf16.count, length: 0))
        try await spy.wait { editor.suggestion != nil }
        let dismissed = try #require(editor.suggestion)
        let escape = try #require(keyEvent("\u{1b}", code: escapeKey))
        try #require(editor.performKeyEquivalent(with: escape))
        #expect(editor.suggestion == nil)
        editor.use(dismissed)
        text.setSelectedRange(NSRange(location: 0, length: 0))
        try await spy.wait { editor.suggestion?.source.selection.location == 0 }
        let stale = try #require(editor.suggestion)
        var partial = DataSample.schema
        partial.cut = true
        spy.model.schemas[DataSample.local.connectionID] = partial
        editor.use(stale)
        try await spy.wait { editor.suggestion == nil }
        #expect(text.string == sql && spy.model.sql == sql)
        #expect(spy.bodies.isEmpty && spy.model.statements.isEmpty)
        #expect(await wire.commands.isEmpty)
    } catch {
        await link.stop()
        throw error
    }
    await link.stop()
}

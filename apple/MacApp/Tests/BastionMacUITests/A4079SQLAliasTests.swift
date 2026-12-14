import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func aliasCorrection79(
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

@MainActor @Test func a4079_correctsOnlyTheQualifierAndUsesItsDeclaredSpelling() throws {
    let marked = "SELECT DISTINCT /* 🌏 */ PROF.id, p|rf.username FROM public.profiles AS PrOf;"
    let edit = try #require(try aliasCorrection79(marked))
    #expect(edit.kind == .alias && edit.old == "prf" && edit.name == "PrOf")
    #expect(edit.namespace == "public.profiles")
    #expect(edit.range == (marked.replacingOccurrences(of: "|", with: "") as NSString).range(of: "prf"))
    #expect(!edit.matches(error: edit.range))
    #expect(try aliasCorrection79("SELECT prxf|.id FROM profiles prof")?.name == "prof")
    #expect(try aliasCorrection79("SELECT |pprof.id FROM profiles prof")?.name == "prof")
    let table = try #require(try aliasCorrection79("SELECT prof.id FROM profile AS prof|"))
    #expect(table.kind == .table && table.matches(error: table.range))
    let column = try #require(try aliasCorrection79("SELECT prof.usernme FROM profiles AS prof|"))
    #expect(column.kind == .column && !column.matches(error: column.range))
}

@MainActor @Test func a4079_conflictsAndUncertainProjectionsNeverOfferAnAlias() throws {
    for sql in [
        "SELECT prof|.id FROM profiles prof", "SELECT prf.i|d FROM profiles prof",
        "SELECT prf.id FROM profiles pro|f", "SELECT pr|.id FROM profiles prof",
        "SELECT profile|.id FROM profiles", "SELECT profiles|.id FROM profiles profile",
        "SELECT publc|.id FROM profiles AS public", "SELECT public|.id FROM profiles AS publc",
        "SELECT ix|.id FROM profiles AS id", "SELECT id|.id FROM profiles AS ix",
        "SELECT cti|.id FROM profiles AS ctid", "SELECT current_user|.id FROM profiles current_usr",
        "SELECT prf|.usernme FROM profiles prof", "SELECT prf|.id, prof.ix FROM profiles prof",
        "SELECT prf|.id, prf.username FROM profiles prof", "SELECT prf|.id, id FROM profiles prof",
        "SELECT prf|.* FROM profiles prof", "SELECT prf|.id AS x FROM profiles prof",
        "SELECT prf|.id FROM profiles prof WHERE id > 0", "SELECT prf|.id FROM profiles prof, fights f",
        "SELECT prf|.id FROM profiles prof JOIN fights f ON true",
        "SELECT prf|.id FROM (SELECT * FROM profiles) prof", "SELECT prf|.id FROM profiles prof; SELECT 1",
        #"SELECT "prf|".id FROM profiles prof"#, #"SELECT prf|."id" FROM profiles prof"#,
        #"SELECT prf|.id FROM profiles AS "prof""#, "SELECT 'prf|.id' FROM profiles prof",
        "SELECT prf|.id FROM profiles prof /*", "SELECT prf|.id FROM profiles prof\u{202e}",
    ] {
        #expect(try aliasCorrection79(sql) == nil)
    }
    let sql = "SELECT prf|.id FROM profiles prof"
    var schema = DataSample.schema
    schema.cut = true
    #expect(try aliasCorrection79(sql, schema) == nil)
    schema.cut = false
    schema.namespaces.append(.with { $0.name = "other"; $0.objects = [DataSample.profiles] })
    #expect(try aliasCorrection79(sql, schema) == nil)
    schema = DataSample.schema
    schema.namespaces[0].objects[0].columns.append(.with { $0.name = "ctid"; $0.type = "text" })
    #expect(try aliasCorrection79("SELECT prf|.ctid FROM profiles prof", schema) == nil)
    #expect(try aliasCorrection79("SELECT prf|.id, prof.ctid FROM profiles prof", schema) == nil)
    schema.namespaces[0].objects[0].columns[0].type = ""
    #expect(try aliasCorrection79(sql, schema) == nil)
}

@MainActor @Test func a4079_sqliteSkipsHiddenAndImplicitColumns() throws {
    var schema = BNDataSchema()
    schema.server = "SQLite 3"
    schema.namespaces = [.with { $0.name = "main"; $0.objects = [DataSample.profiles] }]
    let edit = try aliasCorrection79("SELECT prf|.username FROM main.profiles AS Prof", schema, kind: .sqlite)
    #expect(edit?.kind == .alias && edit?.name == "Prof")
    for name in ["rowid", "oid", "_rowid_", "docid", "rank", "profiles"] {
        schema.namespaces[0].objects[0].columns.append(.with { $0.name = name })
        #expect(try aliasCorrection79("SELECT prf|.\(name) FROM profiles prof", schema, kind: .sqlite) == nil)
    }
}

@MainActor @Test func a4079_mountedAliasCaretEscapeUndoStaleSourcesAndNoCommands() async throws {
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
        let sql = "SELECT /* 🌏 */ prof.id, prf.username FROM public.profiles AS PrOf;"
        let target = (sql as NSString).range(of: "prf")
        let caret = NSRange(location: target.location + 1, length: 0)
        text.insertText(sql, replacementRange: text.selectedRange())
        text.setSelectedRange(caret)
        try await spy.wait { editor.suggestion?.edit.kind == .alias }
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
        try await spy.wait { editor.suggestion?.edit.range == target }
        let proposed = try #require(editor.suggestion)
        let layout = try #require(text.layoutManager)
        #expect(layout.temporaryAttribute(.underlineStyle, atCharacterIndex: target.location, effectiveRange: nil) != nil)
        editor.use(proposed)
        try await spy.wait { text.string == "SELECT /* 🌏 */ prof.id, PrOf.username FROM public.profiles AS PrOf;" }
        #expect(text.selectedRange() == NSRange(location: NSMaxRange(target) + 1, length: 0))
        let undo = try #require(text.undoManager)
        undo.undo()
        #expect(text.string == sql && spy.model.sql == sql)
        text.setSelectedRange(caret)
        try await spy.wait { editor.suggestion?.source.selection == caret }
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

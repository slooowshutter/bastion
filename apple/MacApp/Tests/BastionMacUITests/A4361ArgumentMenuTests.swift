import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4361_onlyBlankArgumentsOfMatchingBuiltInsOfferValues() throws {
    func options(_ marked: String, _ kind: BNDataKind = .postgres) throws -> [String] {
        let caret = try #require(marked.firstIndex(of: "|"))
        let selection = NSRange(location: marked[..<caret].utf16.count, length: 0)
        let sql = marked.replacingOccurrences(of: "|", with: "")
        var schema = BNDataSchema()
        schema.server = kind == .sqlite ? "SQLite 3" : "PostgreSQL 16"
        let catalog = try #require(DataSQLSuggestion.Catalog(schema, id: UUID(), kind: kind))
        let advice = try DataSQLFormatter.advice(sql, selection: selection, kind: kind, catalog: catalog)
        return advice?.signature?.examples ?? []
    }
    #expect(try options("SELECT date_trunc( |, now())") == ["'day'", "'week'", "'month'", "'year'", "'hour'"])
    #expect(try options("SELECT to_char(date_trunc('day', now()), |)") == ["'YYYY-MM-DD'", "'Dy DD Mon'", "'HH24:MI'"])
    #expect(try options("SELECT generate_series('🌏,', now(), |") == ["interval '1 day'", "interval '1 week'"])
    #expect(try options("SELECT strftime(|, 'now')", .sqlite) == ["'%Y-%m-%d'"])
    #expect(try options("SELECT strftime(|, 'now')").isEmpty)
    #expect(try options("SELECT date_trunc(|)", .sqlite).isEmpty)
    for slot in ["'d|ay'", "|'day'", "day|", "/* arg */ |", "|-- note\n", "nested(|)", "(|)", "'day', |"] {
        #expect(try options("SELECT date_trunc(\(slot))").isEmpty)
    }
}

@MainActor @Test func a4361_anArgumentRequiresTheDisplayedMenuAndIsOneUndoableEdit() async throws {
    let calls = DataRequests()
    let model = calls.model
    model.connections = DataSample.connections
    try await calls.openBrowser()
    model.show(.console)
    let root = NSHostingView(rootView: DataConsoleView(model: model))
    let window = host(root, size: NSSize(width: 580, height: 610))
    defer { window.close() }
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    if #available(macOS 15, *) { text.writingToolsBehavior = .none }
    var parent = text.superview
    while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
    let editor = try #require(parent as? DataSQLEditor)
    let wire = A923Host()
    let link = try await a923Connect(wire)
    model.explainConnection = { link }
    calls.bodies.removeAll()
    do {
        try #require(window.makeFirstResponder(text))
        let start = "SELECT date_trunc("
        let rest = ", now())"
        let blank = start + rest
        let caret = NSRange(location: start.utf16.count, length: 0)
        text.insertText(blank, replacementRange: text.selectedRange())
        text.setSelectedRange(caret)
        try await a923Until("a choice of units") { editor.signature?.value.examples.contains("'week'") == true }
        let first = try #require(editor.signature)
        await editor.useExample("not offered", from: first)
        model.explainConnection = { nil }
        await editor.useExample("'week'", from: first)
        model.explainConnection = { link }
        text.setSelectedRange(NSRange(location: 0, length: 0))
        try await a923Until("menu retired") { editor.signature == nil }
        text.setSelectedRange(caret)
        try await a923Until("units again") { editor.signature != nil }
        let current = try #require(editor.signature)
        await editor.useExample("'week'", from: first)
        #expect(text.string == blank && model.sql == blank)
        await editor.useExample("'week'", from: current)
        try await a923Until("one insert") { model.sql == start + "'week'" + rest }
        #expect(text.string == model.sql && window.firstResponder === text)
        let undo = try #require(text.undoManager)
        undo.undo()
        try await a923Until("undo the example") { model.sql == blank && text.string == blank }
        #expect(!window.isVisible && calls.bodies.isEmpty)
        #expect(await wire.commands.isEmpty)
    } catch {
        await link.stop()
        throw error
    }
    await link.stop()
}

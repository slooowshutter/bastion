import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3751_eightReferencesUseRealServerOnlyAndNeverOpenAnotherConnection() async throws {
    let spy = DataRequests()
    // Installing the synthetic transport invalidates the earlier discovery.
    spy.model.connections = DataSample.connections
    try await spy.openBrowser()
    let model = spy.model
    model.show(.console)
    let postgres = try #require(DataDialectSource(model))
    #expect(postgres.label == model.schema?.server)
    #expect(postgres.choices.count == 8 && postgres.choices.first == .postgres)
    for dialect in postgres.choices {
        let info = dialect.info
        #expect(!info.types.isEmpty && !info.additions.isEmpty && !info.sample.isEmpty)
        let version = info.name.contains(where: \.isNumber)
        #expect(!version)
    }
    #expect(DataDialect.sqlite.info.quote == "\"name\"" && DataDialect.sqlserver.info.quote == "[name]")
    #expect(DataDialect.mysql.info.quote == "\u{60}name\u{60}")
    #expect(DataDialect.bigquery.info.quote == "\u{60}project.dataset.table\u{60}")
    #expect(DataDialect.snowflake.info.types.contains("VARIANT"))
    #expect(DataDialect.clickhouse.info.additions.contains { $0.syntax == "FINAL" })
    #expect(DataDialect.duckdb.info.sample.contains(".parquet"))
    model.schemas[model.selectedID]?.server = ""
    #expect(DataDialectSource(model)?.label == "PostgreSQL")
    #expect(spy.bodies.isEmpty)
    model.switchConnection(DataSample.sqlite)
    try await spy.settled()
    model.show(.console)
    let sqlite = try #require(DataDialectSource(model))
    #expect(sqlite.active == .sqlite && sqlite.choices.first == .sqlite && sqlite.choices.count == 8)
    #expect(sqlite.label == model.schema?.server && !sqlite.label.contains("PostgreSQL"))
    #expect(spy.bodies.count == 1)
    model.connections.append(DataSample.sqlite)
    #expect(DataDialectSource(model) == nil)
}

@MainActor private func editor51(_ root: NSView) throws -> DataSQLEditor {
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    if #available(macOS 15, *) { text.writingToolsBehavior = .none }
    var parent = text.superview
    while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
    return try #require(parent as? DataSQLEditor)
}

@MainActor @Test func a3751_isolatedDraftSurvivesSwitchesWhileKeysAndRetainedCommandsCannotSubmit() async throws {
    let spy = DataRequests()
    spy.model.connections = DataSample.connections
    try await spy.openBrowser()
    let model = spy.model
    model.show(.console)
    let live = "SELECT '🌐';\n\nSELECT 3;"
    model.sql = live
    model.history.record("SELECT 6", host: model.hostID, connection: model.selectedID)
    let size = NSSize(width: 440, height: 660)
    let root = NSHostingView(rootView: DataConsoleView(model: model).background(DataLook.work))
    let owner = host(root, size: size)
    defer { owner.close() }
    let editor = try editor51(root)
    let text = try #require(editor.textView)
    let source = try #require(DataDialectSource(model))
    try #require(owner.makeFirstResponder(text))
    let selection = (live as NSString).range(of: "SELECT 3;")
    text.setSelectedRange(selection)
    editor.openHistory(model, grid: source.grid, revision: source.revision)
    let oldHistory = try #require(editor.history)
    let oldRun = try #require(editor.onRun)
    let oldControls = editor.controls
    let statement = try #require(DataStatement(live, selection: selection))
    let enter = try #require(keyEvent("\r", .command, code: returnKeyCode))
    @MainActor func choose(_ dialect: DataDialect) async throws -> DataDialectText {
        editor.choose(dialect, on: source, controls: editor.controls)
        try await spy.wait {
            root.layoutSubtreeIfNeeded()
            guard let draft = find(root, "data.dialect.draft") as? DataDialectText,
                  let visit = editor.preview, visit.dialect == dialect else { return false }
            return draft.string == editor.draft(visit)
        }
        let draft = try #require(find(root, "data.dialect.draft") as? DataDialectText)
        try #require(owner.makeFirstResponder(draft))
        return draft
    }

    let mysql = try await choose(.mysql)
    let first = try #require(editor.preview)
    #expect(first.reason.contains("MySQL") && first.reason.contains("PostgreSQL"))
    #expect(mysql.string == DataDialect.mysql.info.sample)
    #expect(find(root, CodeViewID.text) == nil && editor.history == nil)
    #expect(mysql.undoManager !== text.undoManager)
    mysql.insertText("\n-- scratch draft", replacementRange: mysql.selectedRange())
    let draft = mysql.string
    #expect(draft.hasSuffix("scratch draft"))
    #expect(mysql.performKeyEquivalent(with: enter))
    let explain = try #require(keyEvent("e", .command))
    #expect(mysql.performKeyEquivalent(with: explain))
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    mysql.selectAll(nil)
    #expect(!mysql.writeSelection(to: board, types: [.string]))
    #expect(board.string(forType: .string) == nil)
    editor.submit()
    editor.explain()
    editor.recall(oldHistory, at: 0)
    editor.recall("SELECT 8")
    editor.openHistory(model, grid: source.grid, revision: source.revision)
    oldRun(statement)
    editor.choose(.duckdb, on: source, controls: oldControls)
    #expect(editor.preview?.id == first.id && editor.history == nil && editor.checking == nil)
    #expect(model.sql == live && model.statements == ["SELECT 6"] && spy.bodies.isEmpty)
    #expect(editor.suggestion == nil && editor.completion == nil)
    Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3751-mysql-narrow.png")

    let sqlite = try await choose(.sqlite)
    #expect(sqlite.string == DataDialect.sqlite.info.sample)
    editor.edit("late change", during: first)
    sqlite.insertText("\n-- other draft", replacementRange: sqlite.selectedRange())
    let mysqlAgain = try await choose(.mysql)
    #expect(mysqlAgain.string == draft)
    mysqlAgain.cancelOperation(nil)
    try await spy.wait {
        root.layoutSubtreeIfNeeded()
        return editor.preview == nil && find(root, CodeViewID.text) === text
    }
    #expect(text.string == live && text.selectedRange() == selection)
    oldRun(statement)
    #expect(spy.bodies.isEmpty && model.statements == ["SELECT 6"])
    try #require(owner.makeFirstResponder(text))
    try #require(owner.performKeyEquivalent(with: enter))
    try await spy.settled()
    try #require(spy.bodies.count == 1)
    guard case .runDataQuery(let sent) = spy.bodies.first else { Issue.record("Missing live query"); return }
    #expect(sent.sql == "SELECT 3;")
}

@MainActor @Test func a3751_connectionAndWorkspaceChangesDropPreviewsAndInvalidateOldMenuActions() async throws {
    let spy = DataRequests()
    spy.model.connections = DataSample.connections
    try await spy.openBrowser()
    let model = spy.model
    model.show(.console)
    let root = NSHostingView(rootView: DataConsoleView(model: model))
    let owner = host(root, size: NSSize(width: 800, height: 600))
    defer { owner.close() }
    let editor = try editor51(root)
    let previous = try #require(DataDialectSource(model))
    editor.choose(.duckdb, on: previous, controls: editor.controls)
    let preview = try #require(editor.preview)
    editor.edit("local first", during: preview)
    model.switchConnection(DataSample.sqlite)
    try await spy.settled()
    model.show(.console)
    try await spy.wait {
        root.layoutSubtreeIfNeeded()
        return editor.preview == nil && find(root, CodeViewID.text) != nil
    }
    #expect(editor.draft(preview).isEmpty)
    editor.choose(.mysql, on: previous, controls: editor.controls)
    #expect(editor.preview == nil)
    let next = try #require(DataDialectSource(model))
    editor.choose(.duckdb, on: next, controls: editor.controls)
    let fresh = try #require(editor.preview)
    #expect(editor.draft(fresh) == DataDialect.duckdb.info.sample)
    model.workspaceID = "elsewhere"
    #expect(editor.draft(fresh).isEmpty)
    editor.edit("stale", during: fresh)
    try await spy.wait {
        root.layoutSubtreeIfNeeded()
        return editor.preview == nil
    }
    #expect(spy.bodies.count == 1 && model.statements.isEmpty)
}

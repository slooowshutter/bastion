import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3687_historyPickerAppendsTheExactDuplicateAndSelectsItWithoutRunning() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    model.show(.console)
    let draft = "SELECT '🌐';"
    let statement = "SELECT 'e\u{301}';\n\nSELECT 2;"
    model.sql = draft
    for sql in [statement, "SELECT 3;", statement] {
        model.history.record(sql, host: model.hostID, connection: model.selectedID)
    }
    let size = NSSize(width: 880, height: 640)
    let root = NSHostingView(rootView: DataConsoleView(model: model).background(DataLook.work))
    let owner = host(root, size: size)
    defer { owner.close() }
    @MainActor func node(_ id: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var queue: [AnyObject] = [root]
        var next = 0
        var seen = Set<ObjectIdentifier>()
        while next < queue.count {
            let item = queue[next]
            next += 1
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == id || item.accessibilityLabel?() == id {
                return item
            }
            queue += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    let editor = try a3687Editor(root)
    let text = try #require(editor.textView)
    try #require(owner.makeFirstResponder(text))
    text.setSelectedRange(NSRange(location: draft.utf16.count, length: 0))
    try await a923Until("the History tab") { node("History") != nil }
    try #require(node("History")?.accessibilityPerformPress?() == true)
    try await a923Until("the older duplicate") { node("data.console.history.2") != nil }
    Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3687-history.png")
    try #require(node("data.console.history.2")?.accessibilityPerformPress?() == true)
    let expected = draft + "\n\n" + statement
    try await a923Until("the recalled SQL") { model.sql.utf8.elementsEqual(expected.utf8) }
    #expect(text.selectedRange() == NSRange(location: draft.utf16.count + 2, length: statement.utf16.count))
    #expect(owner.firstResponder === text && editor.history == nil)
    #expect(model.statements.count == 3 && !model.busy && spy.bodies.isEmpty)
}

@MainActor private func a3687Editor(_ root: NSView) throws -> DataSQLEditor {
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    if #available(macOS 15, *) { text.writingToolsBehavior = .none }
    var parent = text.superview
    while let view = parent {
        if let editor = view as? DataSQLEditor { return editor }
        parent = view.superview
    }
    throw CancellationError()
}

@MainActor private func a3687Open(_ editor: DataSQLEditor, _ model: DataModel) throws -> DataSQLEditor.History {
    editor.openHistory(model, grid: model.gridID, revision: model.structureID)
    return try #require(editor.history)
}

@MainActor @Test func a3687_staleEditorActionsNeverInsertSQLIntoANewSourceOrDraft() async throws {
    for change in ["host", "workspace", "schema", "connection", "page", "editor", "text", "selection", "hidden", "locked", "closed", "new list"] {
        let spy = DataRequests()
        try await spy.openBrowser()
        let model = spy.model
        model.show(.console)
        model.sql = "SELECT 'é';"
        model.history.record("SELECT 1;", host: model.hostID, connection: model.selectedID)
        let root = NSHostingView(rootView: DataConsoleView(model: model))
        let window = host(root, size: NSSize(width: 800, height: 640))
        defer { window.close() }
        let editor = try a3687Editor(root)
        let text = try #require(editor.textView)
        text.setSelectedRange(NSRange(location: 0, length: 0))
        let list = try a3687Open(editor, model)
        let replacement = DataRequests()
        switch change {
        case "host": model.hostID = "another"
        case "workspace": model.workspaceID = "other"
        case "schema": model.schemas[model.selectedID] = DataSample.schema
        case "connection": model.selectedID = DataSample.preview.connectionID
        case "page": model.show(.rows); model.show(.console)
        case "editor": editor.model = replacement.model
        case "text":
            model.sql = "SELECT 'e\u{301}';"
            editor.code.text = model.sql
            text.setSelectedRange(list.selection)
        case "selection": text.setSelectedRange(NSRange(location: 1, length: 0))
        case "hidden": editor.isHidden = true
        case "locked": text.isEditable = false
        case "closed": editor.closeHistory()
        default:
            let fresh = try a3687Open(editor, model)
            #expect(fresh.id != list.id)
        }
        let before = text.string
        editor.recall(list, at: 0)
        #expect(text.string.utf8.elementsEqual(before.utf8) && spy.bodies.isEmpty && replacement.bodies.isEmpty)
        if change == "new list" { #expect(editor.history != nil && editor.history?.id != list.id) }
        if change == "schema" {
            try await a923Until("History closes on the replacement schema") { editor.history == nil }
        }
    }
}

@MainActor @Test func a3687_historyPositionIsCheckedByBytesIncludingAtTheRetentionLimit() async throws {
    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    model.show(.console)
    for _ in 0..<Limits.dataHistoryMax {
        model.history.record("SELECT 'é'", host: model.hostID, connection: model.selectedID)
    }
    let root = NSHostingView(rootView: DataConsoleView(model: model))
    let owner = host(root, size: NSSize(width: 720, height: 600))
    defer { owner.close() }
    let editor = try a3687Editor(root)
    let first = try a3687Open(editor, model)
    model.history.record("SELECT 'e\u{301}'", host: model.hostID, connection: model.selectedID)
    #expect(model.statements.count == first.items.count && model.statements.first == first.items.first)
    editor.recall(first, at: 0)
    #expect(model.sql.isEmpty && editor.code.text.isEmpty)
    let next = try a3687Open(editor, model)
    model.history.record("SELECT 2", host: model.hostID, connection: model.selectedID)
    editor.recall(next, at: 1)
    #expect(model.sql.isEmpty && editor.code.text.isEmpty && spy.bodies.isEmpty)
}

@MainActor @Test func a3687_sheetAndBusyConsoleDoNotAcceptRetainedHistoryActions() async throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    owner.showDataSample("console")
    let model = try #require(owner.data?.model)
    let panel = try #require(owner.dock.panel(DataController.panelID)?.view)
    panel.layoutSubtreeIfNeeded()
    let editor = try a3687Editor(panel)
    let list = try a3687Open(editor, model)
    let before = editor.code.text
    let cover = NSView(frame: owner.root.bounds)
    owner.root.addSubview(cover)
    try #require(owner.root.hasSheet)
    editor.recall(list, at: 0)
    #expect(editor.code.text == before && model.sql == before && !model.isRunning)
    cover.removeFromSuperview()
    let busy = try a3687Open(editor, model)
    model.run("SELECT 1")
    try #require(model.busy)
    editor.recall(busy, at: 0)
    #expect(editor.code.text == before && model.sql == before)
    try await a923Until("the one explicitly requested fixture run") { !model.busy }
}

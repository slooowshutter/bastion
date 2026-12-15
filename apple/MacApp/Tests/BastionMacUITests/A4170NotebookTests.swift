import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a4170Notebook(
    draft: String = "",
    _ test: @MainActor (DataRequests, DataSQLEditor, NSTextView, NSWindow, NSView) async throws -> Void
) async throws {
    let calls = DataRequests()
    let model = calls.model
    model.connections = DataSample.connections
    model.open(DataSample.local.connectionID)
    try await calls.settled()
    model.show(.console)
    model.sql = draft
    calls.bodies.removeAll()
    let kit: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = kit.perform(set, with: NSNumber(value: before), with: field) }
    let root = NSHostingView(rootView: DataConsoleView(model: model))
    let window = host(root, size: NSSize(width: 940, height: 720))
    defer { window.close() }
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    if #available(macOS 15, *) { text.writingToolsBehavior = .none }
    var parent = text.superview
    while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
    let editor = try #require(parent as? DataSQLEditor)
    try #require(window.makeFirstResponder(text))
    let connection = try await a923Connect(A923Host())
    model.explainConnection = { connection }
    do {
        try await test(calls, editor, text, window, root)
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
    #expect(!window.isVisible)
}

@MainActor private func a4170Node(_ root: NSView, _ id: String) -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [root]
    var seen = Set<ObjectIdentifier>()
    while let node = stack.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == id || node.accessibilityLabel?() == id { return node }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor private func a4170Press(_ root: NSView, _ id: String) async throws {
    try await a923Until("ready: \(id)") { a4170Node(root, id)?.isAccessibilityEnabled?() == true }
    try #require(a4170Node(root, id)?.accessibilityPerformPress?() == true)
}

@MainActor @Test func a4170_cellsKeepTheLatestStatementClosestAndRecallOnlyIntoTheOriginalEditor() async throws {
    try await a4170Notebook(draft: "SELECT 1") { calls, editor, text, window, root in
        let model = calls.model
        for sql in ["SELECT 3", "SELECT 7"] {
            model.history.record(sql, host: model.hostID, connection: model.selectedID)
        }
        let undo = try #require(text.undoManager)
        try #require(text.string == "SELECT 1")
        try await a4170Press(root, "data.console.notebook")
        try await a923Until("older cell appears", seconds: 5) { a4170Node(root, "data.console.cell.1") != nil }
        let older = try #require(a4170Node(root, "data.console.cell.1"))
        let newer = try #require(a4170Node(root, "data.console.cell.0"))
        #expect(older.accessibilityLabel?() == "SELECT 3")
        #expect(newer.accessibilityLabel?() == "SELECT 7")
        let high = try #require(older.accessibilityFrame?())
        let low = try #require(newer.accessibilityFrame?())
        #expect(high.minY >= low.maxY && low.minY >= text.accessibilityFrame().maxY)
        #expect(calls.bodies.isEmpty && editor.history == nil)
        try await a4170Press(root, "data.console.cell.1")
        try await a923Until("draft includes the recalled statement", seconds: 5) { text.string == "SELECT 1\n\nSELECT 3" }
        #expect((text.string as NSString).substring(with: text.selectedRange()) == "SELECT 3")
        try #require(undo.canUndo)
        undo.undo()
        try await a923Until("undo restores the draft", seconds: 5) { text.string == "SELECT 1" }
        window.setContentSize(NSSize(width: 480, height: 690))
        try await a4170Press(root, "data.console.notebook")
        try await a923Until("normal History tab returns", seconds: 5) { a4170Node(root, "History") != nil }
        try await a4170Press(root, "History")
        try await a923Until("most recent History is first", seconds: 5) { a4170Node(root, "data.console.history.0") != nil }
        #expect(a4170Node(root, "data.console.history.0")?.accessibilityLabel?() == "SELECT 7")
        #expect(editor.textView === text && text.undoManager === undo && calls.bodies.isEmpty)
    }
}

@MainActor @Test func a4170_successAndFailureKeepTheLatestResultReachableWithoutImplicitExecution() async throws {
    try await a4170Notebook { calls, editor, text, _, root in
        text.insertText("SELECT 1", replacementRange: text.selectedRange())
        try await a4170Press(root, "data.console.notebook")
        try await a923Until("Notebook shows Cells", seconds: 5) { a4170Node(root, "Cells") != nil }
        #expect(calls.model.statements.isEmpty && calls.bodies.isEmpty)
        try await a4170Press(root, "Results")
        calls.respond = { _ in .dataResult(DataSample.result) }
        try await a4170Press(root, "data.console.run")
        try await a923Until("run adds a cell", seconds: 5) { !calls.model.busy && a4170Node(root, "data.console.cell.0") != nil }
        try await a4170Press(root, "Results")
        try await a923Until("result summary appears", seconds: 5) { a4170Node(root, "data.console.summary") != nil }
        #expect(calls.bodies.count == 1 && editor.textView === text)
        try await a4170Press(root, "Cells")
        calls.respond = { _ in .dataResult(DataSample.failure) }
        try await a4170Press(root, "data.console.run")
        try await a923Until("error summary remains visible", seconds: 5) { calls.model.console?.hasError == true && a4170Node(root, "data.console.summary") != nil }
        #expect(calls.bodies.count == 2 && a4170Node(root, "data.console.cell.0") == nil)
    }
}

@MainActor @Test func a4170_aDifferentHistorySlotOrSwitchedDatabaseCannotReplaceTheDraft() async throws {
    try await a4170Notebook { calls, editor, text, _, root in
        let model = calls.model
        model.history.record("SELECT 3", host: model.hostID, connection: model.selectedID)
        text.insertText("SELECT 1", replacementRange: text.selectedRange())
        try await a4170Press(root, "data.console.notebook")
        try await a923Until("first cell appears", seconds: 5) { a4170Node(root, "data.console.cell.0") != nil }
        @MainActor func list() -> DataSQLEditor.History {
            .init(owner: ObjectIdentifier(model), grid: model.gridID, revision: model.structureID,
                  draft: model.sql, selection: text.selectedRange(), entries: model.historyEntries)
        }
        let replaced = list()
        model.history.record("SELECT 2", host: model.hostID, connection: model.selectedID)
        editor.recallCell(replaced, at: 0)
        #expect(text.string == "SELECT 1")
        let original = list()
        model.open(DataSample.sqlite.connectionID)
        try await calls.settled()
        model.show(.console)
        let draft = model.sql
        editor.recallCell(original, at: 0)
        #expect(model.sql == draft && model.historyEntries.isEmpty)
    }
}

@MainActor @Test func a4170_leaveNotebookWithTheSameCompletionAndAdjustedSplit() async throws {
    try await a4170Notebook { calls, editor, text, _, root in
        let draft = "SELECT * FROM fi"
        text.insertText(draft, replacementRange: text.selectedRange())
        text.breakUndoCoalescing()
        try await a923Until("completion opens", seconds: 5) { editor.completion != nil }
        let menu = try #require(editor.completion)
        let selection = text.selectedRange()
        let undo = try #require(text.undoManager)
        try await a4170Press(root, "data.console.layout")
        try await a923Until("layout becomes horizontal", seconds: 5) {
            root.layoutSubtreeIfNeeded()
            return editor.bounds.width < root.bounds.width && editor.bounds.width > 0
        }
        let before = editor.bounds.width
        let divider = try #require(a4170Node(root, "data.console.divider"))
        try #require(divider.accessibilityPerformIncrement?() == true)
        try await a923Until("split adjusts", seconds: 5) { root.layoutSubtreeIfNeeded(); return editor.bounds.width > before }
        let resized = editor.bounds.width
        try await a4170Press(root, "data.console.notebook")
        try await a923Until("notebook uses the full width", seconds: 5) { root.layoutSubtreeIfNeeded(); return editor.bounds.width == root.bounds.width }
        #expect(editor.completion?.id == menu.id && text.selectedRange() == selection)
        try await a4170Press(root, "data.console.notebook")
        try await a923Until("restores the resized split", seconds: 5) { root.layoutSubtreeIfNeeded(); return editor.bounds.width == resized }
        #expect(text.string == draft && text.selectedRange() == selection)
        #expect(editor.textView === text && text.undoManager === undo && undo.canUndo)
        #expect(editor.completion?.id == menu.id && calls.bodies.isEmpty)
    }
}

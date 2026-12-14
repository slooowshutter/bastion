import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor
private struct A4141Console {
    let spy = DataRequests()
    let wire = A923Host()
    var model: DataModel { spy.model }

    func visit(sqlite: Bool = false, _ action: @MainActor (DataSQLEditor, NSTextView, NSWindow, NSView) async throws -> Void) async throws {
        model.connections = DataSample.connections
        model.open(sqlite ? DataSample.sqlite.connectionID : DataSample.local.connectionID)
        try await spy.settled()
        model.show(.console)
        spy.bodies.removeAll()

        let app: NSObject = NSApplication.shared
        let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = app.perform(set, with: NSNumber(value: true), with: field)
        defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
        let root = NSHostingView(rootView: DataConsoleView(model: model))
        let window = host(root, size: NSSize(width: 960, height: 660))
        defer { window.close() }
        let text = try #require(find(root, CodeViewID.text) as? NSTextView)
        if #available(macOS 15, *) { text.writingToolsBehavior = .none }
        var parent = text.superview
        while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
        let editor = try #require(parent as? DataSQLEditor)
        try #require(window.makeFirstResponder(text))
        let link = try await a923Connect(wire)
        model.explainConnection = { link }
        do {
            try await action(editor, text, window, root)
            #expect(!window.isVisible)
        } catch {
            await link.stop()
            throw error
        }
        await link.stop()
    }

    func node(_ root: NSView, _ id: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var queue: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        var index = 0
        while index < queue.count {
            let item = queue[index]
            index += 1
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == id || item.accessibilityLabel?() == id { return item }
            queue += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func press(_ root: NSView, _ id: String) async throws {
        try await spy.wait { node(root, id)?.isAccessibilityEnabled?() == true }
        try #require(node(root, id)?.accessibilityPerformPress?() == true)
    }
}

@MainActor @Test func a4141_oneLiveEditorRetainsUndoAndCompletionWhenResizedOrStacked() async throws {
    let scene = A4141Console()
    try await scene.visit { editor, text, window, root in
        let sql = "SELECT * FROM fi"
        text.insertText(sql, replacementRange: text.selectedRange())
        text.breakUndoCoalescing()
        try await scene.spy.wait { editor.completion != nil }
        let menu = try #require(editor.completion)
        let range = text.selectedRange()
        let undo = try #require(text.undoManager)
        #expect(editor.bounds.width == root.bounds.width && undo.canUndo)
        try await scene.press(root, "data.console.layout")
        try await scene.spy.wait {
            root.layoutSubtreeIfNeeded()
            return editor.bounds.width > 0 && editor.bounds.width < root.bounds.width
        }
        let width = editor.bounds.width
        let divider = try #require(scene.node(root, "data.console.divider"))
        try #require(divider.accessibilityPerformIncrement?() == true)
        try await scene.spy.wait {
            root.layoutSubtreeIfNeeded()
            return editor.bounds.width > width
        }
        let adjusted = editor.bounds.width
        window.setContentSize(NSSize(width: 480, height: 660))
        try await scene.spy.wait {
            root.layoutSubtreeIfNeeded()
            return root.bounds.width == 480 && editor.bounds.width == root.bounds.width
        }
        window.setContentSize(NSSize(width: 960, height: 660))
        try await scene.spy.wait {
            root.layoutSubtreeIfNeeded()
            return editor.bounds.width == adjusted
        }
        try await scene.press(root, "data.console.layout")
        try await scene.spy.wait {
            root.layoutSubtreeIfNeeded()
            return editor.bounds.width == root.bounds.width
        }
        #expect(find(root, CodeViewID.text) === text && window.firstResponder === text)
        #expect(text.string == sql && text.selectedRange() == range && editor.completion?.id == menu.id)
        #expect(undo.canUndo && text.undoManager === undo)
        undo.undo()
        try await scene.spy.wait { text.string.isEmpty && scene.model.sql.isEmpty }
        #expect(scene.spy.bodies.isEmpty && scene.model.statements.isEmpty)
        #expect(await scene.wire.commands.isEmpty)
    }
}

@MainActor @Test func a4141_emptyPlanRequiresFreshExplicitConfirmationAcrossLayoutChanges() async throws {
    let scene = A4141Console()
    let result = BNDataResult.with {
        $0.tag = "EXPLAIN"
        $0.columns = [.with { $0.name = "QUERY PLAN" }]
        $0.rows = ["Result  (cost=0.00..0.01 rows=1 width=4) (actual time=0.001..0.002 rows=1 loops=1)",
                   "Planning Time: 0.020 ms", "Execution Time: 0.009 ms"].map { line in
            .with { $0.cells = [.with { $0.text = line }] }
        }
    }
    await scene.wire.set { _ in .dataResult(result) }
    try await scene.visit { editor, text, window, root in
        try await scene.press(root, "data.console.plan")
        let start = "data.console.plan.explain"
        try await scene.spy.wait { scene.node(root, start)?.isAccessibilityEnabled?() == false }
        #expect(scene.node(root, "data.console.plan.empty") != nil)
        let doc = "SELECT 1;\n\nSELECT 2;"
        let first = (doc as NSString).range(of: "SELECT 1;")
        let second = (doc as NSString).range(of: "SELECT 2;")
        text.insertText(doc, replacementRange: text.selectedRange())
        text.setSelectedRange(first)
        try await scene.press(root, start)
        try await scene.spy.wait { editor.explanation != nil }
        let cancelled = try #require(editor.explanation)
        #expect(cancelled.sql == "EXPLAIN (ANALYZE) SELECT 1;")
        try await scene.press(root, "data.console.layout")
        try await scene.spy.wait { scene.node(root, "data.explain.confirm") != nil && editor.bounds.width < root.bounds.width }
        #expect(editor.explanation?.id == cancelled.id && text.selectedRange() == first)
        let escape = try #require(keyEvent("\u{1b}", code: escapeKey))
        try #require(editor.performKeyEquivalent(with: escape))
        editor.confirm(cancelled)
        #expect(editor.explanation == nil && editor.checking == nil)
        let shortcut = try #require(keyEvent("e", .command))
        try #require(window.performKeyEquivalent(with: shortcut))
        try await scene.spy.wait { editor.explanation != nil }
        let stale = try #require(editor.explanation)
        text.setSelectedRange(second)
        editor.confirm(stale)
        try await scene.spy.wait { editor.checking == nil && editor.explanation == nil }
        #expect(await scene.wire.commands.isEmpty)
        try await scene.press(root, start)
        try await scene.press(root, "data.explain.confirm")
        try await scene.spy.wait { scene.model.consolePlan != nil && scene.node(root, "data.explain.step.0") != nil }
        let sent = await scene.wire.commands
        #expect(sent.count == 1 && sent.first?.command.runDataQuery.sql == "EXPLAIN (ANALYZE) SELECT 2;")
        #expect(scene.model.console == result && text.string == doc && text.selectedRange() == second)
        #expect(scene.spy.bodies.isEmpty)
    }
}

@MainActor @Test func a4141_historyResultsAndErrorsStayOnTheirOwnTabs() async throws {
    let scene = A4141Console()
    try await scene.visit { editor, text, _, root in
        scene.model.history.record("SELECT 7", host: scene.model.hostID, connection: scene.model.selectedID)
        scene.model.console = DataSample.result
        text.insertText("SELECT 1", replacementRange: text.selectedRange())
        try await scene.press(root, "History")
        try await scene.spy.wait { scene.node(root, "data.console.history.0") != nil }
        let list = try #require(editor.history)
        try await scene.press(root, "data.console.layout")
        try await scene.spy.wait { scene.node(root, "data.console.history.0") != nil && editor.bounds.width < root.bounds.width }
        #expect(editor.history?.id == list.id)
        try await scene.press(root, "Results")
        try await scene.spy.wait { scene.node(root, "data.console.summary") != nil }
        try await scene.press(root, "data.console.plan")
        try await scene.spy.wait { scene.node(root, "data.console.plan.empty") != nil }
        #expect(scene.node(root, "data.console.summary") == nil && scene.model.console == DataSample.result)
        #expect(scene.spy.bodies.isEmpty && text.string == "SELECT 1")
        scene.spy.respond = { _ in .dataResult(DataSample.failure) }
        try await scene.press(root, "data.console.run")
        try await scene.spy.wait { scene.model.console?.hasError == true && scene.node(root, "data.console.summary") != nil }
        #expect(scene.node(root, "data.console.plan.empty") == nil && scene.spy.bodies.count == 1)
        #expect(await scene.wire.commands.isEmpty)
    }
}

@MainActor @Test func a4141_sqliteKeepsTheLayoutSwitchWithoutAnExplainAction() async throws {
    let scene = A4141Console()
    try await scene.visit(sqlite: true) { editor, _, _, root in
        try await scene.press(root, "data.console.layout")
        try await scene.spy.wait { scene.node(root, "History") != nil && editor.bounds.width < root.bounds.width }
        #expect(scene.node(root, "data.console.plan") == nil && scene.node(root, "data.console.explain") == nil)
        #expect(scene.spy.bodies.isEmpty && scene.model.statements.isEmpty)
        #expect(await scene.wire.commands.isEmpty)
    }
}

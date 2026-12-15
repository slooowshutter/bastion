import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private struct A4182Console {
    let calls: DataRequests
    let wire: A923Host
    let root: NSView
    let window: NSWindow
    let editor: DataSQLEditor
    let text: NSTextView
    var model: DataModel { calls.model }

    func node(_ id: String) -> AnyObject? {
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

    func press(_ id: String) async throws {
        try await a923Until("ready: \(id)") { node(id)?.isAccessibilityEnabled?() == true }
        try #require(node(id)?.accessibilityPerformPress?() == true)
    }

    func show(_ id: String) async throws {
        try await a923Until("visible: \(id)") { node(id) != nil }
    }
}

@MainActor private func a4182Visit(_ test: @MainActor (A4182Console) async throws -> Void) async throws {
    let calls = DataRequests()
    calls.model.connections = DataSample.connections
    try await calls.openBrowser()
    calls.model.show(.console)
    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
    let root = NSHostingView(rootView: DataConsoleView(model: calls.model))
    let window = host(root, size: NSSize(width: 960, height: 660))
    defer { window.close() }
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    if #available(macOS 15, *) { text.writingToolsBehavior = .none }
    var parent = text.superview
    while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
    let editor = try #require(parent as? DataSQLEditor)
    try #require(window.makeFirstResponder(text))
    let wire = A923Host()
    let link = try await a923Connect(wire)
    calls.model.explainConnection = { link }
    do {
        try await test(A4182Console(calls: calls, wire: wire, root: root, window: window, editor: editor, text: text))
        #expect(!window.isVisible)
    } catch {
        await link.stop()
        throw error
    }
    await link.stop()
}

@MainActor @Test func a4182_typingFoldsOnlyThisEditorAndKeepsTheAnswerAndUndo() async throws {
    try await a4182Visit { scene in
        let text = scene.text
        scene.model.console = DataSample.result
        try await scene.press("data.console.focus")
        try await scene.show("Hide answer")
        let height = scene.editor.bounds.height
        text.insertText("SELECT 1;", replacementRange: text.selectedRange())
        text.breakUndoCoalescing()
        let undo = try #require(text.undoManager)
        try await scene.show("Show answer")
        #expect(scene.editor.bounds.height > height)
        #expect(scene.node("data.console.divider") == nil && scene.node("History") == nil)
        #expect(scene.node("data.agent.preview") == nil && scene.node("data.console.plan") == nil)
        let summary = try #require(scene.node("data.console.focus.summary"))
        let read: (() -> Any?)? = summary.accessibilityValue
        let value = read?() as? String ?? summary.accessibilityLabel?() ?? ""
        #expect(value == DataConsoleView.summary(DataSample.result))
        let selection = (text.string as NSString).range(of: "SELECT")
        text.setSelectedRange(selection)
        scene.window.setContentSize(NSSize(width: 480, height: 660))
        try await scene.press("Show answer")
        try await scene.show("data.agent.preview")
        #expect(scene.model.console == DataSample.result && scene.editor.bounds.width == 480)
        #expect(scene.node("data.console.summary") != nil && scene.node("data.console.divider") != nil)
        try await scene.press("Hide answer")
        try await scene.show("Show answer")
        try await scene.press("data.console.focus")
        try await scene.show("data.console.summary")
        #expect(scene.node("data.console.focus.answer") == nil)
        #expect(find(scene.root, CodeViewID.text) === text && scene.window.firstResponder === text)
        #expect(text.selectedRange() == selection && text.undoManager === undo && undo.canUndo)
        undo.undo()
        try await a923Until("Undo restores the empty draft") { text.string.isEmpty && scene.model.sql.isEmpty }
        #expect(scene.calls.bodies.isEmpty && scene.model.statements.isEmpty)
    }
}

@MainActor @Test func a4182_completionAndResizedSplitSurviveFocusAndNotebook() async throws {
    try await a4182Visit { scene in
        let text = scene.text
        try await scene.press("data.console.layout")
        try await a923Until("side by side") {
            scene.root.layoutSubtreeIfNeeded()
            return scene.editor.bounds.width > 0 && scene.editor.bounds.width < scene.root.bounds.width
        }
        let width = scene.editor.bounds.width
        try #require(scene.node("data.console.divider")?.accessibilityPerformIncrement?() == true)
        try await a923Until("wider editor") {
            scene.root.layoutSubtreeIfNeeded()
            return scene.editor.bounds.width > width
        }
        let adjusted = scene.editor.bounds.width
        try await scene.press("data.console.focus")
        try await scene.show("Show answer")
        text.insertText("SELECT * FROM fi", replacementRange: text.selectedRange())
        try await scene.show("data.console.complete.0")
        let menu = try #require(scene.editor.completion)
        let range = text.selectedRange()
        #expect(scene.node("data.console.focus.answer")?.isAccessibilityEnabled?() == false)
        try await scene.press("data.console.notebook")
        try await a923Until("Notebook keeps the menu") {
            scene.node("data.console.focus.answer") == nil && scene.node("data.console.complete.0") != nil
        }
        try await scene.press("data.console.notebook")
        try await a923Until("restore the adjusted split") {
            scene.root.layoutSubtreeIfNeeded()
            return scene.editor.bounds.width == adjusted
        }
        #expect(scene.editor.completion?.id == menu.id && text.selectedRange() == range)
        #expect(scene.editor.textView === text && scene.window.firstResponder === text)
        #expect(scene.calls.bodies.isEmpty)
        #expect(await scene.wire.commands.isEmpty)
    }
}

@MainActor @Test func a4182_runUnfoldsForStopAndFastFailuresWithoutRerunning() async throws {
    try await a4182Visit { scene in
        let text = scene.text
        text.insertText(DataSample.invalidQuery, replacementRange: text.selectedRange())
        scene.window.setContentSize(NSSize(width: 480, height: 660))
        try await scene.press("data.console.focus")
        try await scene.show("Show answer")
        var pending: CheckedContinuation<Void, Never>?
        defer { pending?.resume() }
        scene.calls.respond = { body in
            if case .runDataQuery = body {
                await withCheckedContinuation { pending = $0 }
                return .dataResult(DataSample.result)
            }
            return try DataSample.answer(body)
        }
        try await scene.press("data.console.run")
        try await a923Until("running with a Stop button") {
            pending != nil && scene.node("data.console.stop") != nil && scene.node("data.console.running") != nil
        }
        #expect(scene.node("data.console.focus.answer")?.isAccessibilityEnabled?() == false)
        try await scene.press("data.console.stop")
        try await scene.show("data.console.stopped")
        try await a923Until("stop request received") { scene.model.stoppedQuery?.status == .requested }
        pending?.resume()
        pending = nil
        try await scene.press("Hide answer")
        try await scene.show("Show answer")
        scene.calls.respond = { _ in .dataResult(DataSample.failure) }
        try await scene.press("data.console.run")
        try await scene.show("data.console.showError")
        #expect(scene.model.console?.hasError == true && scene.node("Hide answer") != nil)
        #expect(scene.calls.bodies.count == 3 && text.string == DataSample.invalidQuery)
        try await scene.press("Hide answer")
        try await scene.show("Show answer")
        scene.calls.respond = { _ in .dataResult(DataSample.result) }
        let shortcut = try #require(keyEvent("\r", .command, code: returnKeyCode))
        try #require(scene.window.performKeyEquivalent(with: shortcut))
        try await scene.show("data.agent.preview")
        #expect(scene.model.console == DataSample.result && scene.calls.bodies.count == 4)
    }
}

@MainActor @Test func a4182_explainNeedsConfirmationAndOpensItsResult() async throws {
    try await a4182Visit { scene in
        let plan = BNDataResult.with {
            $0.tag = "EXPLAIN"
            $0.columns = [.with { $0.name = "QUERY PLAN" }]
            $0.rows = ["Result  (cost=0.00..0.01 rows=1 width=4) (actual time=0.001..0.002 rows=1 loops=1)",
                       "Execution Time: 0.009 ms"].map { line in .with { $0.cells = [.with { $0.text = line }] } }
        }
        await scene.wire.set { _ in .dataResult(plan) }
        let text = scene.text
        text.insertText("SELECT 1;", replacementRange: text.selectedRange())
        try await scene.press("data.console.focus")
        try await scene.show("Show answer")
        let shortcut = try #require(keyEvent("e", .command))
        try #require(scene.window.performKeyEquivalent(with: shortcut))
        try await scene.show("data.explain.confirm")
        let review = try #require(scene.editor.explanation)
        #expect(scene.node("data.console.focus.answer")?.isAccessibilityEnabled?() == false)
        try await scene.press("data.console.focus")
        try await a923Until("stacked review") { scene.node("data.console.focus.answer") == nil }
        try await scene.press("data.console.focus")
        try await scene.show("data.console.focus.answer")
        #expect(scene.editor.explanation?.id == review.id)
        #expect(await scene.wire.commands.isEmpty)
        try await scene.press("data.explain.confirm")
        try await scene.show("data.explain.step.0")
        #expect(scene.node("Hide answer") != nil && scene.model.consolePlan != nil)
        #expect(await scene.wire.commands.count == 1)
        #expect(text.string == "SELECT 1;" && scene.calls.bodies.isEmpty)
    }
}

import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4357_liveSignatureFollowsTheCaretAndWorkbenchWithoutTouchingTheDraft() async throws {
    let calls = DataRequests()
    let model = calls.model
    model.connections = DataSample.connections
    try await calls.openBrowser()
    model.show(.console)
    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
    let root = NSHostingView(rootView: DataConsoleView(model: model))
    let wide = NSSize(width: 1370, height: 760)
    let narrow = NSSize(width: 480, height: 660)
    let window = host(root, size: wide)
    defer { window.close() }
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    if #available(macOS 15, *) { text.writingToolsBehavior = .none }
    var parent = text.superview
    while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
    let editor = try #require(parent as? DataSQLEditor)
    let hint = "data.console.signature"
    let inspector = "data.console.workbench.inspector"
    @MainActor func node(_ id: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let item = stack.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == id { return item }
            stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    @MainActor func spoken() -> String {
        guard let item = node(hint) else { return "" }
        let read: (() -> Any?)? = item.accessibilityValue
        return (item.accessibilityLabel?() ?? "") + " " + (read?() as? String ?? "")
    }
    let wire = A923Host()
    let link = try await a923Connect(wire)
    model.explainConnection = { link }
    do {
        try #require(window.makeFirstResponder(text))
        let prefix = "SELECT date_trunc("
        let sql = prefix + "'private_marker', given_time)"
        text.insertText(sql, replacementRange: text.selectedRange())
        text.breakUndoCoalescing()
        let undo = try #require(text.undoManager)
        let first = NSRange(location: prefix.utf16.count, length: 0)
        let second = NSRange(location: sql.utf16.count - 1, length: 0)
        text.setSelectedRange(first)
        try await a923Until("first parameter") { spoken().contains("Current parameter, field text") }
        text.setSelectedRange(second)
        try await a923Until("second parameter") { spoken().contains("Current parameter, source timestamptz") }
        #expect(spoken().contains("date_trunc(") && spoken().contains("returns timestamptz"))
        #expect(!spoken().contains("private_marker") && !spoken().contains("given_time"))
        try #require(node("data.console.workbench")?.accessibilityPerformPress?() == true)
        try await a923Until("docked signature") { node(inspector) != nil && node(hint) != nil }
        let docked = try #require(node(hint)?.accessibilityFrame?())
        #expect(docked.minX >= text.accessibilityFrame().maxX)
        window.setContentSize(narrow)
        try await a923Until("narrow signature") { node(inspector) == nil && node(hint) != nil }
        let inline = try #require(node(hint)?.accessibilityFrame?())
        #expect(inline.minY >= text.accessibilityFrame().maxY)
        #expect(find(root, CodeViewID.text) === text && window.firstResponder === text)
        #expect(text.selectedRange() == second && text.undoManager === undo)
        let escape = try #require(keyEvent("\u{1b}", code: escapeKey))
        try #require(editor.performKeyEquivalent(with: escape))
        try await a923Until("Escape hides the signature") { node(hint) == nil }
        #expect(text.selectedRange() == second && window.firstResponder === text)
        text.setSelectedRange(first)
        try await a923Until("changed selection") { node(hint) != nil }
        text.setSelectedRange(NSRange(location: first.location, length: 1))
        try await a923Until("no signature over a selection") { node(hint) == nil }
        text.setSelectedRange(second)
        try await a923Until("active signature before connection change") { node(hint) != nil }
        model.explainConnection = { nil }
        window.setContentSize(wide)
        try await a923Until("lost link cannot populate the inspector") { node(inspector) != nil && node(hint) == nil }
        #expect(text.string == sql && model.sql == sql && undo.canUndo)
        model.explainConnection = { link }
        text.setSelectedRange(first)
        try await a923Until("current signature before undo") { node(hint) != nil }
        undo.undo()
        try await a923Until("undo clears the signature") { model.sql.isEmpty && node(hint) == nil }
        text.insertText(prefix, replacementRange: text.selectedRange())
        try await a923Until("new call") { node(hint) != nil }
        text.setMarkedText("字", selectedRange: NSRange(location: 1, length: 0), replacementRange: text.selectedRange())
        try #require(text.hasMarkedText())
        try await a923Until("no advice while composing") { node(hint) == nil }
        text.unmarkText()
        #expect(!window.isVisible && calls.bodies.isEmpty)
        #expect(await wire.commands.isEmpty)
    } catch {
        await link.stop()
        throw error
    }
    await link.stop()
}

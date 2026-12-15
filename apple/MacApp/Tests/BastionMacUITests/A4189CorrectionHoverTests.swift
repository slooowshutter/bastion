import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4189_hoverExplainsOnlyTheCurrentUnderlinedNameWithoutChangingTheStatement() async throws {
    let calls = DataRequests()
    let wire = A923Host()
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
    let connection = try await a923Connect(wire)
    model.explainConnection = { connection }
    calls.bodies.removeAll()
    do {
        try #require(window.makeFirstResponder(text))
        let sql = String(repeating: "\n", count: 40) + DataSample.invalidQuery
        text.insertText(sql, replacementRange: text.selectedRange())
        try await a923Until("a tooltip on the misspelled table") { !editor.correctionTips.isEmpty }
        let suggestion = try #require(editor.suggestion)
        text.scrollRangeToVisible(suggestion.edit.range)
        root.layoutSubtreeIfNeeded()
        let (tag, rect) = try #require(editor.correctionTips.first)
        let point = NSPoint(x: rect.midX, y: rect.midY)
        @MainActor func tip(_ at: NSPoint) -> String {
            editor.view(text, stringForToolTip: tag, point: at, userData: nil)
        }
        let selection = text.selectedRange()
        let undo = text.undoManager?.canUndo
        #expect(tip(point) == suggestion.edit.explanation)
        #expect(tip(point).contains("fight_members"))
        #expect(tip(.zero) == "")
        #expect(selection == text.selectedRange() && text.undoManager?.canUndo == undo)
        model.explainConnection = { nil }
        #expect(tip(point).isEmpty)
        model.explainConnection = { connection }
        let escape = try #require(keyEvent("\u{1b}", code: escapeKey))
        try #require(editor.performKeyEquivalent(with: escape))
        #expect(tip(point).isEmpty && editor.correctionTips.isEmpty)
        #expect(text.string == sql && model.sql == sql && calls.bodies.isEmpty)
        #expect(await wire.commands.isEmpty)
        #expect(!window.isVisible)
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}

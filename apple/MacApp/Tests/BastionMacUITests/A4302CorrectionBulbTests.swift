import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4302_bulbTracksTheLineAndRevealsOnlyTheVerifiedName() async throws {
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
    let clip = try #require(text.enclosingScrollView?.contentView)
    var parent = text.superview
    while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
    let editor = try #require(parent as? DataSQLEditor)
    let connection = try await a923Connect(wire)
    model.explainConnection = { connection }
    calls.bodies.removeAll()
    do {
        try #require(window.makeFirstResponder(text))
        let sql = String(repeating: "\n", count: 40) + "SELECT * FROM " + String(repeating: " ", count: 160) + "fight_member;"
        text.insertText(sql, replacementRange: text.selectedRange())
        let id = "data.console.correctionBulb"
        try await a923Until("a bulb for the misspelled table") {
            root.layoutSubtreeIfNeeded()
            return find(root, id) != nil
        }
        let button = try #require(find(root, id) as? NSButton)
        let suggestion = try #require(editor.suggestion)
        let rect = try #require(editor.correctionTips.values.first)
        let selection = text.selectedRange()
        let undo = text.undoManager?.canUndo
        clip.scroll(to: .zero)
        #expect(button.isHidden)
        let row = NSPoint(x: 0, y: editor.code.gutterLineTop(41) - editor.code.lineHeight)
        clip.scroll(to: row)
        #expect(!button.isHidden && !button.acceptsFirstResponder)
        #expect(button.frame.minY == editor.code.gutterLineTop(41))
        #expect(button.frame.minX >= Theme.Code.gutterWidth - Theme.Code.gutterPaddingRight)
        #expect(button.frame.maxX <= Theme.Code.gutterWidth)
        #expect(button.accessibilityLabel()?.contains(suggestion.edit.explanation) == true)
        @MainActor func tip() -> String {
            editor.view(button, stringForToolTip: 0, point: NSPoint(x: button.bounds.midX, y: button.bounds.midY), userData: nil)
        }
        #expect(tip() == suggestion.edit.explanation)
        try #require(!clip.bounds.intersects(rect))
        button.performClick(nil)
        try await a923Until("the underlined name in view") { clip.bounds.intersects(rect) }
        #expect(text.selectedRange() == selection && text.undoManager?.canUndo == undo)
        #expect(window.firstResponder === text && editor.suggestion?.id == suggestion.id)
        clip.scroll(to: row)
        model.explainConnection = { nil }
        #expect(tip().isEmpty && button.accessibilityLabel() == nil)
        button.performClick(nil)
        #expect(!clip.bounds.intersects(rect))
        model.explainConnection = { connection }
        let escape = try #require(keyEvent("\u{1b}", code: escapeKey))
        try #require(editor.performKeyEquivalent(with: escape))
        #expect(find(root, id) == nil && tip().isEmpty)
        #expect(text.string == sql && model.sql == sql && calls.bodies.isEmpty)
        #expect(await wire.commands.isEmpty)
        #expect(!window.isVisible)
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}

@MainActor @Test func a4302_ordinarySQLFileHasNoCorrectionControl() {
    let code = CodeView()
    code.language = .sql
    code.text = DataSample.invalidQuery
    let window = host(code, size: NSSize(width: 580, height: 610))
    defer { window.close() }
    #expect(find(code, "data.console.correctionBulb") == nil)
    #expect(!window.isVisible)
}

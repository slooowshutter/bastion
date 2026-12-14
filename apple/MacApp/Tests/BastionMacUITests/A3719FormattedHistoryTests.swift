import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3719_formatRebindsOnlyTheVisibleHistoryAndRejectsRetainedButtons() async throws {
    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    model.show(.console)
    model.sql = "select name from teams"
    model.history.record("SELECT 8", host: model.hostID, connection: model.selectedID)
    let root = NSHostingView(rootView: DataConsoleView(model: model))
    let owner = host(root, size: NSSize(width: 720, height: 640))
    defer { owner.close() }
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    var parent = text.superview
    while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
    let editor = try #require(parent as? DataSQLEditor)
    try #require(owner.makeFirstResponder(text))
    text.setSelectedRange(NSRange(location: 0, length: text.string.utf16.count))
    editor.openHistory(model, grid: model.gridID, revision: model.structureID)
    let old = try #require(editor.history)
    editor.format()
    root.layoutSubtreeIfNeeded()
    let formatted = "SELECT name\nFROM teams"
    #expect(model.sql == formatted)
    let refreshed = try #require(editor.history)
    #expect(old.id != refreshed.id)
    #expect(refreshed.draft == formatted)
    #expect(refreshed.selection == text.selectedRange())
    editor.recall(old, at: 0)
    #expect(editor.history?.id == refreshed.id && model.sql == formatted)
    editor.recall(refreshed, at: 0)
    #expect(model.sql == formatted + "\n\nSELECT 8" && editor.history == nil)
    #expect(spy.bodies.isEmpty)
}

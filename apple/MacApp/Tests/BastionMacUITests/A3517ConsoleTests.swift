import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor
private func a3517Host(_ spy: DataRequests) async throws -> (NSWindow, DataSQLEditor, NSTextView) {
    try await spy.openBrowser()
    spy.model.show(.console)
    let root = NSHostingView(rootView: DataConsoleView(model: spy.model))
    let window = host(root, size: NSSize(width: 940, height: 640))
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    // macOS can float a Writing Tools button over a selection in an offscreen window.
    if #available(macOS 15, *) { text.writingToolsBehavior = .none }
    var parent = text.superview
    while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
    let editor = try #require(parent as? DataSQLEditor)
    try #require(window.makeFirstResponder(text))
    return (window, editor, text)
}

@MainActor @Test func a3517_stopUsesTheRunIDAndRepeatChecksTheLiveSelection() async throws {
    let spy = DataRequests()
    let model = spy.model
    let (window, editor, text) = try await a3517Host(spy)
    defer { window.close() }
    var query: CheckedContinuation<Void, Never>?
    var stop: CheckedContinuation<Void, Never>?
    var returned = false
    spy.respond = { body in
        if case .runDataQuery = body, query == nil {
            await withCheckedContinuation { query = $0 }
            returned = true
            return .dataResult(DataSample.failure)
        }
        if case .stopDataRun = body { await withCheckedContinuation { stop = $0 } }
        return try DataSample.answer(body)
    }
    let document = "SELECT 1;\n\n" + DataSample.query + "\n\n" + DataSample.query
    text.insertText(document, replacementRange: text.selectedRange())
    let chosen = (document as NSString).range(of: DataSample.query)
    text.setSelectedRange(chosen)
    editor.submit()
    try await spy.wait { query != nil }
    let run = try #require(model.consoleRun)
    #expect(run.runningLabel.contains("\(Limits.dataQueryTimeout.formatted()) s"))
    #expect(run.statement?.sql == DataSample.query)
    model.stopConsole("unrelated")
    #expect(model.isRunning && spy.bodies.count == 1)
    let command = try #require(keyEvent(".", .command))
    try #require(window.performKeyEquivalent(with: command))
    try await spy.wait { stop != nil }
    #expect(!model.isRunning && model.consoleRun == nil)
    #expect(spy.bodies.last == .stopDataRun(.with { $0.runID = run.id }))
    let stopped = try #require(model.stoppedQuery)
    #expect(stopped.status == .sending && stopped.elapsed >= .zero)
    #expect(!editor.canRepeat(stopped))
    stop?.resume()
    try await spy.wait { model.stoppedQuery?.status == .requested }
    let acknowledged = try #require(model.stoppedQuery)
    #expect(acknowledged.message.contains("unconfirmed"))
    #expect(text.string == document && text.selectedRange() == chosen)
    #expect(editor.canRepeat(acknowledged))
    text.setSelectedRange((document as NSString).range(of: DataSample.query, options: .backwards))
    editor.repeatQuery(acknowledged)
    #expect(!model.isRunning && !editor.canRepeat(acknowledged))
    let tail = document.utf16.count
    text.insertText(" ", replacementRange: NSRange(location: tail, length: 0))
    text.setSelectedRange(chosen)
    editor.repeatQuery(acknowledged)
    #expect(!model.isRunning && !editor.canRepeat(acknowledged))
    text.insertText("", replacementRange: NSRange(location: tail, length: 1))
    text.setSelectedRange(chosen)
    editor.repeatQuery(acknowledged)
    try await spy.settled()
    query?.resume()
    try await spy.wait { returned }
    #expect(model.console == DataSample.result && model.stoppedQuery == nil)
    #expect(spy.bodies.count == 3)
    guard case .runDataQuery(let again) = spy.bodies.last else { Issue.record("Missing repeat"); return }
    #expect(again.sql == DataSample.query && run.id != again.runID)
    editor.repeatQuery(acknowledged)
    #expect(!model.isRunning)
}

@MainActor @Test func a3517_escapeRespectsEditorFocusAndReportsAnUnsentStop() async throws {
    let spy = DataRequests()
    let model = spy.model
    let (window, editor, text) = try await a3517Host(spy)
    defer { window.close() }
    var pending: CheckedContinuation<Void, Never>?
    spy.respond = { body in
        if case .runDataQuery = body { await withCheckedContinuation { pending = $0 } }
        if case .stopDataRun = body { throw CommandError(code: .internal, message: "Host unavailable") }
        return try DataSample.answer(body)
    }
    text.insertText(DataSample.query, replacementRange: text.selectedRange())
    editor.submit()
    try await spy.wait { pending != nil }
    defer { pending?.resume() }
    let escape = try #require(keyEvent("\u{1b}", code: escapeKey))
    let command = try #require(keyEvent(".", .command))
    try #require(window.makeFirstResponder(nil))
    _ = editor.performKeyEquivalent(with: command)
    #expect(model.isRunning)
    try #require(window.makeFirstResponder(text))
    editor.code.openFind()
    let bar = try #require(find(editor, CodeViewID.findBar))
    try #require(!bar.isHidden)
    window.sendEvent(escape)
    #expect(bar.isHidden && model.isRunning)
    try #require(window.makeFirstResponder(text))
    window.sendEvent(escape)
    try await spy.wait { model.stoppedQuery?.status == .failed("Host unavailable") }
    let stopped = try #require(model.stoppedQuery)
    #expect(stopped.message.contains("may still be running"))
    editor.repeatQuery(stopped)
    #expect(!model.isRunning && spy.bodies.count == 2)
    #expect(text.string == DataSample.query && model.console == nil)
    model.show(.rows)
    #expect(model.stoppedQuery == nil)
}

@MainActor @Test func a3517_lateStopFailureCannotReplaceAnotherConnectionOrCount() async throws {
    let spy = DataRequests()
    let model = spy.model
    try await spy.opened()
    model.show(.console)
    var query: CheckedContinuation<Void, Never>?
    var stop: CheckedContinuation<Void, Never>?
    var resumed = false
    spy.respond = { body in
        if case .runDataQuery(let sent) = body, sent.sql == DataSample.query {
            await withCheckedContinuation { query = $0 }
        }
        if case .stopDataRun = body {
            await withCheckedContinuation { stop = $0 }
            resumed = true
            throw CommandError(code: .internal, message: "Old connection")
        }
        return try DataSample.answer(body)
    }
    model.run(DataSample.query)
    try await spy.wait { query != nil }
    let id = try #require(model.consoleRun?.id)
    model.stopConsole(id)
    try await spy.wait { stop != nil }
    model.show(.rows)
    model.requestCount()
    #expect(model.counting && model.consoleRun == nil && model.stoppedQuery == nil)
    model.stopConsole(id)
    try await spy.settled()
    #expect(model.count != nil)
    model.open(DataSample.preview.connectionID)
    try await spy.settled()
    model.show(.console)
    query?.resume()
    stop?.resume()
    try await spy.wait { resumed }
    #expect(model.error == nil && model.stoppedQuery == nil && model.console == nil)
    #expect(model.statements.isEmpty)
}

@MainActor @Test func a3517_showErrorPositionsTheCaretOnlyInTheOriginalUnicodeSelection() async throws {
    let spy = DataRequests()
    let model = spy.model
    let (window, editor, text) = try await a3517Host(spy)
    defer { window.close() }
    let prefix = "SELECT '🌏e\u{301}', "
    let selection = prefix + "missing FROM t"
    let document = "SELECT '🌍';\n\n  " + selection + ";"
    spy.respond = { _ in
        var result = DataSample.failure
        result.error.position = UInt32(prefix.unicodeScalars.count + 1)
        return .dataResult(result)
    }
    text.insertText(document, replacementRange: text.selectedRange())
    let selected = (document as NSString).range(of: selection)
    text.setSelectedRange(selected)
    editor.submit()
    try await spy.settled()
    let failure = try #require(model.console?.error)
    let start = NSRange(location: 0, length: 0)
    text.setSelectedRange(start)
    editor.showError(failure)
    #expect(text.selectedRange() == NSRange(location: (document as NSString).range(of: "missing").location, length: 0))
    #expect(window.firstResponder === text)
    let source = try #require(model.consoleStatement)
    text.insertText(" ", replacementRange: start)
    text.setSelectedRange(selected)
    editor.showError(failure)
    #expect(text.selectedRange() == selected)
    #expect(!source.matches(text.string, selection: selected))
    #expect(spy.bodies.count == 1)
}

@MainActor @Test func a3517_transportFailureAndEditingNeverReplaySQL() async throws {
    let spy = DataRequests()
    let (window, editor, text) = try await a3517Host(spy)
    defer { window.close() }
    spy.respond = { _ in throw CommandError(code: .internal, message: "Connection lost") }
    text.insertText(DataSample.query, replacementRange: text.selectedRange())
    editor.submit()
    try await spy.settled()
    let model = spy.model
    #expect(model.error == "Connection lost" && model.consoleRun == nil && model.stoppedQuery == nil)
    text.insertText(" ", replacementRange: text.selectedRange())
    #expect(!model.isRunning && spy.bodies.count == 1 && model.statements == [DataSample.query])
}

@MainActor @Test func a3517_coveringSheetKeepsItsOwnCancelAction() async throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    let window = try #require(owner.window)
    owner.showDataSample("console")
    let model = try #require(owner.data?.model)
    let panel = try #require(owner.dock.panel(DataController.panelID)?.view)
    panel.layoutSubtreeIfNeeded()
    let text = try #require(find(panel, CodeViewID.text) as? NSTextView)
    try #require(window.makeFirstResponder(text))
    var pending: CheckedContinuation<Void, Never>?
    model.request = { body in
        if case .runDataQuery = body { await withCheckedContinuation { pending = $0 } }
        return try DataSample.answer(body)
    }
    model.run(DataSample.query)
    try await waitUntil("console request", seconds: Int(Limits.dataQueryTimeout)) { pending != nil }
    defer { pending?.resume() }
    let sheet = NSView(frame: owner.root.bounds)
    owner.root.addSubview(sheet)
    try #require(owner.root.hasSheet)
    let command = try #require(keyEvent(".", .command))
    _ = window.performKeyEquivalent(with: command)
    #expect(model.isRunning)
    sheet.removeFromSuperview()
    try #require(window.performKeyEquivalent(with: command))
    #expect(!model.isRunning)
}

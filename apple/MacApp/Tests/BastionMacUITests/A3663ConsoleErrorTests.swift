import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3663_positionsUseSubmittedLinesUnicodeAndTheBoundsOfTheOriginalSelection() throws {
    let before = "SELECT 1;\n\nprefix "
    let prefix = "SELECT 1\r\nFROM "
    let sql = prefix + "profiles WHERE '🌐e\u{301}' = missing"
    let doc = before + sql + " extra"
    let selected = (doc as NSString).range(of: sql)
    let statement = try #require(DataStatement(doc, selection: selected))
    let fault = UInt32(prefix.unicodeScalars.count + 1)
    let line = try #require(DataConsoleErrorLine(statement, position: fault, in: doc))
    #expect(line.line == 2 && line.column == 6)
    #expect(line.text == "FROM profiles WHERE '🌐e\u{301}' = missing")
    #expect((line.text as NSString).substring(with: line.mark) == "profiles")
    let later = UInt32(sql.dropLast("missing".count).unicodeScalars.count + 1)
    let last = try #require(DataConsoleErrorLine(statement, position: later, in: doc))
    #expect(last.column == "FROM profiles WHERE '🌐e\u{301}' = ".unicodeScalars.count + 1)
    #expect((last.text as NSString).substring(with: last.mark) == "missing")
    let start = try #require(DataConsoleErrorLine(statement, position: 1, in: doc))
    #expect(start.text == "SELECT 1" && start.line == 1 && start.column == 1)
    #expect(DataConsoleErrorLine(statement, position: fault, in: doc + " ") == nil)
    #expect(DataConsoleErrorLine(statement, position: 0, in: doc) == nil)
    #expect(DataConsoleErrorLine(statement, position: .max, in: doc) == nil)
    #expect(DataConsoleErrorLine(statement, position: UInt32("SELECT 1".count + 1), in: doc) == nil)
}

@MainActor @Test func a3663_activeStatementShowsItsGutterThenTheErrorAndItsEditorAction() async throws {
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
    let root = NSHostingView(rootView: DataConsoleView(model: model).background(DataLook.work))
    let window = host(root, size: NSSize(width: 720, height: 640))
    defer { window.close() }
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    if #available(macOS 15, *) { text.writingToolsBehavior = .none }
    try #require(window.makeFirstResponder(text))
    let prefix = "SELECT '🌐';\nFROM "
    let sql = prefix + "fight_member;"
    let document = "SELECT 1;\n\n" + sql + "\n\nSELECT 3;"
    text.insertText(document, replacementRange: text.selectedRange())
    text.setSelectedRange((document as NSString).range(of: sql))
    var pending: CheckedContinuation<Void, Never>?
    defer { pending?.resume() }
    spy.respond = { body in
        if case .runDataQuery = body {
            await withCheckedContinuation { pending = $0 }
            var failure = DataSample.failure
            failure.error.position = UInt32(prefix.unicodeScalars.count + 1)
            return .dataResult(failure)
        }
        return try DataSample.answer(body)
    }

    @MainActor func node(_ id: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var queue: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        var index = 0
        while index < queue.count {
            let item = queue[index]
            index += 1
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == id { return item }
            queue += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    let run = try #require(keyEvent("\r", .command, code: returnKeyCode))
    try #require(window.performKeyEquivalent(with: run))
    let marker = "data.console.runningMarker"
    let error = "data.console.error.line"
    try await a923Until("the live statement marker") { pending != nil && node(marker) != nil }
    #expect(node(marker)?.accessibilityLabel?() == "Running statement starting on editor line 3")
    #expect(node(error) == nil && model.consoleRun?.statement?.sql == sql)
    Attachment.record(try Snapshotter.png(of: root, size: root.frame.size, scale: 1), named: "a3663-running.png")
    pending?.resume()
    pending = nil
    try await a923Until("the failed line in Results") { node(error) != nil && node(marker) == nil }
    #expect(node(error)?.accessibilityLabel?() == "Error on statement line 2, column 6")
    Attachment.record(try Snapshotter.png(of: root, size: root.frame.size, scale: 1), named: "a3663-error.png")
    try #require(node("data.console.showError")?.accessibilityPerformPress?() == true)
    let offset = (document as NSString).range(of: "fight_member").location
    try await spy.wait { text.selectedRange() == NSRange(location: offset, length: 0) }
    text.insertText("x", replacementRange: text.selectedRange())
    try await a923Until("editing invalidates the excerpt and jump") {
        node(error) == nil && node("data.console.showError") == nil
    }
    #expect(spy.bodies.count == 1 && model.statements == [sql])
}

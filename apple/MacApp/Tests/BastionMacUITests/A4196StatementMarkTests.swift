import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4196_idleMarkerFollowsTheBlockSelectionAndScrollThenYieldsToTheRun() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let spy = DataRequests()
    let model = spy.model
    model.connections = DataSample.connections
    try await spy.openBrowser()
    model.show(.console)
    let prefix = "SELECT '🌐e\u{301}';\n\n"
    let block = "SELECT city\nFROM profiles\nWHERE city IS NOT NULL;"
    let document = prefix + block + String(repeating: "\n\nSELECT 3;", count: 40)
    model.sql = document
    let root = NSHostingView(rootView: DataConsoleView(model: model))
    let window = host(root, size: NSSize(width: 720, height: 640))
    defer { window.close() }
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    if #available(macOS 15, *) { text.writingToolsBehavior = .none }
    var parent = text.superview
    while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
    let editor = try #require(parent as? DataSQLEditor)
    try #require(window.makeFirstResponder(text))
    let idle = "data.console.idleMarker"
    let running = "data.console.runningMarker"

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

    @MainActor func expectIdle(_ line: Int) async throws {
        try await a923Until("idle statement on line \(line)") {
            node(idle)?.accessibilityLabel?() == "Run statement starting on editor line \(line)" && node(running) == nil
        }
    }

    let caret = NSRange(location: (document as NSString).range(of: "WHERE").location, length: 0)
    text.setSelectedRange(caret)
    try await expectIdle(3)
    let scroll = try #require(text.enclosingScrollView)
    let initial = try #require(node(idle)?.accessibilityFrame?())
    scroll.contentView.scroll(to: NSPoint(x: 0, y: editor.code.lineHeight))
    scroll.reflectScrolledClipView(scroll.contentView)
    try await a923Until("marker tracks the scroll") {
        guard let frame = node(idle)?.accessibilityFrame?() else { return false }
        return frame.midY > initial.midY
    }
    scroll.contentView.scroll(to: .zero)
    scroll.reflectScrolledClipView(scroll.contentView)
    text.setSelectedRange((document as NSString).range(of: "FROM profiles"))
    try await expectIdle(4)
    let separator = prefix.utf16.count - 1
    text.setSelectedRange(NSRange(location: separator, length: 0))
    try await a923Until("no statement on a separator") { node(idle) == nil && node(running) == nil }

    // Merge the blocks without moving the caret in the resulting document.
    text.setSelectedRange(caret)
    try await expectIdle(3)
    text.insertText(" ", replacementRange: NSRange(location: separator, length: 1))
    text.setSelectedRange(caret)
    try await expectIdle(1)
    text.undoManager?.undo()
    text.setSelectedRange(caret)
    try await expectIdle(3)
    let source = try #require(DataDialectSource(model))
    editor.choose(.mysql, on: source, controls: editor.controls)
    try await a923Until("preview has no live marker") {
        node(idle) == nil && find(root, "data.dialect.draft") != nil
    }
    editor.choose(source.active, on: source, controls: editor.controls)
    try await expectIdle(3)
    #expect(text.string == document && text.selectedRange() == caret)
    #expect(spy.bodies.isEmpty && model.statements.isEmpty)

    var pending: CheckedContinuation<Void, Never>?
    defer { pending?.resume() }
    spy.respond = { body in
        if case .runDataQuery = body {
            await withCheckedContinuation { pending = $0 }
            return .dataResult(DataSample.result)
        }
        return try DataSample.answer(body)
    }
    editor.submit()
    try await a923Until("running marker replaces the idle marker") {
        pending != nil && node(running)?.accessibilityLabel?() == "Running statement starting on editor line 3" && node(idle) == nil
    }
    text.setSelectedRange(NSRange(location: 0, length: 0))
    #expect(node(running)?.accessibilityLabel?() == "Running statement starting on editor line 3")
    pending?.resume()
    pending = nil
    try await expectIdle(1)
    #expect(model.statements == [block] && spy.bodies.count == 1 && !window.isVisible)
}

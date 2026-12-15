import AppKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4207_dragSharesSurviveReopenAndOtherWindowsWithoutStoringClamps() {
    let defaults = MemoryDefaults()
    var first = DataConsoleSplit(defaults: defaults)
    var second = DataConsoleSplit(defaults: defaults)
    #expect(first.edge(horizontal: true, length: 800, minimum: 100) == 400)
    #expect(first.edge(horizontal: true, length: 800, minimum: 100, position: 760) == 700)
    #expect(defaults.object(forKey: DataConsoleSplit.key) == nil)
    first.resize(horizontal: true, position: 600, length: 800, minimum: 100)
    second.resize(horizontal: false, position: 150, length: 600, minimum: 100)

    var reopened = DataConsoleSplit(defaults: defaults)
    #expect(reopened.edge(horizontal: true, length: 240, minimum: 100) == 140)
    #expect(reopened.edge(horizontal: false, length: 240, minimum: 100) == 100)
    reopened.resize(horizontal: true, position: 120, length: 240, minimum: 120)
    reopened.resize(horizontal: false, position: .nan, length: 600, minimum: 100)
    let restored = DataConsoleSplit(defaults: defaults)
    #expect(restored.edge(horizontal: true, length: 1600, minimum: 100) == 1200)
    #expect(restored.edge(horizontal: false, length: 1200, minimum: 100) == 300)
    #expect(defaults.object(forKey: DataConsoleSplit.key) as? [String: Double] == ["across": 0.75, "down": 0.25])
}

@MainActor @Test func a4207_invalidSharesAreIgnoredIndependentlyAndNeverRepairedOnRead() {
    let defaults = MemoryDefaults()
    let bad: [Any] = ["0.25", true, Double.nan, Double.infinity, -Double.infinity, -0.5, 0.0, 1.0, 1.5]
    for value in bad {
        let record: [String: Any] = ["across": value, "down": 0.25, "unknown": 1]
        defaults.set(record, forKey: DataConsoleSplit.key)
        let split = DataConsoleSplit(defaults: defaults)
        #expect(split.edge(horizontal: true, length: 800, minimum: 100) == 400)
        #expect(split.edge(horizontal: false, length: 800, minimum: 100) == 200)
        #expect((defaults.object(forKey: DataConsoleSplit.key) as? [String: Any])?["unknown"] as? Int == 1)
    }
    defaults.set("corrupt", forKey: DataConsoleSplit.key)
    let split = DataConsoleSplit(defaults: defaults)
    #expect(split.edge(horizontal: false, length: 800, minimum: 100) == 400)
    #expect(defaults.string(forKey: DataConsoleSplit.key) == "corrupt")
}

@MainActor @Test func a4207_dividerRestoresBothDirectionsAndKeepsTheEditorWhenNarrow() async throws {
    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }

    let defaults = MemoryDefaults()
    let wide = NSSize(width: 960, height: 660)
    var height: CGFloat = 0
    var width: CGFloat = 0
    for reopening in [false, true] {
        let spy = DataRequests()
        spy.model.connections = DataSample.connections
        try await spy.openBrowser()
        spy.model.show(.console)
        let root = NSHostingView(rootView: DataConsoleView(model: spy.model, sizes: DataConsoleSplit(defaults: defaults)))
        let window = host(root, size: wide)
        defer { window.close() }
        let text = try #require(find(root, CodeViewID.text) as? NSTextView)
        if #available(macOS 15, *) { text.writingToolsBehavior = .none }
        var parent = text.superview
        while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
        let editor = try #require(parent as? DataSQLEditor)
        try #require(window.makeFirstResponder(text))
        text.insertText("SELECT 1;", replacementRange: text.selectedRange())
        text.breakUndoCoalescing()
        let selection = text.selectedRange()
        let undo = try #require(text.undoManager)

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

        @MainActor func wait(_ reason: String, _ condition: @MainActor () -> Bool) async throws {
            try await a923Until(reason) {
                root.layoutSubtreeIfNeeded()
                return condition()
            }
        }

        try await wait("default stacked layout") { editor.bounds.width == wide.width && editor.bounds.height > 0 }
        if reopening {
            #expect(editor.bounds.height == height)
        } else {
            #expect(defaults.object(forKey: DataConsoleSplit.key) == nil)
            let initial = editor.bounds.height
            try #require(node("data.console.divider")?.accessibilityPerformIncrement?() == true)
            try await wait("taller query") { editor.bounds.height > initial }
            height = editor.bounds.height
        }
        try await wait("layout control is ready") { node("data.console.layout")?.isAccessibilityEnabled?() == true }
        try #require(node("data.console.layout")?.accessibilityPerformPress?() == true)
        try await wait("side by side") { editor.bounds.width > 0 && editor.bounds.width < wide.width }
        if reopening {
            #expect(editor.bounds.width == width)
        } else {
            let initial = editor.bounds.width
            try #require(node("data.console.divider")?.accessibilityPerformDecrement?() == true)
            try await wait("narrower query") { editor.bounds.width < initial }
            width = editor.bounds.width
        }
        let saved = try #require(defaults.object(forKey: DataConsoleSplit.key) as? [String: Double])
        window.setContentSize(NSSize(width: 480, height: wide.height))
        try await wait("narrow fallback") { editor.bounds.width == 480 }
        window.setContentSize(wide)
        try await wait("restored side by side") { editor.bounds.width == width }
        #expect(defaults.object(forKey: DataConsoleSplit.key) as? [String: Double] == saved)
        #expect(find(root, CodeViewID.text) === text && window.firstResponder === text)
        #expect(text.string == "SELECT 1;" && text.selectedRange() == selection)
        #expect(text.undoManager === undo && undo.canUndo)
        #expect(spy.bodies.isEmpty && spy.model.statements.isEmpty && !window.isVisible)
    }
}

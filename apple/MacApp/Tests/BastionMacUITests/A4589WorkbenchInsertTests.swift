import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private struct A4589Scene {
    let requests: DataRequests
    let wire: A923Host
    let link: Connection
    let root: NSView
    let window: NSWindow
    let editor: DataSQLEditor
    let text: NSTextView

    func node(_ word: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let item = stack.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == word || item.accessibilityLabel?() == word { return item }
            stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func press(_ word: String) async throws {
        try await a923Until("enabled \(word)") { node(word)?.isAccessibilityEnabled?() == true }
        try #require(node(word)?.accessibilityPerformPress?() == true)
    }

    static func visit(_ check: @MainActor (Self) async throws -> Void) async throws {
        let requests = DataRequests()
        let model = requests.model
        model.connections = DataSample.connections
        try await requests.openBrowser()
        model.show(.console)
        model.sql = "SELECT '🏔️' FROM target"
        var schema = DataSample.schema
        var table = DataSample.fights
        table.columns.append(.with { $0.name = "bad\"name"; $0.type = "text" })
        table.columns.append(.with { $0.name = "picture"; $0.type = "bytea" })
        schema.namespaces[0].objects = [table]
        model.schemas[model.selectedID] = schema

        let app: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let get = NSSelectorFromString("accessibilityAttributeValue:")
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        let before = app.perform(get, with: key)?.takeUnretainedValue() as? Bool ?? false
        _ = app.perform(set, with: NSNumber(value: true), with: key)
        defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
        let root = NSHostingView(rootView: DataConsoleView(model: model, sizes: DataConsoleSplit(defaults: MemoryDefaults())))
        let window = host(root, size: NSSize(width: 1370, height: 840))
        defer { window.close() }
        let text = try #require(find(root, CodeViewID.text) as? NSTextView)
        if #available(macOS 15, *) { text.writingToolsBehavior = .none }
        var parent = text.superview
        while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
        let editor = try #require(parent as? DataSQLEditor)
        let wire = A923Host()
        let link = try await a923Connect(wire)
        model.explainConnection = { link }
        do {
            let scene = Self(requests: requests, wire: wire, link: link, root: root, window: window, editor: editor, text: text)
            try #require(window.makeFirstResponder(text))
            text.setSelectedRange((model.sql as NSString).range(of: "target"))
            try await scene.press("data.console.workbench")
            try await scene.press("public.fights")
            try await a923Until("inspected table is ready") {
                scene.node("data.console.workbench.insert")?.isAccessibilityEnabled?() == true
            }
            try await check(scene)
            #expect(requests.bodies.isEmpty && model.statements.isEmpty && !window.isVisible)
            #expect(await wire.commands.isEmpty)
        } catch {
            await link.stop()
            throw error
        }
        await link.stop()
    }
}

@MainActor @Test func a4589_explicitInsertQuotesEachNameAndPreservesUndo() async throws {
    try await A4589Scene.visit { scene in
        let text = scene.text
        let model = scene.requests.model
        let undo = try #require(text.undoManager)
        let draft = text.string
        #expect(draft == "SELECT '🏔️' FROM target")
        #expect(text.selectedRange() == (draft as NSString).range(of: "target"))
        #expect(scene.node("bad\"name") == nil && scene.node("picture") == nil)
        try await scene.press("data.console.workbench.insert")
        let replaced = "SELECT '🏔️' FROM \"public\".\"fights\""
        try await a923Until("only the selected text changed") { model.sql == replaced }
        #expect(text.string == replaced && scene.window.firstResponder === text)
        #expect(text.selectedRange() == (replaced as NSString).range(of: "\"public\".\"fights\""))
        undo.undo()
        #expect(model.sql == draft && text.string == draft)

        let caret = NSRange(location: "SELECT ".utf16.count, length: 0)
        text.setSelectedRange(caret)
        try await scene.press("goal")
        #expect(text.string == draft && text.selectedRange() == caret)
        try await scene.press("data.console.workbench.insert")
        try await a923Until("column inserted at caret") { model.sql == "SELECT \"goal\"'🏔️' FROM target" }
        #expect(text.selectedRange() == NSRange(location: caret.location + "\"goal\"".utf16.count, length: 0))
        #expect(text.undoManager === undo)
        undo.undo()
        #expect(text.string == draft && model.sql == draft)
    }
}

@MainActor @Test func a4589_hiddenChangedAndReconnectedTargetsCannotInsert() async throws {
    try await A4589Scene.visit { scene in
        let model = scene.requests.model
        let editor = scene.editor
        let text = scene.text
        let draft = model.sql
        let selection = text.selectedRange()
        let source = try #require(DataSQLSuggestion.Source(model, selection: selection))
        let schema = try #require(model.schema)
        let catalog = try #require(DataSQLSuggestion.Catalog(schema, id: model.structureID, kind: .postgres))
        let table = try #require(DataWorkbenchSchema(model, catalog: catalog)?.tables.first)
        #expect(table.insertion(column: "bad\"name", revision: source.schema) == nil)
        #expect(table.insertion(column: "picture", revision: source.schema) == nil)
        #expect(table.insertion(column: "goal", revision: UUID()) == nil)
        let proposed = await editor.nameTarget(source, table: table, column: nil)
        let ready = try #require(proposed)
        await editor.insertName(ready) { false }
        text.setSelectedRange(NSRange(location: 0, length: 0))
        await editor.insertName(ready) { true }
        text.setSelectedRange(selection)
        editor.isHidden = true
        await editor.insertName(ready) { true }
        editor.isHidden = false
        model.explainConnection = { nil }
        await editor.insertName(ready) { true }
        let link = scene.link
        model.explainConnection = { link }
        let generation = ready.generation
        await scene.wire.cut(1)
        try await a923Until("new generation") {
            guard let current = await link.chatActionGeneration else { return false }
            return current != generation
        }
        await editor.insertName(ready) { true }
        #expect(model.sql == draft && text.string == draft)
        let next = await editor.nameTarget(source, table: table, column: "goal")
        let column = try #require(next)
        let dialect = try #require(DataDialectSource(model))
        editor.choose(.mysql, on: dialect, controls: editor.controls)
        try #require(editor.preview != nil)
        await editor.insertName(column) { true }
        #expect(model.sql == draft && text.string == draft)
    }
}

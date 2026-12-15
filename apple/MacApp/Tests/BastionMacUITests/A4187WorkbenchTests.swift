import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private struct A4187Console {
    let calls: DataRequests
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

@MainActor private func a4187Visit(draft: String = "", _ test: @MainActor (A4187Console) async throws -> Void) async throws {
    let calls = DataRequests()
    calls.model.connections = DataSample.connections
    try await calls.openBrowser()
    calls.model.show(.console)
    calls.model.sql = draft
    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
    let root = NSHostingView(rootView: DataConsoleView(model: calls.model))
    let window = host(root, size: NSSize(width: 1370, height: 760))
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
        try await test(A4187Console(calls: calls, root: root, window: window, editor: editor, text: text))
        #expect(!window.isVisible && calls.bodies.isEmpty)
        #expect(await wire.commands.isEmpty)
    } catch {
        await link.stop()
        throw error
    }
    await link.stop()
}

@MainActor @Test func a4187_searchUsesVisibleVerifiedNamesAndHidesStaleOrPartialSchemas() async throws {
    try await a4187Visit { scene in
        let model = scene.model
        var schema = DataSample.schema
        var system = DataSample.profiles
        system.name = "internal_catalog"
        schema.namespaces.append(.with { $0.name = "pg_catalog"; $0.objects = [system] })
        schema.namespaces[0].objects[0].columns.append(.with { $0.name = "portrait"; $0.type = "bytea" })
        model.schemas[model.selectedID] = schema
        let catalog = try #require(DataSQLSuggestion.Catalog(schema, id: model.structureID, kind: .postgres))
        let names = try #require(DataWorkbenchSchema(model, catalog: catalog))
        #expect(names.matching("internal_catalog").isEmpty && names.matching("portrait").isEmpty)
        #expect(names.matching("STARTS_at").first?.columns == ["starts_at"])
        try await scene.press("data.console.workbench")
        try await scene.show("public.profiles")
        try await scene.press("public.fights")
        try await scene.show("data.console.workbench.column")
        @MainActor func field(_ view: NSView) -> NSTextField? {
            if let text = view as? NSTextField, text.isEditable, !text.isHiddenOrHasHiddenAncestor { return text }
            for child in view.subviews {
                if let text = field(child) { return text }
            }
            return nil
        }
        let search = try #require(field(scene.root))
        try #require(scene.window.makeFirstResponder(search))
        let input = try #require(scene.window.firstResponder as? NSTextView)
        if #available(macOS 15, *) { input.writingToolsBehavior = .none }
        input.insertText("STARTS_at", replacementRange: input.selectedRange())
        try await a923Until("column filter keeps only its table") {
            scene.node("public.profiles") == nil && scene.node("public.fights") != nil
        }
        #expect(scene.text.string.isEmpty && model.sql.isEmpty)
        model.cut = true
        try await scene.show("data.console.workbench.unavailable")
        #expect(DataWorkbenchSchema(model, catalog: catalog) == nil)
        #expect(scene.node("data.console.workbench.table") == nil)
        model.cut = false
        try await scene.show("public.profiles")
        model.schemas[model.selectedID]?.cut = true
        try await scene.show("data.console.workbench.unavailable")
        model.schemas[model.selectedID] = schema
        try await scene.show("public.profiles")
        model.connections = DataSample.connections
        try await scene.show("data.console.workbench.unavailable")
        #expect(scene.node("public.profiles") == nil)
    }
}

@MainActor @Test func a4187_dockedMenuReturnsToTheSameEditorAcrossNarrowAndSideBySideLayouts() async throws {
    try await a4187Visit { scene in
        let text = scene.text
        try await scene.press("data.console.layout")
        try await a923Until("side by side") {
            scene.root.layoutSubtreeIfNeeded()
            return scene.editor.bounds.width > 0 && scene.editor.bounds.width < scene.root.bounds.width
        }
        let split = scene.editor.bounds.width
        let draft = "SELECT * FROM fi"
        text.insertText(draft, replacementRange: text.selectedRange())
        text.breakUndoCoalescing()
        try await scene.show("data.console.complete.0")
        let menu = try #require(scene.editor.completion)
        let selection = text.selectedRange()
        let undo = try #require(text.undoManager)
        try await scene.press("data.console.workbench")
        try await scene.show("data.console.workbench.inspector")
        let detail = try #require(scene.node("data.console.complete.detail")?.accessibilityFrame?())
        #expect(detail.minX >= text.accessibilityFrame().maxX)
        text.doCommand(by: #selector(NSResponder.moveDown(_:)))
        #expect(scene.editor.completion?.index == menu.index + 1)
        scene.window.setContentSize(NSSize(width: 480, height: 660))
        try await a923Until("narrow Workbench with inline detail") {
            scene.node("data.console.workbench.inspector") == nil && scene.node("data.console.complete.detail") != nil
                && scene.editor.bounds.width == 480
        }
        #expect(scene.editor.completion?.id == menu.id && text.selectedRange() == selection)
        try await scene.press("data.console.workbench")
        scene.window.setContentSize(NSSize(width: 1370, height: 760))
        try await a923Until("original split") {
            scene.root.layoutSubtreeIfNeeded()
            return scene.editor.bounds.width == split
        }
        #expect(find(scene.root, CodeViewID.text) === text && scene.window.firstResponder === text)
        #expect(text.string == draft && text.selectedRange() == selection && text.undoManager === undo)
        undo.undo()
        try await a923Until("Undo leaves the editor empty") { scene.model.sql.isEmpty }
    }
}

@MainActor @Test func a4187_recentStatementsNeedAnExplicitPressAndTheSameHistoryEntry() async throws {
    try await a4187Visit(draft: "SELECT 1") { scene in
        let model = scene.model
        let text = scene.text
        model.history.record("SELECT 7", host: model.hostID, connection: model.selectedID)
        let undo = try #require(text.undoManager)
        try await scene.press("data.console.workbench")
        let recent = "data.console.workbench.history.0"
        try await scene.show(recent)
        #expect(text.string == "SELECT 1" && scene.editor.history == nil)
        try await scene.press(recent)
        try await a923Until("explicit recall") { text.string == "SELECT 1\n\nSELECT 7" }
        #expect((text.string as NSString).substring(with: text.selectedRange()) == "SELECT 7")
        try #require(undo.canUndo)
        undo.undo()
        try await a923Until("restore draft") { text.string == "SELECT 1" }
        let row = try #require(scene.node(recent))
        model.history.record("SELECT 9", host: model.hostID, connection: model.selectedID)
        try #require(row.accessibilityPerformPress?() == true)
        #expect(text.string == "SELECT 1" && model.statements == ["SELECT 9", "SELECT 7"])
    }
}

@MainActor @Test func a4187_workbenchSuppressesPrivateChoicesAndDefaultsAndReusesVerifiedCorrections() async throws {
    try await a4187Visit { scene in
        let text = scene.text
        let model = scene.model
        var schema = DataSample.schema
        schema.namespaces[0].objects[0].columns.append(.with { $0.name = "tile"; $0.type = "bytea" })
        model.schemas[model.selectedID] = schema
        try await scene.press("data.console.workbench")
        try await scene.show("data.console.workbench.inspector")
        let draft = "SELECT * FROM profiles p WHERE p.ti"
        text.insertText(draft, replacementRange: text.selectedRange())
        try await scene.show("data.console.complete.detail")
        let menu = try #require(scene.editor.completion)
        #expect(menu.choices.items.map(\.name) == ["time_zone"])
        #expect(scene.node("data.console.complete.default") == nil)
        model.cut = true
        scene.editor.complete(menu, at: menu.index)
        try await scene.show("data.console.workbench.unavailable")
        #expect(scene.node("data.console.complete.detail") == nil && text.string == draft)
        model.cut = false
        text.insertText(DataSample.invalidQuery, replacementRange: NSRange(location: 0, length: draft.utf16.count))
        try await scene.show("data.console.correct")
        #expect(scene.editor.suggestion?.edit.name == "fight_members" && text.string == DataSample.invalidQuery)
        try await scene.press("data.console.correct")
        try await a923Until("verified correction") { text.string == "SELECT * FROM fight_members;" }
    }
}

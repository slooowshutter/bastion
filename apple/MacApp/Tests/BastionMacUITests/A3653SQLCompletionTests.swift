import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor
private func choices53(
    _ marked: String, schema: BNDataSchema? = nil, kind: BNDataKind = .postgres, explicit: Bool = false
) throws -> DataSQLCompletion.Choices? {
    guard let catalog = DataSQLSuggestion.Catalog(schema ?? DataSample.schema, id: UUID(), kind: kind) else { return nil }
    let position = marked.firstIndex(of: "|") ?? marked.endIndex
    let range = NSRange(location: marked[..<position].utf16.count, length: 0)
    do {
        return try DataSQLFormatter.advice(marked.replacingOccurrences(of: "|", with: ""), selection: range, kind: kind,
                                           catalog: catalog, explicit: explicit)?.choices
    } catch is DataSQLFormatter.Failure {
        return nil
    }
}

@MainActor @Test func a3653_offersOnlyUnambiguousRelationsAndKnownQualifiedFields() throws {
    let tables = try #require(try choices53("SELECT '🌐' FROM public.fi"))
    #expect(tables.items.map(\.name) == ["fight_members", "fights"])
    #expect(tables.range == NSRange(location: "SELECT '🌐' FROM public.".utf16.count, length: 2))
    #expect(tables.items.last?.summary.contains("64 rows") == true)
    #expect(try choices53("SELECT * FROM profiles AS p JOIN fight_m")?.items.first?.name == "fight_members")
    #expect(try choices53("SELECT * FROM ") == nil)
    #expect(try choices53("SELECT * FROM ", explicit: true)?.items.isEmpty == false)
    let name = try #require(choices53("SELECT p.usern| FROM public.profiles AS p")?.items.first)
    #expect(name.name == "username" && name.summary.contains("text") && !name.comment.isEmpty)
    let fields = try #require(try choices53("SELECT * FROM profiles WHERE profiles."))
    #expect(fields.items.first(where: { $0.name == "id" })?.summary.contains("Primary key") == true)
    #expect(fields.items.first(where: { $0.name == "bio" })?.summary.contains("Nullable") == true)
    #expect(try choices53("SELECT * FROM profiles p JOIN fights f ON f.go")?.items.first?.name == "goal")
}

@MainActor @Test func a3653_rejectsOpaqueTokensUnknownScopesAndStaleOrPartialMetadata() throws {
    for sql in [
        "SELECT * FROM /* fi| */", "SELECT * FROM -- fi", "SELECT 'FROM fi|'", #"SELECT * FROM "fi|""#,
        "SELECT $$FROM fi|$$", "SELECT * FROM :fi", "SELECT * FROM $1", "WITH q AS (SELECT * FROM fi|) SELECT * FROM q",
        "SELECT * FROM fi|ghts", "SELECT * FROM absent.fi", "SELECT * FROM unknown JOIN fi", "SELECT * FROM fi; DELETE FROM t",
        "SELECT p.id| FROM profiles p", "SELECT q.bi| FROM profiles p", "SELECT profiles.bi| FROM profiles p",
        "SELECT p.bi| FROM profiles p JOIN fights p ON true", "SELECT q.na| FROM (SELECT * FROM fights) q",
        "SELECT * FROM public.fi|()", "UPDATE profiles SET username = 'FROM fi|'", "SELECT * FROM fi\u{202e}",
    ] {
        #expect(try choices53(sql, explicit: true) == nil)
    }
    var schema = DataSample.schema
    schema.namespaces.append(.with { $0.name = "other"; $0.objects = [DataSample.profiles] })
    #expect(try choices53("SELECT * FROM prof", schema: schema) == nil)
    #expect(try choices53("SELECT * FROM other.prof", schema: schema)?.items.count == 1)
    #expect(try choices53("SELECT p.ci| FROM profiles p", schema: schema) == nil)
    schema.namespaces[1].objects[0].columns.append(DataSample.profiles.columns[0])
    #expect(try choices53("SELECT * FROM other.prof", schema: schema) == nil)
    schema.cut = true
    #expect(try choices53("SELECT * FROM public.prof", schema: schema) == nil)
    #expect(try choices53("SELECT * FROM prof", kind: .sqlite) == nil)
    var sqlite = BNDataSchema()
    sqlite.server = "SQLite 3"
    sqlite.namespaces = [.with { $0.name = "main"; $0.objects = [DataSample.profiles] }]
    #expect(try choices53("SELECT * FROM main.pro", schema: sqlite, kind: .sqlite)?.items.first?.name == "profiles")
}

@MainActor
private struct CompletionScene53 {
    let spy = DataRequests()
    let wire = A923Host()

    func use(_ exercise: @MainActor (DataSQLEditor, NSTextView, NSWindow, NSView) async throws -> Void) async throws {
        spy.model.connections = DataSample.connections
        try await spy.openBrowser()
        spy.model.show(.console)
        let root = NSHostingView(rootView: DataConsoleView(model: spy.model).background(DataLook.work))
        let window = host(root, size: NSSize(width: 720, height: 600))
        defer { window.close() }
        let text = try #require(find(root, CodeViewID.text) as? NSTextView)
        if #available(macOS 15, *) { text.writingToolsBehavior = .none }
        var parent = text.superview
        while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
        let editor = try #require(parent as? DataSQLEditor)
        let link = try await a923Connect(wire)
        spy.model.explainConnection = { link }
        do {
            try #require(window.makeFirstResponder(text))
            text.insertText("SELECT * FROM fi", replacementRange: text.selectedRange())
            try await spy.wait { editor.completion != nil }
            try await exercise(editor, text, window, root)
            #expect(spy.bodies.isEmpty && spy.model.statements.isEmpty)
            #expect(await wire.commands.isEmpty)
        } catch {
            await link.stop()
            throw error
        }
        await link.stop()
    }
}

@MainActor @Test func a3653_typedPrefixArrowsTabUndoEscapeAndControlSpaceStayInTheEditor() async throws {
    let scene = CompletionScene53()
    try await scene.use { editor, text, window, _ in
        let first = try #require(editor.completion)
        text.doCommand(by: #selector(NSResponder.moveDown(_:)))
        #expect(editor.completion?.index == first.index + 1)
        text.doCommand(by: #selector(NSResponder.moveUp(_:)))
        #expect(editor.completion?.index == first.index)
        text.doCommand(by: #selector(NSResponder.moveDown(_:)))
        text.doCommand(by: #selector(NSResponder.insertTab(_:)))
        try await a923Until("Tab inserted the selected table") { text.string == "SELECT * FROM fights" }
        #expect(text.selectedRange() == NSRange(location: text.string.utf16.count, length: 0))
        let undo = try #require(text.undoManager)
        undo.undo()
        #expect(text.string == "SELECT * FROM fi" && scene.spy.model.sql == text.string)
        // AppKit may select the restored prefix on undo. Proposals require a caret.
        text.setSelectedRange(NSRange(location: text.string.utf16.count, length: 0))
        try await a923Until("the restored table prefix") { editor.completion != nil }
        let escape = try #require(keyEvent("\u{1b}", code: escapeKey))
        try #require(editor.performKeyEquivalent(with: escape))
        #expect(editor.completion == nil && window.firstResponder === text)
        text.insertText("SELECT * FROM ", replacementRange: NSRange(location: 0, length: text.string.utf16.count))
        let shortcut = try #require(keyEvent(" ", .control))
        try #require(editor.performKeyEquivalent(with: shortcut))
        try await a923Until("Control-Space listed tables after FROM") { editor.completion != nil }
        let menu = try #require(editor.completion)
        let name = menu.choices.items[menu.index].name
        text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await a923Until("Return inserted the selected table") { text.string == "SELECT * FROM " + name }
    }
}

@MainActor @Test func a3653_renderedMouseActionUsesTheHighlightedAliasScope() async throws {
    let scene = CompletionScene53()
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    try await scene.use { editor, text, _, root in
        let sql = "SELECT * FROM profiles p WHERE p.usern"
        text.insertText(sql, replacementRange: NSRange(location: 0, length: text.string.utf16.count))
        try await scene.spy.wait { editor.completion?.choices.items.first?.name == "username" }
        @MainActor func button() -> AnyObject? {
            root.layoutSubtreeIfNeeded()
            var queue: [AnyObject] = [root]
            var next = 0
            var seen = Set<ObjectIdentifier>()
            while next < queue.count {
                let node = queue[next]
                next += 1
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                if node.accessibilityIdentifier?() == "data.console.complete.0",
                   node.accessibilityLabel?() == "Insert username from public.profiles" { return node }
                queue += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a923Until("the visible username completion button") { button() != nil }
        Attachment.record(try Snapshotter.png(of: root, size: root.frame.size, scale: 1), named: "a3653-column.png")
        try #require(button()?.accessibilityPerformPress?() == true)
        try await scene.spy.wait { text.string == sql + "ame" }
    }
}

@MainActor @Test func a3653_caretFocusAndSchemaReplacementRejectStaleChoices() async throws {
    let scene = CompletionScene53()
    try await scene.use { editor, text, window, _ in
        let menu = try #require(editor.completion)
        text.setSelectedRange(NSRange(location: 0, length: 1))
        editor.complete(menu, at: menu.index)
        try await scene.spy.wait { editor.completion == nil }
        text.setSelectedRange(menu.source.selection)
        try await scene.spy.wait { editor.completion != nil }
        let focused = try #require(editor.completion)
        try #require(window.makeFirstResponder(nil))
        editor.complete(focused, at: focused.index)
        try await scene.spy.wait { editor.completion == nil }
        try #require(window.makeFirstResponder(text))
        try await scene.spy.wait { editor.completion != nil }
        let old = try #require(editor.completion)
        var partial = DataSample.schema
        partial.cut = true
        scene.spy.model.schemas[DataSample.local.connectionID] = partial
        editor.complete(old, at: old.index)
        try await scene.spy.wait { editor.completion == nil }
        #expect(text.string == "SELECT * FROM fi")
    }
}

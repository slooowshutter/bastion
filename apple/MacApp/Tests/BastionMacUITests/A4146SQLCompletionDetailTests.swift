import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4146_emphasisUsesOnlyTheVerifiedPrefixAndLeavesSpellingIntact() throws {
    let catalog = try #require(DataSQLSuggestion.Catalog(DataSample.schema, id: UUID(), kind: .postgres))
    func choices(_ sql: String) throws -> DataSQLCompletion.Choices {
        let caret = NSRange(location: sql.utf16.count, length: 0)
        let advice = try DataSQLFormatter.advice(sql, selection: caret, kind: .postgres, catalog: catalog)
        return try #require(advice?.choices)
    }

    let base = "SELECT '🌐' FROM profiles p WHERE p."
    let typed = try choices(base + "uP")
    let index = typed.items.startIndex
    #expect(index > 0 && typed.range == NSRange(location: base.utf16.count, length: 2))
    let label = typed.highlightedName(at: index)
    #expect(String(label.characters) == "updated_at")
    let marked = label.runs.filter { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
    let prefix = try #require(marked.first)
    #expect(marked.count == 1 && String(label[prefix.range].characters) == "up")
    let empty = try choices(base)
    let first = empty.highlightedName(at: empty.items.startIndex)
    #expect(first.runs.allSatisfy { $0.inlinePresentationIntent == nil })
    #expect(String(first.characters) == empty.items.first?.name)
}

@Test func a4146_onlySafeReportedDefaultsReachTheSelectedColumn() {
    func item(_ name: String, _ value: String, type: String = "text") -> DataSQLCompletion.Item {
        let field = BNDataColumn.with { $0.name = name; $0.type = type; $0.defaultValue = value }
        return .init(name: name, folded: name.lowercased(), scope: "public.profiles", column: field, table: nil)
    }
    #expect(item("city", "'Paris'::text").reportedDefault == "'Paris'::text")
    #expect(item("city", "").reportedDefault == nil)
    #expect(item("city", "  \n").reportedDefault == nil)
    #expect(item("password", "NULL").reportedDefault == nil)
    #expect(item("payload", "NULL", type: "bytea").reportedDefault == nil)
    #expect(item("city", "'a\u{202e}b'").reportedDefault == nil)
    #expect(item("city", String(repeating: "a", count: Limits.toolCallMostShown + 1)).reportedDefault == nil)
}

@MainActor @Test func a4146_narrowDetailsStayWithTheSelectionAndCommitTheFilteredIndex() async throws {
    let spy = DataRequests()
    spy.model.connections = DataSample.connections
    try await spy.openBrowser()
    spy.model.show(.console)
    let wire = A923Host()
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
    let root = NSHostingView(rootView: DataConsoleView(model: spy.model))
    let window = host(root, size: NSSize(width: 840, height: 680))
    defer { window.close() }
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    if #available(macOS 15, *) { text.writingToolsBehavior = .none }
    var parent = text.superview
    while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
    let editor = try #require(parent as? DataSQLEditor)
    try #require(window.makeFirstResponder(text))

    @MainActor func node(_ suffix: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var queue: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        var index = 0
        while index < queue.count {
            let item = queue[index]
            index += 1
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == "data.console.complete." + suffix { return item }
            queue += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    let link = try await a923Connect(wire)
    spy.model.explainConnection = { link }
    do {
        let prefix = "SELECT * FROM profiles p WHERE p."
        let draft = prefix + "U"
        text.insertText(draft, replacementRange: text.selectedRange())
        try await a923Until("default beside the SQL proposals") {
            guard let name = node("0")?.accessibilityFrame?(), let value = node("default")?.accessibilityFrame?() else { return false }
            return name.width > 0 && value.width > 0 && name.maxX <= value.minX
        }
        let menu = try #require(editor.completion)
        #expect(menu.choices.items.map(\.name) == ["updated_at", "username"])
        #expect(menu.index > 0 && menu.choices.items[menu.index].reportedDefault == "now()")
        window.setContentSize(NSSize(width: 440, height: 680))
        try await a923Until("default below the SQL proposals") {
            guard let name = node("0")?.accessibilityFrame?(), let value = node("default")?.accessibilityFrame?() else { return false }
            return name.width > 0 && value.maxY <= name.minY && value.intersects(window.frame) && value.minX < name.maxX
        }
        #expect(editor.completion?.id == menu.id && window.firstResponder === text)
        text.doCommand(by: #selector(NSResponder.moveDown(_:)))
        try await a923Until("the next selection has no default") {
            editor.completion?.index == menu.index + 1 && node("default") == nil && node("1") != nil
        }
        let selected = try #require(node("1"))
        #expect(selected.accessibilityLabel?() == "Insert username from public.profiles")
        try #require(selected.accessibilityPerformPress?() == true)
        try await a923Until("the exact name replaced the mixed case prefix") { text.string == prefix + "username" }
        let undo = try #require(text.undoManager)
        undo.undo()
        #expect(text.string == draft && spy.model.sql == draft)
        text.setSelectedRange(NSRange(location: draft.utf16.count, length: 0))
        try await a923Until("the reinstated default") { editor.completion != nil && node("default") != nil }
        let escape = try #require(keyEvent("\u{1b}", code: escapeKey))
        try #require(editor.performKeyEquivalent(with: escape))
        try await a923Until("Escape dismissed proposals and details") { editor.completion == nil && node("detail") == nil }
        #expect(!window.isVisible && spy.bodies.isEmpty && spy.model.statements.isEmpty)
        #expect(await wire.commands.isEmpty)
    } catch {
        await link.stop()
        throw error
    }
    await link.stop()
}

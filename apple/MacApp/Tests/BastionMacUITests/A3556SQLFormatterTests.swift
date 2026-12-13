import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private func a3556Format(_ text: String, kind: BNDataKind = .postgres) throws -> String {
    try DataSQLFormatter.format(text, selection: NSRange(location: 0, length: text.utf16.count), kind: kind).sql
}

@Test func a3556_clausesJoinsBetweenAndNestedPredicatesAreIdempotent() throws {
    let source = "select q.id from scores q left outer join teams t on t.id=q.team where q.points between (1 + 2) and $1 and q.flag is distinct from false or exists (select 1 from ranks r where r.id=q.id and r.n>0) group by q.id having count(*)>1 order by q.id desc limit 4 offset 1;"
    let expected = """
        SELECT q.id
        FROM scores q
        LEFT OUTER JOIN teams t ON t.id=q.team
        WHERE q.points BETWEEN (1 + 2) AND $1
          AND q.flag IS DISTINCT FROM FALSE
          OR EXISTS (SELECT 1 FROM ranks r WHERE r.id=q.id AND r.n>0)
        GROUP BY q.id
        HAVING count(*)>1
        ORDER BY q.id DESC
        LIMIT 4
        OFFSET 1;
        """
    let result = try a3556Format(source)
    #expect(result == expected)
    #expect(try a3556Format(result) == expected)
    #expect(try a3556Format("select 1 where a between case when b and c then 1 else 2 end and 3 and c") ==
        "SELECT 1\nWHERE a BETWEEN CASE WHEN b AND c THEN 1 ELSE 2 END AND 3\n  AND c")
}

@Test func a3556_preservesPostgresEscapesQuotedNamesDollarBodiesCommentsAndOperators() throws {
    let protected = #"q.from, q /*a*/ . where, "a""select", E'it\'s and from', 'where''or', $x$select /* where */; $y$ $x$, $$a and b$$, $23, 1.2e-7, 0x5F, doc->>'order'::text"#
    let text = "select \(protected) from café /*outer /*where*/ end*/ where name='🌱'\n'and' -- or\r\nand path @> $2;"
    let result = try a3556Format(text)
    #expect(result.utf8.elementsEqual("SELECT \(protected)\nFROM café /*outer /*where*/ end*/ \nWHERE name='🌱'\n'and' -- or\r\n  AND path @> $2;".utf8))
    #expect(try a3556Format(result) == result)
    let crlf = "select 1\r\nfrom t where t.a=1 or t.a=2"
    #expect(try a3556Format(crlf) == "SELECT 1\r\nFROM t\r\nWHERE t.a=1\r\n  OR t.a=2")
}

@Test func a3556_preservesSQLiteQuotedNamesUnicodeAndParameters() throws {
    let protected = "[select], \u{60}a\u{60}\u{60}from\u{60}, :order, @where, ?12, $and, $name::key(suffix), t.order, 'Cafe\u{301}'"
    let text = "select \(protected) from [group by] where [or] >= 1.0e+4 and t.a <> :limit"
    let result = try a3556Format(text, kind: .sqlite)
    #expect(result.utf8.elementsEqual("SELECT \(protected)\nFROM [group by]\nWHERE [or] >= 1.0e+4\n  AND t.a <> :limit".utf8))
    #expect(try a3556Format(result, kind: .sqlite) == result)
}

@Test func a3556_incompleteUnsafeOrUnboundedInputIsRejectedWithoutAReplacement() throws {
    for input in [
        "", "   ", "select", "select * from", "select 1 where x between 4", "select 'oops", "select \"name",
        "select E'unclosed\\'", "select /* broken", "select $body$ end", "select (1", "select 1)", "select case when a",
        "select 1; select 2", "copy x from stdin", "select \u{0}", "select " + String(repeating: "x", count: Limits.dataSqlMaxBytes),
    ] {
        #expect(throws: DataSQLFormatter.Failure.self) { try a3556Format(input) }
    }
    let inside = "select 1 from t"
    for draft in ["select $$\n\n\(inside)\n\n$$", "/* \(inside) */", "select '\(inside)'", "-- \(inside)\n", "x\(inside)"] {
        let selection = (draft as NSString).range(of: inside)
        #expect(throws: DataSQLFormatter.Failure.boundary) {
            try DataSQLFormatter.format(draft, selection: selection, kind: .postgres)
        }
    }
    #expect(throws: DataSQLFormatter.Failure.incomplete) { try a3556Format("select [unfinished", kind: .sqlite) }
    #expect(throws: DataSQLFormatter.Failure.unsupported) { try a3556Format("select 1", kind: .unspecified) }
}

@MainActor
private func a3556Host(_ spy: DataRequests, draft: String, width: Int = 960) async throws -> (NSWindow, DataSQLEditor, NSTextView) {
    try await spy.openBrowser()
    spy.model.show(.console)
    spy.model.sql = draft
    let root = NSHostingView(rootView: DataConsoleView(model: spy.model))
    let window = host(root, size: NSSize(width: width, height: 560))
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    if #available(macOS 15, *) { text.writingToolsBehavior = .none }
    var parent = text.superview
    while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
    let editor = try #require(parent as? DataSQLEditor)
    try #require(window.makeFirstResponder(text))
    return (window, editor, text)
}

@MainActor
private func a3556Read(_ window: NSWindow, _ body: ([String: AnyObject]) throws -> Void) throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    let root = try #require(window.contentView)
    root.layoutSubtreeIfNeeded()
    var nodes: [String: AnyObject] = [:]
    var pending: [AnyObject] = [root]
    while let item = pending.popLast() {
        if let id = item.accessibilityIdentifier?() { nodes[id] = item }
        if let label = item.accessibilityLabel?() { nodes[label] = item }
        pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    try body(nodes)
}

@MainActor @Test func a3556_buttonFormatsTheLiveSelectionInOneUndoWithoutRunningOrReplacingHistory() async throws {
    for width in [420, 1160] {
        let spy = DataRequests()
        let model = spy.model
        model.history.record("SELECT 8", host: model.hostID, connection: DataSample.local.connectionID)
        let before = "select '🇨🇦';\n\n"
        let current = "select name from teams where a and b;"
        let after = "\n\nselect '🛶';"
        let draft = before + current + after
        let formatted = "SELECT name\nFROM teams\nWHERE a\n  AND b;"
        let (window, _, text) = try await a3556Host(spy, draft: draft, width: width)
        defer { window.close() }
        text.setSelectedRange((draft as NSString).range(of: current))
        try a3556Read(window) { nodes in
            try #require(nodes["History"]?.accessibilityPerformPress?() == true)
        }
        try a3556Read(window) { nodes in
            let action = try #require(nodes["data.console.format"])
            let frame = try #require(action.accessibilityFrame?())
            #expect(window.frame.contains(frame))
            try #require(action.accessibilityPerformPress?() == true)
        }
        #expect(model.sql == before + formatted + after && text.string == model.sql)
        #expect(text.selectedRange() == (model.sql as NSString).range(of: formatted))
        #expect(spy.bodies.isEmpty && model.console == nil && model.statements == ["SELECT 8"])
        try a3556Read(window) { nodes in
            #expect(nodes["History"]?.isAccessibilitySelected?() == true)
        }
        let root = try #require(window.contentView)
        Attachment.record(try Snapshotter.png(of: root, size: root.frame.size, scale: 1), named: "a3556-\(width).png")
        let undo = try #require(text.undoManager)
        try #require(undo.canUndo)
        undo.undo()
        #expect(text.string == draft && model.sql == draft && spy.bodies.isEmpty)
    }
}

@MainActor @Test func a3556_shortcutRequiresEditorFocusAndOnlyChangesTheCurrentStatement() async throws {
    let spy = DataRequests()
    let draft = "select 1;\n\nselect 2 from t;\n\nselect 3;"
    let (window, _, text) = try await a3556Host(spy, draft: draft)
    defer { window.close() }
    let event = try #require(keyEvent("F", [.shift, .option]))
    try #require(window.makeFirstResponder(nil))
    _ = window.performKeyEquivalent(with: event)
    #expect(spy.model.sql == draft)
    try #require(window.makeFirstResponder(text))
    let current = (draft as NSString).range(of: "select 2 from t;")
    text.setSelectedRange(NSRange(location: current.location, length: 0))
    try #require(window.performKeyEquivalent(with: event))
    #expect(spy.model.sql == "select 1;\n\nSELECT 2\nFROM t;\n\nselect 3;")
    #expect(text.selectedRange() == NSRange(location: NSMaxRange(current), length: 0))
    try #require(window.performKeyEquivalent(with: event))
    #expect(spy.bodies.isEmpty && spy.model.statements.isEmpty)
}

@MainActor @Test func a3556_invalidDraftHasReadableFeedbackAndAnActiveQueryOrStaleEditorCannotEdit() async throws {
    let spy = DataRequests()
    let draft = "select 'open"
    let (window, editor, text) = try await a3556Host(spy, draft: draft)
    defer { window.close() }
    editor.format()
    #expect(text.string == draft && spy.bodies.isEmpty)
    try a3556Read(window) { nodes in
        #expect(nodes["data.console.format.message"] != nil)
    }
    let valid = "select 1 from t"
    text.insertText(valid, replacementRange: NSRange(location: 0, length: draft.utf16.count))
    let model = spy.model
    editor.submit()
    try #require(model.busy)
    editor.format()
    #expect(text.string == valid)
    try await spy.settled()
    try #require(spy.bodies.count == 1)
    model.workspaceID = "elsewhere"
    editor.format()
    #expect(text.string == valid && model.sql == valid)
    model.show(.rows)
    editor.format()
    #expect(spy.bodies.count == 1 && model.sql == valid)
}

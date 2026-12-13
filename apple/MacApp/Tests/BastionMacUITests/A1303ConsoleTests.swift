import AppKit
import BastionKit
@testable import BastionMacUI
import SwiftUI
import Testing

@Test func a1303_statementUsesTheWholeBlockAndTheExactSelection() throws {
    let second = "  SELECT 'é';\r\n  SELECT '🐈';"
    let text = "SELECT 1;\r\n \t\r\n" + second + "\r\n\r\nSELECT 3;"
    let document = text as NSString
    let at = document.range(of: "🐈").location
    let block = try #require(DataStatement(text, selection: NSRange(location: at, length: 0)))
    #expect(block.sql == second)
    let selected = document.range(of: " SELECT '🐈';")
    #expect(DataStatement(text, selection: selected)?.sql == document.substring(with: selected))
    #expect(DataStatement(text, selection: NSRange(location: document.length, length: 0))?.sql == "SELECT 3;")
    let blank = document.range(of: " \t")
    #expect(DataStatement(text, selection: NSRange(location: blank.location, length: 0)) == nil)
    #expect(DataStatement(text, selection: blank) == nil)
    #expect(DataStatement(text, selection: NSRange(location: NSNotFound, length: 0)) == nil)
}

@MainActor @Test func a1303_commandReturnRunsOnlyTheBlockUnderTheCursorAndRunUsesSelection() throws {
    _ = NSApplication.shared
    let editor = DataSQLEditor()
    let window = host(editor, size: NSSize(width: 720, height: 360))
    defer { window.close() }
    var sent: [String] = []
    editor.onRun = { sent.append($0.sql) }
    let text = try #require(find(editor, CodeViewID.text) as? NSTextView)
    let second = "SELECT id\nFROM fights;"
    editor.code.text = "SELECT 1;\n\n" + second + "\n\nSELECT 3;"
    #expect(editor.code.language == .sql)
    let source = editor.code.text as NSString
    text.setSelectedRange(NSRange(location: source.range(of: "fights").location, length: 0))
    #expect(editor.code.takeKeyboard())
    #expect(sent.isEmpty)
    let command = try #require(keyEvent("\r", .command, code: returnKeyCode))
    #expect(window.performKeyEquivalent(with: command))
    #expect(sent == [second])
    text.setSelectedRange(source.range(of: "SELECT id"))
    editor.submit()
    #expect(sent == [second, "SELECT id"])
    text.setSelectedRange(source.range(of: "\n\n"))
    editor.submit()
    #expect(sent.count == 2)
    let recalled = "SELECT 4;\n\nSELECT 5;"
    editor.recall(recalled)
    #expect(sent.count == 2)
    #expect(editor.code.text == (source as String) + "\n\n" + recalled)
    editor.submit()
    #expect(sent.last == recalled)
}

@MainActor @Test func a1303_errorPositionMapsFromTheSentSelectionToTheUnicodeEditor() throws {
    _ = NSApplication.shared
    let sql = "SELECT '🌏e\u{301}', missing FROM t"
    let full = "SELECT '🌍';\n\n  " + sql + ";"
    let range = (full as NSString).range(of: sql)
    let statement = try #require(DataStatement(full, selection: range))
    let position = UInt32("SELECT '🌏e\u{301}', ".unicodeScalars.count + 1)
    let mark = try #require(statement.errorRange(position, in: full))
    #expect(mark == (full as NSString).range(of: "missing"))
    #expect(statement.errorRange(0, in: full) == nil)
    #expect(statement.errorRange(.max, in: full) == nil)
    #expect(statement.errorRange(position, in: full + " ") == nil)
    #expect(statement.errorRange(UInt32(sql.unicodeScalars.count + 1), in: full)?.location == NSMaxRange(range) - 1)

    let editor = DataSQLEditor()
    editor.code.text = full
    let text = try #require(find(editor, CodeViewID.text) as? NSTextView)
    let layout = try #require(text.layoutManager)
    editor.mark(mark)
    let color = layout.temporaryAttribute(.underlineColor, atCharacterIndex: mark.location, effectiveRange: nil) as? NSColor
    #expect(color == Theme.Color.del)
    #expect(layout.temporaryAttribute(.underlineColor, atCharacterIndex: mark.location - 1, effectiveRange: nil) == nil)
    editor.mark(nil)
    #expect(layout.temporaryAttribute(.underlineColor, atCharacterIndex: mark.location, effectiveRange: nil) == nil)
}

@MainActor @Test func a1303_consoleReportsTruncationOnlyWhenMoreIsSet() {
    var result = DataSample.result
    let complete = DataConsoleView.summary(result)
    #expect(complete.contains(result.tag))
    #expect(complete.contains("\(result.elapsedMs) ms"))
    #expect(!complete.contains("First"))
    result.more = true
    #expect(DataConsoleView.summary(result).contains("First 1,000 rows"))
}

@MainActor @Test func a1303_hostedConsoleRunsOnCommandAndMarksOnlyTheSubmittedText() async throws {
    _ = NSApplication.shared
    let history = DataHistory(url: nil)
    var sent: [String] = []
    let model = DataModel(hostID: "mac", hostName: "This Mac", workspaceID: "fitfight", history: history) { body in
        if case .runDataQuery(let request) = body { sent.append(request.sql) }
        return try DataSample.answer(body)
    }
    model.connections = [DataSample.local]
    model.selectedID = DataSample.local.connectionID
    model.browsing = true
    model.page = .console
    let root = NSHostingView(rootView: DataConsoleView(model: model))
    let window = host(root, size: NSSize(width: 940, height: 640))
    defer { window.close() }
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    #expect(window.makeFirstResponder(text))
    let document = "SELECT 1;\n\n" + DataSample.invalidQuery + "\n\nSELECT 3;"
    text.insertText(document, replacementRange: NSRange(location: 0, length: 0))
    #expect(model.sql == document)
    let position = (document as NSString).range(of: "fight_member").location
    text.setSelectedRange(NSRange(location: position, length: 0))
    #expect(sent.isEmpty)
    let event = try #require(keyEvent("\r", .command, code: returnKeyCode))
    try #require(window.performKeyEquivalent(with: event))
    #expect(history.statements(host: model.hostID, connection: model.selectedID) == [DataSample.invalidQuery])
    let layout = try #require(text.layoutManager)
    try await waitUntil("SQL error underline", seconds: 2) {
        root.layoutSubtreeIfNeeded()
        return layout.temporaryAttribute(.underlineColor, atCharacterIndex: position, effectiveRange: nil) != nil
    }
    #expect(sent == [DataSample.invalidQuery])
    #expect(model.console?.error.code == "42P01")
    model.sql = DataSample.query
    try await waitUntil("changed query in the editor", seconds: 2) {
        root.layoutSubtreeIfNeeded()
        return text.string == DataSample.query
    }
    #expect(layout.temporaryAttribute(.underlineColor, atCharacterIndex: position, effectiveRange: nil) == nil)
    #expect(sent == [DataSample.invalidQuery])
}

@MainActor @Test func a1303_structureEnumLinksResolveQuotedNamesAndDeclaredLabelOrder() {
    var schema = DataSample.schema
    var extra = BNDataNamespace()
    extra.name = "other space"
    extra.enums = [.with { $0.name = "fight_status"; $0.labels = ["new", "archived"] }]
    schema.namespaces.append(extra)
    let labels = DataStructureView.enumLabels(in: schema, namespace: "public")
    #expect(labels["fight_status"] == ["draft", "active", "finished", "cancelled"])
    #expect(labels["public.fight_status"] == labels["fight_status"])
    #expect(labels["\"other space\".\"fight_status\""] == ["new", "archived"])
    #expect(labels["uuid"] == nil)
}

@MainActor @Test func a1303_structureOmitsEmptyPartsButCountsThemInTheOutline() {
    let sample = DataSample.fightStructure
    #expect(DataStructureSection.keys.count(sample) == 4)
    #expect(DataStructureSection.visible(in: sample) == [.columns, .keys, .indexes, .checks, .triggers, .policies, .size])
    var view = BNDataStructure()
    view.object.kind = .view
    view.object.columns = [.with { $0.name = "id" }]
    view.definition = "SELECT id FROM profiles"
    #expect(DataStructureSection.visible(in: view) == [.columns, .definition])
    #expect(DataStructureSection.indexes.count(view) == 0)
    #expect(DataStructureSection.size.count(view) == 0)
    #expect(DataStructureSection.policies.count(view) == 0)
}

@MainActor @Test func a1303_historyKeepsRepeatedRunsAndCapsEachHostAndConnectionSeparately() {
    let history = DataHistory(url: nil)
    history.record("SELECT 1", host: "first", connection: "other")
    history.record("SELECT 2", host: "second", connection: "main")
    for number in 0...Limits.dataHistoryMax {
        history.record("SELECT \(number)", host: "first", connection: "main")
    }
    let newest = "SELECT \(Limits.dataHistoryMax)"
    history.record(newest, host: "first", connection: "main")
    let recent = history.statements(host: "first", connection: "main")
    #expect(recent.count == Limits.dataHistoryMax)
    #expect(Array(recent.prefix(2)) == [newest, newest])
    #expect(recent.last == "SELECT 2")
    #expect(history.statements(host: "first", connection: "other") == ["SELECT 1"])
    #expect(history.statements(host: "second", connection: "main") == ["SELECT 2"])
}

@MainActor @Test func a1303_historyRestartsFromOnePrivateFileAndRecoversFromCorruption() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let url = folder.appendingPathComponent("history.json")
    var log: [String] = []
    let history = DataHistory(url: url) { log.append($0) }
    #expect(log.isEmpty)
    history.record("SELECT 1", host: "mac", connection: "first")
    history.record("SELECT 2", host: "mac", connection: "first")
    history.record("SELECT 3", host: "mac", connection: "second")
    #expect(log.isEmpty)
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    #expect(files == [url.lastPathComponent])
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    #expect(attributes[.posixPermissions] as? Int == 0o600)
    let restarted = DataHistory(url: url) { log.append($0) }
    #expect(restarted.statements(host: "mac", connection: "first") == ["SELECT 2", "SELECT 1"])
    #expect(restarted.statements(host: "mac", connection: "second") == ["SELECT 3"])
    #expect(log.isEmpty)
    try PrivateFile.write(Data("SELECT malformed".utf8), to: url)
    let broken = DataHistory(url: url) { log.append($0) }
    #expect(broken.statements(host: "mac", connection: "first").isEmpty)
    #expect(log.count == 1)
    #expect(log.first?.contains("read") == true)
    #expect(log.first?.contains("malformed") == false)
    try FileManager.default.removeItem(at: folder)
}

@MainActor @Test func a1303_historyWriteFailureKeepsTheInMemoryCopyAndDoesNotLogSQL() throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data().write(to: path)
    var log: [String] = []
    let history = DataHistory(url: path.appendingPathComponent("history.json")) { log.append($0) }
    history.record("SELECT 1", host: "mac", connection: "main")
    #expect(history.statements(host: "mac", connection: "main") == ["SELECT 1"])
    #expect(log.last?.contains("write") == true)
    #expect(log.allSatisfy { !$0.contains("SELECT") })
    try FileManager.default.removeItem(at: path)
}

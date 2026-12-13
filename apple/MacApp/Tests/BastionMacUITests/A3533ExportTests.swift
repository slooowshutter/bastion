import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private func a3533Result(_ columns: [String], _ rows: [[String?]]) -> BNDataResult {
    BNDataResult.with { result in
        result.columns = columns.map { name in .with { $0.name = name } }
        result.rows = rows.map { fields in
            .with { row in
                row.cells = fields.map { value in .with { $0.isNull = value == nil; $0.text = value ?? "" } }
            }
        }
    }
}

private struct A3533Table: Decodable {
    let columns: [String]
    let rows: [[String?]]

    static func decode(_ text: String) throws -> Self {
        try JSONDecoder().decode(Self.self, from: Data(text.utf8))
    }
}

@Test func a3533_jsonKeepsUnicodeDuplicateColumnsNullAndEmpty() throws {
    let names = ["値", "値", "id, \"🙂\"", ""]
    let fields = [["a\r\nb", nil, "", "🪸"]]
    let result = a3533Result(names, fields)
    let table = try A3533Table.decode(DataExport(result, as: .json).text)
    #expect(table.columns == names && table.rows == fields)
    let empty = a3533Result(names, [])
    let emptyTable = try A3533Table.decode(DataExport(empty, as: .json).text)
    #expect(emptyTable.columns == names && emptyTable.rows.isEmpty)
    #expect(try DataExport(empty, as: .csv).text == "\"値\",\"値\",\"id, \"\"🙂\"\"\",\"\"")
    #expect(throws: DataExport.Failure.self) { try DataExport(a3533Result([], []), as: .json) }
    #expect(throws: DataExport.Failure.self) { try DataExport(a3533Result(["id"], [["a", "hidden"]]), as: .csv) }
}

@Test func a3533_csvQuotesDelimitersAndNeutralizesSpreadsheetInstructionsInEveryField() throws {
    let fields = ["=x", " \t+1", "\r\n-2", "@a", "\u{feff}=1", "＝2", "\u{200b}@a"]
    let encoded = try DataExport(a3533Result(fields, [fields]), as: .csv)
    let row = fields.map { "\"'" + $0 + "\"" }.joined(separator: ",")
    #expect(encoded.text == row + "\r\n" + row)
    let other = try DataExport(a3533Result(["a,b", "c\"d"], [["a,b\nc\rd", "🙂\""]]), as: .csv)
    #expect(other.text == "\"a,b\",\"c\"\"d\"\r\n\"a,b\nc\rd\",\"🙂\"\"\"")
}

@Test func a3533_markdownEscapesHeadersPipesMarkupAndLines() throws {
    let result = a3533Result(["a|b", "<tag>"], [["A\\|B\r\n![x](photo)", nil]])
    let table = try DataExport(result, as: .markdown)
    #expect(table.text == "| a\\|b | &lt;tag&gt; |\n| --- | --- |\n| A\\\\\\|B \\!\\[x\\]\\(photo\\) | NULL |")
}

@Test func a3533_onlyShownValuesWithoutFilesCredentialsOrMetadata() throws {
    let columns = ["body", "bytes", "unnamed", "encoded", "avatar", "photo", "password", "apiKey", "nil", "url"]
    var result = a3533Result(columns, [[
        "shown", "hidden", "\\x0102", "x'0123'", "data:image/png;base64,hidden", "iVBORw0KGgohidden",
        "hidden", "hidden", nil, "https://example.test/?token=hidden",
    ]])
    result.columns[1].type = "BLOB"
    result.rows[0].cells[0].cut = true
    result.rows[0].cells[8].text = "hidden"
    result.notice = "hidden"
    result.tag = "hidden"
    for format in DataExport.Format.allCases {
        let payload = try DataExport(result, as: format)
        #expect(payload.shortened && payload.omitted)
        #expect(!payload.text.contains("hidden") && !payload.text.contains("0102") && !payload.text.contains("0123"))
        #expect(payload.text.contains("shown…"))
    }
    var failed = result
    failed.error.message = "hidden"
    #expect(throws: DataExport.Failure.self) { try DataExport(failed, as: .markdown) }
}

@MainActor
private func a3533Host(_ model: DataModel, width: Int = 490) throws -> (NSWindow, DataExportButton) {
    let root = NSHostingView(rootView: DataBrowserView(model: model))
    let size = NSSize(width: width, height: 610)
    let window = host(root, size: size)
    if #available(macOS 15, *), let editor = find(root, CodeViewID.text) as? NSTextView {
        editor.writingToolsBehavior = .none
    }
    let button = try #require(find(root, "data.export") as? DataExportButton)
    try #require(button.window === window && !button.isHiddenOrHasHiddenAncestor && button.frame.width > 0)
    return (window, button)
}

@MainActor
private func a3533Choose(_ format: DataExport.Format, in button: DataExportButton) throws {
    let menu = try #require(button.menu)
    let index = try #require(menu.items.firstIndex { $0.title == format.rawValue })
    try #require(menu.items[index].isEnabled)
    menu.performActionForItem(at: index)
}

@MainActor @Test func a3533_rowsExportAllShownIgnoreSelectionAndNeverFetchExpandedOrFurtherRows() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    model.selectCell(row: 1, column: 4)
    model.showAll()
    try await spy.settled()
    let expanded = try #require(model.cell?.text)
    let result = try #require(model.rows)
    try #require(result.more && result.rows[1].cells[4].cut && model.cell?.cut == false)
    spy.bodies.removeAll()
    let (window, button) = try a3533Host(model)
    defer { window.close() }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
    defer { do { try FileManager.default.removeItem(at: file) } catch { Issue.record("Export cleanup failed.") } }
    try Data("previous".utf8).write(to: file)
    #expect(button.itemTitles.contains("\(result.rows.count.formatted()) rows shown"))
    #expect(button.itemTitles.contains("Shortened cells end in …"))
    let root = try #require(window.contentView)
    Attachment.record(try Snapshotter.png(of: root, size: root.bounds.size, scale: 1), named: "a3533-rows.png")
    button.chooseFile = { [weak window] format, owner, finish in
        #expect(format == .json && owner === window)
        finish(file)
    }
    try a3533Choose(.json, in: button)
    try await spy.wait { !button.pending }
    let saved = try String(contentsOf: file, encoding: .utf8)
    let table = try A3533Table.decode(saved)
    try #require(table.rows.count == result.rows.count && table.columns == result.columns.map(\.name))
    #expect(table.rows[1][4] == result.rows[1].cells[4].text + "…")
    #expect(!saved.contains(expanded) && !saved.contains(DataSample.local.address))
    #expect(model.selectedRows == [1] && spy.bodies.isEmpty)
}

@MainActor @Test func a3533_consoleMenuWritesOnlyToPrivateBoardAndReportsFailure() async throws {
    let spy = DataRequests()
    DataSample.show("console", on: spy.model)
    spy.model.console = a3533Result(["label"], [["café"]])
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let count = board.changeCount
    let (window, button) = try a3533Host(spy.model)
    defer { window.close() }
    let root = try #require(window.contentView)
    Attachment.record(try Snapshotter.png(of: root, size: root.bounds.size, scale: 1), named: "a3533-console.png")
    #expect(button.itemTitles.contains("1 row shown") && board.changeCount == count)
    button.copyText = { DataDefinition.copy($0, to: board) }
    try a3533Choose(.markdown, in: button)
    try await spy.wait { !button.pending }
    #expect(board.string(forType: .string) == "| label |\n| --- |\n| café |")
    #expect(button.accessibilityHelp() == "Copied as Markdown.")
    let copied = board.changeCount
    button.copyText = { _ in false }
    try a3533Choose(.markdown, in: button)
    try await spy.wait { !button.pending }
    #expect(button.accessibilityHelp() == "Couldn’t write the table to the clipboard.")
    #expect(board.changeCount == copied && spy.bodies.isEmpty)
}

@MainActor @Test func a3533_cancelAndStaleCallbacksNeverCreateTheFile() async throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
    let changes: [(DataModel) -> Void] = [
        { $0.workspaceID = "elsewhere" }, { $0.hostID = "other" },
        { $0.selectedID = DataSample.production.connectionID }, { $0.page = .structure },
        { $0.object = DataSample.fights }, { $0.sortColumn = "id" }, { $0.namespace = "other" },
        { $0.connections[0].tag = .production }, { $0.rows?.rows.removeAll() },
        { $0.filters = [.with { $0.column = "id" }] },
    ]
    for change in changes {
        let spy = DataRequests()
        DataSample.show("rows", on: spy.model)
        let (window, button) = try a3533Host(spy.model)
        defer { window.close() }
        var response: (@MainActor (URL?) -> Void)?
        button.chooseFile = { _, _, finish in response = finish }
        try a3533Choose(.csv, in: button)
        let cancel = try #require(response)
        cancel(nil)
        #expect(!button.pending && !FileManager.default.fileExists(atPath: file.path))
        try a3533Choose(.csv, in: button)
        let finish = try #require(response)
        change(spy.model)
        finish(file)
        try await spy.wait { !button.pending }
        #expect(!FileManager.default.fileExists(atPath: file.path) && spy.bodies.isEmpty)
    }
}

@MainActor @Test func a3533_staleConsoleQueryResultAndOwnerCannotWrite() async throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
    let changes: [(DataModel, NSWindow) -> Void] = [
        { model, _ in model.sql += " " },
        { model, _ in model.console = DataSample.result },
        { _, window in window.contentView = NSView() },
    ]
    for change in changes {
        let spy = DataRequests()
        DataSample.show("console", on: spy.model)
        let (window, button) = try a3533Host(spy.model)
        defer { window.close() }
        button.chooseFile = { _, owner, finish in
            change(spy.model, owner)
            finish(file)
        }
        try a3533Choose(.csv, in: button)
        try await spy.wait { !button.pending }
        #expect(!FileManager.default.fileExists(atPath: file.path) && spy.bodies.isEmpty)
    }
}

@MainActor @Test func a3533_fileFailureDoesNotExposeDestinationOrData() async throws {
    let spy = DataRequests()
    DataSample.show("console", on: spy.model)
    spy.model.console = a3533Result(["label"], [["do not disclose"]])
    let (window, button) = try a3533Host(spy.model, width: 900)
    defer { window.close() }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let missing = folder.appendingPathComponent("private-name.csv")
    button.chooseFile = { _, _, finish in finish(missing) }
    try a3533Choose(.csv, in: button)
    try await spy.wait { !button.pending }
    let message = try #require(button.accessibilityHelp())
    #expect(message.contains("Couldn’t save") && !message.contains(folder.path))
    #expect(!message.contains("private-name") && !message.contains("disclose"))
    #expect(spy.bodies.isEmpty)
}

@MainActor @Test func a3533_hiddenWhileChoosingFileReleasesTheMenuForItsNextUse() async throws {
    let spy = DataRequests()
    DataSample.show("rows", on: spy.model)
    let (window, button) = try a3533Host(spy.model)
    defer { window.close() }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
    button.chooseFile = { [weak button] _, _, finish in
        button?.isHidden = true
        finish(file)
        button?.isHidden = false
    }
    try a3533Choose(.json, in: button)
    #expect(!button.pending && button.isEnabled)
    var opened = false
    button.chooseFile = { _, _, finish in
        opened = true
        finish(nil)
    }
    try a3533Choose(.csv, in: button)
    #expect(opened && !button.pending && button.isEnabled)
    #expect(!FileManager.default.fileExists(atPath: file.path) && spy.bodies.isEmpty)
}

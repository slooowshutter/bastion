import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor
private func openRows(_ values: [[String]], width: CGFloat, scale: CGFloat = 1) -> NSView {
    let rows = values.map { $0.map { $0.isEmpty ? [] : [InlineRun($0)] } }
    let layout = ChatMarkdownTable(header: rows.first ?? [], rows: Array(rows.dropFirst()), width: width, scale: scale)
    let grid = NSView(frame: NSRect(x: 0, y: 0, width: layout.width, height: layout.height))
    layout.addRows(to: grid)
    return grid
}

@MainActor @Test func a19_openRowsAlignsTheHeadersAndKeepsTheKeysDistinct() throws {
    let table = openRows([["Project", "Change", "Result"], ["app / mac", "Sort the sidebar", "Passed"]], width: 900)
    let pair = openRows([["Project", "Reason"], ["app / mobile", "Check on device"]], width: 900)
    #expect(table.bounds.width == 900 && pair.bounds.width == 900)
    #expect(table.subviews.count == 2)
    let header = try #require(table.subviews.first)
    let row = try #require(table.subviews.last)
    let fields = row.subviews.compactMap { $0 as? NSTextField }
    try #require(fields.count == 3 && header.subviews.count == 3)
    #expect(fields.map(\.stringValue) == ["app / mac", "Sort the sidebar", "Passed"])
    #expect(fields.map { $0.frame.minX } == header.subviews.map { $0.frame.minX })
    #expect(fields[0].frame.minX == 0 && fields[2].frame.maxX == table.bounds.width)
    #expect(fields[1].frame.minX == pair.subviews.last?.subviews.last?.frame.minX)
    #expect(fields[1].accessibilityLabel() == "Change")
    #expect(fields[1].accessibilityValue() == "Sort the sidebar")
    let title = try #require(header.subviews.first as? NSTextField)
    let headFont = try #require(title.attributedStringValue.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
    let keyFont = try #require(fields[0].attributedStringValue.attribute(.font, at: 6, effectiveRange: nil) as? NSFont)
    #expect(keyFont.pointSize > headFont.pointSize)
    #expect(keyFont == Theme.Font.ui(Theme.Chat.tableTextSize, .medium))
    #expect(row.frame.height >= Theme.Chat.tableLineHeight + 2 * Theme.Chat.tableCellPadding)
    #expect(row.frame.maxY == table.bounds.height)
}

@MainActor @Test func a19_openRowsReflowsLongCellsAtSplitWidthsAndLargerChatSizes() throws {
    let values = [
        ["Project", "Description", "Status"],
        ["Desktop", "Make long descriptions wrap when the chat shares its window with an editor.", "Under review"],
        ["Mobile", "", "Ready"],
    ]
    let wide = openRows(values, width: 1024)
    let split = openRows(values, width: 520)
    let large = openRows(values, width: 520, scale: 15.5 / Theme.Chat.textSize)
    #expect(split.bounds.width == 520 && large.bounds.width == 520)
    #expect(split.bounds.height > wide.bounds.height)
    #expect(large.bounds.height > split.bounds.height)
    for grid in [wide, split, large] {
        #expect(grid.subviews.last?.frame.maxY == grid.bounds.height)
        for row in grid.subviews {
            for case let field as NSTextField in row.subviews {
                let box = NSRect(x: 0, y: 0, width: field.bounds.width, height: .greatestFiniteMagnitude)
                let full = try #require(field.cell?.cellSize(forBounds: box))
                #expect(field.bounds.height >= full.height)
                #expect(row.bounds.contains(field.frame))
            }
        }
        let last = try #require(grid.subviews.last?.subviews.last as? NSTextField)
        #expect(last.stringValue == "Ready" && last.accessibilityLabel() == "Status")
    }
}

@MainActor @Test func a19_openRowsPreservesReadableColumnsWhenTheTableMustScroll() throws {
    let headers = (1...8).map { "Measurement \($0)" }
    let grid = openRows([headers, headers], width: 400)
    #expect(grid.bounds.width > 400)
    let last = try #require(grid.subviews.last?.subviews.last as? NSTextField)
    #expect(last.stringValue == headers.last)
    #expect(last.frame.maxX == grid.bounds.width)
}

@MainActor @Test func a19_openRowsKeepsExplicitLinesAndEmptyCells() throws {
    let grid = openRows([["Item", "Notes"], ["One", "First\nSecond"], ["Two", ""]], width: 800)
    try #require(grid.subviews.count == 3)
    let line = try #require(grid.subviews[1].subviews.last as? NSTextField)
    #expect(line.frame.height >= 2 * Theme.Chat.tableLineHeight)
    #expect(grid.subviews[1].frame.height > grid.subviews[2].frame.height)
    #expect(grid.subviews[2].subviews.count == 2)
}

@MainActor @Test func a19_openRowsResizesInTheChatAndScrollsOnlyWideTables() throws {
    let list = ChatListView()
    let window = host(list, size: NSSize(width: 1080, height: 600))
    defer { window.close() }
    func table(_ id: String, _ header: [String], _ values: [String]) -> ChatRow {
        let block = ChatTextBlock.table(header: header.map { [InlineRun($0)] }, rows: [values.map { [InlineRun($0)] }])
        return .text(TextRow(id: id, gapAbove: .none, block: block, isStreaming: false))
    }
    let tableView = list.tableView
    let headings = (1...8).map { "Measurement \($0)" }
    let summary = "A description that needs several lines when the chat shares its window with an editor."
    list.setRows([
        table("notes", ["Project", "Description"], ["Mac", summary]),
        table("results", headings, headings),
    ], hasOlder: false)
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    let wide = tableView.rect(ofRow: 0).height
    list.frame.size.width = 480
    list.layoutSubtreeIfNeeded()
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    #expect(tableView.rect(ofRow: 0).height > wide)
    let notes = try #require(tableView.view(atColumn: 0, row: 0, makeIfNecessary: true))
    let results = try #require(tableView.view(atColumn: 0, row: 1, makeIfNecessary: true))
    #expect(shownText(notes).contains(summary))
    #expect(!notes.subviews.contains { $0 is NSScrollView })
    let scroll = try #require(results.subviews.first { $0 is NSScrollView } as? NSScrollView)
    let document = try #require(scroll.documentView)
    #expect(document.bounds.width > scroll.bounds.width)
    scroll.contentView.scroll(to: NSPoint(x: document.bounds.width, y: 0))
    #expect(scroll.contentView.bounds.minX > 0)
    #expect(strays(notes).isEmpty)
}

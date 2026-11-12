import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A19: the width, the stream, the code block and its
// "Copy". The rules are in the doc comments of `Chat/ChatListView.swift`.

private typealias Look = Theme.Chat

/// A list in a window that is never shown, with its rows in the table.
@MainActor
private final class Bench {
    let list = ChatListView()
    let seen = Seen<ChatListAction>()
    var rows: [ChatRow] = []
    private var window: NSWindow?

    init(_ rows: [ChatRow], size: NSSize = Theme.Metric.referenceSize) {
        list.host = homeMac
        list.onAction = { [seen] in seen.actions.append($0) }
        window = host(list, size: size)
        self.rows = rows
        if !rows.isEmpty {
            list.setRows(rows, hasOlder: false)
            settle()
        }
    }

    func set(_ rows: [ChatRow]) {
        self.rows = rows
        list.setRows(rows, hasOlder: false)
        settle()
    }

    func resize(_ size: NSSize) {
        list.frame = NSRect(origin: .zero, size: size)
        list.layoutSubtreeIfNeeded()
        settle()
    }

    func settle() {
        list.applyPending()
        list.layoutSubtreeIfNeeded()
    }

    func cell(_ id: String) -> NSView? {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return nil }
        return list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true)
    }

    func height(_ id: String) -> CGFloat {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return -1 }
        return list.tableView.rect(ofRow: index).height
    }
}

@MainActor
private func textRow(_ id: String, _ block: ChatTextBlock, gap: ChatGap = .block) -> ChatRow {
    .text(TextRow(id: id, gapAbove: gap, block: block, isStreaming: false))
}

/// The text views under `root`.
@MainActor
private func textViews(_ root: NSView?) -> [NSTextView] {
    guard let root else { return [] }
    if let view = root as? NSTextView { return [view] }
    return root.subviews.flatMap { textViews($0) }
}

/// The scroll views under `root`.
@MainActor
private func scrollViews(_ root: NSView?) -> [NSScrollView] {
    guard let root else { return [] }
    var out: [NSScrollView] = []
    if let view = root as? NSScrollView { out.append(view) }
    for child in root.subviews { out.append(contentsOf: scrollViews(child)) }
    return out
}

@MainActor @Test func a19_aWidthChangeMeasuresTheRowsAgain() throws {
    let long = InlineRun(String(repeating: "A sentence that has to wrap in a narrow column. ", count: 16))
    let rows: [ChatRow] = [textRow("p#0", .paragraph([long]), gap: .none)]
    let bench = Bench(rows, size: NSSize(width: 680, height: 400))
    let wide = bench.height("p#0")
    bench.resize(NSSize(width: 400, height: 400))
    let narrow = bench.height("p#0")
    #expect(narrow > wide + Look.textLineHeight, "a long paragraph is taller at 400 than at 680 points")
}

@MainActor @Test func a19_theSameRowsTwiceReloadNoRow() throws {
    let rows = chatRows(ChatSamples.reference())
    let bench = Bench(rows)
    #expect(bench.list.lastChange.inserted.count == rows.count)
    bench.set(rows)
    #expect(bench.list.lastChange == ChatListChange(), "the same rows reload no row")
    bench.list.applyPending()
    #expect(bench.list.lastChange == ChatListChange())
}

@MainActor @Test func a19_aCodeBlockWiderThanTheColumnScrollsSideways() throws {
    let code = "let value = " + String(repeating: "0123456789", count: 40)
    let bench = Bench([textRow("code#0", .code(language: "swift", code: code), gap: .none)], size: NSSize(width: 680, height: 300))
    let cell = try #require(bench.cell("code#0"))
    #expect(abs(bench.height("code#0") - (Look.codeBlockHeadHeight + 1 + 2 * Look.codeBlockPaddingY + Look.codeBlockLineHeight + 2)) < 0.5, "a long line of code stays one line")
    let text = try #require(textViews(cell).first)
    let content = min(Look.columnWidth, 680) - 2 * Look.sidePadding
    #expect(text.string == code, "the code is not wrapped")
    #expect(text.frame.width > content - 2 * Look.codeBlockPaddingX, "the code is wider than the column")
    let scroll = try #require(scrollViews(cell).first { $0.documentView === text })
    #expect(scroll.hasHorizontalScroller && !scroll.hasVerticalScroller)
    #expect(text.isHorizontallyResizable, "the code scrolls sideways")
}

@MainActor @Test func a19_copyOfACodeBlockUsesThePasteboard() throws {
    let code = "npm test -- lib/scoring\nnpm run lint"
    let board = testPasteboard("a19extra")
    let bench = Bench([textRow("code#0", .code(language: "sh", code: code), gap: .none)], size: NSSize(width: 680, height: 300))
    bench.list.pasteboard = board
    let cell = try #require(bench.cell("code#0"))
    #expect(press(cell, ChatListID.copy("code#0")))
    #expect(board.string(forType: .string) == code)
    #expect(bench.seen.actions.isEmpty, "Copy sends no action")
}

/// The lead, after the merge (found by card A23): when the chat is taller
/// than the list, the end of the chat keeps the bottom inset under the last
/// row, so the last card does not touch the composer.
@MainActor @Test func a19_theEndKeepsTheBottomInsetWhenTheChatIsTaller() throws {
    let bench = Bench(chatRows(ChatSamples.reference()), size: NSSize(width: 1512, height: 600))
    bench.list.scrollToBottom()
    bench.settle()
    let table = bench.list.tableView
    let clip = try #require(table.enclosingScrollView?.contentView)
    #expect(table.frame.height > clip.bounds.height, "the chat is taller than the list")
    let lastRow = table.rect(ofRow: table.numberOfRows - 1)
    #expect(clip.bounds.maxY - lastRow.maxY >= Theme.Chat.bottomPadding - 1, "the bottom inset is under the last row")
    #expect(bench.list.isAtBottom)
}

/// The lead, after A23: the background of inline code that wrapped to a
/// second line is drawn on that line, not on the first one.
@MainActor @Test func a19_wrappedInlineCodeHasItsBackgroundOnItsOwnLine() throws {
    let words = String(repeating: "word ", count: 30)
    let block = ChatTextBlock.paragraph([InlineRun(words), InlineRun("theCode", style: .code)])
    let bench = Bench([textRow("t#0", block, gap: .none)], size: NSSize(width: 700, height: 400))
    let view = try #require(textViews(bench.cell("t#0")).compactMap { $0 as? ChatTextView }.first)
    let layout = try #require(view.layoutManager)
    let codeGlyph = layout.glyphIndexForCharacter(at: (words as NSString).length + 2)
    let codeLine = layout.lineFragmentRect(forGlyphAt: codeGlyph, effectiveRange: nil).offsetBy(dx: 0, dy: view.textContainerOrigin.y)
    #expect(codeLine.minY > 1, "the code wrapped to a later line")
    let boxes = view.inlineCodeBoxes()
    #expect(boxes.count == 1)
    #expect(boxes.allSatisfy { $0.midY > codeLine.minY && $0.midY < codeLine.maxY }, "the box is on the line of the code: \(boxes) in \(codeLine)")
}

import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func bug_aToolCommandOfSeveralLinesIsCountedLineByLine() throws {
    let call = ToolLine(
        id: "a", verb: "Ran", name: "the a step", isPath: false, status: .done, command: "a\nb", output: "x", outputCut: false, inputJSON: "")
    let row = ChatRow.tools(ToolsRow(id: "a", gapAbove: .block, lines: [call], title: "Ran the a step", failed: 0, running: false))
    let keys: Set<String> = ["a", "a#output"]
    let view = ChatBlockViews.makeView(for: row, width: 648, expanded: keys, host: nil) { _ in }
    view.layoutSubtreeIfNeeded()
    let output = try #require(find(view, ChatBlockID.toolOutput("a")) as? NSTextView)
    let height = Theme.Chat.toolHeadHeight + Theme.Chat.toolLinesTop + 2 * Theme.Chat.toolBoxPaddingY + Theme.Chat.toolLineHeight
        + 2 * Theme.Chat.outputSpace + 3 * Theme.Chat.outputLineHeight
    #expect(output.frame.height == 3 * Theme.Chat.outputLineHeight)
    #expect(ChatBlockViews.height(for: row, width: 648, expanded: keys) == height)
}

@MainActor @Test func bug_aToolCommandEndingInALineBreakColoursOnlyTheCommand() throws {
    for output in ["", "x"] {
        let call = ToolLine(
            id: "a", verb: "Ran", name: "the a step", isPath: false, status: .done, command: "ls\r\n", output: output, outputCut: false, inputJSON: "")
        let row = ChatRow.tools(ToolsRow(id: "a", gapAbove: .block, lines: [call], title: "Ran the a step", failed: 0, running: false))
        let view = ChatBlockViews.makeView(for: row, width: 648, expanded: ["a", "a#output"], host: nil) { _ in }
        view.layoutSubtreeIfNeeded()
        let text = try #require(find(view, ChatBlockID.toolOutput("a")) as? NSTextView)
        #expect(text.string == (output.isEmpty ? "$ ls" : "$ ls\nx"))
    }
}

import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A20 for what the acceptance tests of
// `A20BlockViewsTests.swift` do not reach.

private let width: CGFloat = 648
private typealias Look = Theme.Chat

@MainActor
private func make(_ row: ChatRow, _ expanded: Set<String> = []) -> NSView {
    let view = ChatBlockViews.makeView(for: row, width: width, expanded: expanded, host: nil) { _ in }
    view.layoutSubtreeIfNeeded()
    return view
}

private func toolLine(_ id: String, status: ToolLineStatus = .done, command: String = "", output: String = "", cut: Bool = false) -> ToolLine {
    ToolLine(id: id, verb: "Ran", name: "step \(id)", isPath: false, status: status, command: command, output: output, outputCut: cut, inputJSON: "")
}

private func group(_ lines: [ToolLine]) -> ChatRow {
    .tools(
        ToolsRow(
            id: lines[0].id, gapAbove: .block, lines: lines, title: "\(lines.count) tool calls",
            failed: lines.count { $0.status == .failed || $0.status == .declined }, running: lines.contains { $0.status == .running }))
}

private func approval(_ request: String, summary: ApprovalSummary) -> ChatRow {
    .approval(ApprovalRow(id: "approval-\(request)", gapAbove: .block, requestID: request, itemID: "x", summary: summary, isFirst: true))
}

/// The label that shows this text under `root`.
@MainActor
private func label(_ root: NSView, _ text: String) -> NSTextField? {
    if let field = root as? NSTextField, field.stringValue == text { return field }
    for child in root.subviews {
        if let hit = label(child, text) { return hit }
    }
    return nil
}

@MainActor @Test func a20_anOpenGroupIsTallerAndMatchesItsHeight() {
    let row = group([toolLine("a", command: "ls", output: "one\ntwo"), toolLine("b", output: "x")])
    let closed = ChatBlockViews.height(for: row, width: width, expanded: [])
    let expanded: Set<String> = [row.id]
    let open = ChatBlockViews.height(for: row, width: width, expanded: expanded)

    #expect(closed == Look.toolHeadHeight)
    // Card A921: the web's box of the lines, `toolBoxPaddingY` above and under them.
    #expect(open == Look.toolHeadHeight + Look.toolLinesTop + 2 * Look.toolBoxPaddingY + 2 * Look.toolLineHeight)
    #expect(open > closed)
    #expect(make(row, expanded).frame.height == open, "the view lays out at the height that height(for:) says")
    #expect(make(row).frame.height == closed)
}

@MainActor @Test func a20_aFailedCallShowsItsStatusInDel() throws {
    let view = make(group([toolLine("a", status: .failed)]))
    let field = try #require(label(view, "failed"))
    #expect(close(field.textColor, Theme.Color.del))

    let open = make(group([toolLine("a", status: .failed, output: "boom")]), ["a", "a#output"])
    let line = try #require(find(open, ChatBlockID.toolLine("a"))?.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "failed" })
    #expect(close(line.textColor, Theme.Color.del))
}

@MainActor @Test func a20_anOutputOf500LinesShows12AndShowAll() {
    let output = (1...500).map { "line \($0)" }.joined(separator: "\n")
    let row = group([toolLine("a", output: output)])
    let view = make(row, ["a", "a#output"])

    let preview = (1...Look.outputPreviewLines).map { "line \($0)" }.joined(separator: "\n")
    #expect(text(view, ChatBlockID.toolOutput("a")) == preview)
    #expect(text(view, ChatBlockID.showAll("a")) == "Show all 500 lines")
}

@MainActor @Test func a20_aNonBashApprovalShowsItsInputAndItsDetailOutsideTheBox() throws {
    let summary = ApprovalSummary(title: "Write a file", box: "src/a.ts", boxIsCommand: false, body: "export const a = 1;", detail: "Add the constant")
    let view = make(approval("w1", summary: summary))

    #expect(text(view, ChatBlockID.approvalBox("w1")) == "src/a.ts\n\nexport const a = 1;")
    let detail = try #require(find(view, ChatBlockID.approvalDetail("w1")) as? NSTextField)
    #expect(detail.stringValue == "Add the constant")
    let box = try #require(find(view, ChatBlockID.approvalBox("w1")) as? NSTextView)
    #expect(detail.superview !== box.superview, "the agent's words are outside the box")
}

@MainActor @Test func a20_aBodyOf100LinesIsWholeInTheBox() {
    let body = (1...100).map { "line \($0)" }.joined(separator: "\n")
    let summary = ApprovalSummary(title: "Write a file", box: "notes.txt", boxIsCommand: false, body: body)
    let view = make(approval("w2", summary: summary))
    #expect(text(view, ChatBlockID.approvalBox("w2")) == "notes.txt\n\n" + body)
}

@MainActor @Test func a20_aRedactedReasoningCannotOpen() {
    let row = ChatRow.reasoning(
        ReasoningRow(id: "r", gapAbove: .block, text: "", redacted: true, isStreaming: false, title: "Thought, hidden", preview: ""))
    let expanded: Set<String> = ["r"]
    #expect(ChatBlockViews.height(for: row, width: width, expanded: expanded) == Look.reasoningLineHeight)
    let view = make(row, expanded)
    #expect(find(view, ChatBlockID.reasoningToggle("r")) is NSControl)
    #expect(!press(view, ChatBlockID.reasoningToggle("r")))
    #expect(view.frame.height == Look.reasoningLineHeight)
}

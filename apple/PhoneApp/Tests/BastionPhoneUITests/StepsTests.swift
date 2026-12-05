import BastionKit
import Testing
@testable import BastionPhoneUI

// The steps of a chat (5 Dec 2026): thoughts and tool calls that follow each other make one pill.

private func steps_thought(_ id: String, streaming: Bool = false) -> ReasoningRow {
    ReasoningRow(
        id: id, gapAbove: .block, text: "Read the rank code.\nThen fix it.", redacted: false, isStreaming: streaming,
        title: streaming ? "Thinking" : "Thought", preview: "Read the rank code.")
}

private func steps_call(_ id: String, verb: String, name: String, status: ToolLineStatus = .done, command: String = "", input: String = "")
    -> ToolLine
{
    ToolLine(id: id, verb: verb, name: name, isPath: false, status: status, command: command, output: "ok", outputCut: false, inputJSON: input)
}

private func steps_tools(_ id: String, _ lines: [ToolLine], title: String) -> ToolsRow {
    ToolsRow(
        id: id, gapAbove: .block, lines: lines, title: title,
        failed: lines.filter { $0.status == .failed || $0.status == .declined }.count, running: lines.contains { $0.status == .running })
}

private func steps_text(_ id: String) -> ChatRow {
    .text(TextRow(id: id + "#0", gapAbove: .block, block: .paragraph([InlineRun("Done.")]), isStreaming: false))
}

@MainActor private func steps_blocks(_ rows: [ChatRow]) -> [PhoneChatEntry] {
    PhoneRoot.chatBlocks(rows, state: ChatState(), chatID: "chat", machine: .home, answers: [:], failed: [])
}

@MainActor @Test func steps_thoughtsAndToolsThatFollowEachOtherMakeOnePill() throws {
    let read = steps_call("r", verb: "Read", name: "src/rank.ts")
    let run = steps_call("x", verb: "Ran", name: "npm test", status: .failed, command: "npm test\n--run")
    let blocks = steps_blocks([
        .reasoning(steps_thought("t1")), .tools(steps_tools("g1", [read], title: "Read src/rank.ts")), .reasoning(steps_thought("t2")),
        .tools(steps_tools("g2", [run], title: "Ran npm test")), steps_text("answer"), .tools(steps_tools("g3", [read], title: "Read src/rank.ts")),
    ])
    #expect(blocks.map(\.id) == ["t1", "answer#0", "g3"], "a text ends a pill; the pill keeps the ID of its first row")
    guard case .tool(let title, let status, let steps) = blocks[0].block else {
        Issue.record("the first block is a pill of steps")
        return
    }
    #expect(title == "2 tools, 2 thoughts")
    #expect(status == "failed")
    #expect(steps.map(\.id) == ["t1", "r", "t2", "x"])
    #expect(steps.map(\.kind) == [.thought, .read, .thought, .run])
    #expect(steps[3].input == "npm test\n--run", "a run shows its whole command")
    #expect(steps[0].text == "Read the rank code.\nThen fix it.")
    #expect(blocks[2].block == .tool(title: "Read src/rank.ts", status: "done", steps: [PhoneStep(read)]), "one call keeps its own title")
}

@MainActor @Test func steps_aPillOfOneRowHasThatRowsTitle() {
    let thinking = steps_blocks([.reasoning(steps_thought("t", streaming: true))])
    #expect(thinking.first?.block == .tool(title: "Thinking", status: "running", steps: [PhoneStep(steps_thought("t", streaming: true))]))

    let three = (1...3).map { steps_call("c\($0)", verb: "Searched", name: "rank") }
    guard case .tool(let title, _, _) = steps_blocks([.tools(steps_tools("g", three, title: "3 tool calls"))]).first?.block else {
        Issue.record("a pill")
        return
    }
    #expect(title == "3 tools", "several calls are counted, as in a pill with thoughts")
    #expect(steps_blocks([.reasoning(steps_thought("a")), .reasoning(steps_thought("b"))]).first.map {
        if case .tool(let title, _, _) = $0.block { title } else { "" }
    } == "2 thoughts")
}

@Test func steps_aCallsKindAndInput() {
    #expect(["Ran", "Read", "Edited", "Searched", "Fetched", "Used", "Asked an agent"].map(PhoneStep.Kind.of(verb:))
        == [.run, .read, .edit, .search, .tool, .tool, .tool])
    let edit = PhoneStep(steps_call("e", verb: "Edited", name: "a.ts", input: #"{"old_string":"a","file_path":"/x/a.ts"}"#))
    #expect(edit.input == "{\n  \"file_path\" : \"/x/a.ts\",\n  \"old_string\" : \"a\"\n}", "printed again, keys sorted, slashes kept")
    #expect(PhoneStep.printed("{}") == "")
    #expect(PhoneStep.printed("not json") == "not json")
    #expect(PhoneStep.printed("[1]") == "[1]", "a JSON that is no object stays as it is")
}

@Test func steps_linesOfABlock() {
    #expect(PhoneStep.lines(of: "", chars: 40) == 1)
    #expect(PhoneStep.lines(of: "a\nb\n", chars: 40) == 3)
    #expect(PhoneStep.lines(of: String(repeating: "x", count: 81), chars: 40) == 3, "a long line wraps")
    #expect(PhoneStep.lineCount("a\nb") == 2)
    #expect(PhoneStepDetail(title: "Output", step: "Ran npm test", text: "a\nb").subtitle == "Ran npm test · 2 lines")
    #expect(PhoneStepDetail(title: "Thought", step: "", text: "a").subtitle == "1 line")
}

@Test func steps_theDrawerAsksTheIdeasListForAFilter() {
    let first = IdeasFilterRequest()
    let bookmarks = first.next(.x)
    #expect(bookmarks.filter == .x && bookmarks.count == 1)
    #expect(bookmarks.next(.all) != bookmarks.next(.x), "each ask is a change the list sees")
    #expect(bookmarks.next(.x) != bookmarks, "the same filter asked again is seen too")
}

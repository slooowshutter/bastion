import Foundation
import Testing

@testable import BastionKit

// Acceptance tests of card A18: the rows of a chat. The rules are in the doc
// comments of `Chat/ChatRows.swift`.

// MARK: - Events by hand

private let utc = TimeZone(identifier: "UTC") ?? .gmt
private let posix = Locale(identifier: "en_US_POSIX")

/// 12 Nov 2026, 2:15:00 PM in UTC.
private let quarterPastTwo: UInt64 = 1_794_492_900_000

private func rows(_ state: ChatState) -> [ChatRow] {
    ChatRows.make(state, timeZone: utc, locale: posix)
}

/// Makes a chat from events, as the app does. Each stored event gets the next number.
private struct Chat {
    var state = ChatState()
    var tsMs = quarterPastTwo
    var turn = "t1"

    init(_ sessionState: BNSessionState = .idle) {
        state.chat.chatID = "c1"
        state.chat.state = sessionState
    }

    mutating func stored(_ body: BNAgentEvent.OneOf_Body, item: String = "") {
        var event = BNAgentEvent()
        event.seq = state.lastSeq + 1
        event.tsMs = tsMs
        event.turnID = turn
        event.itemID = item
        event.rawRef.segment = 1
        event.body = body
        ChatStore.apply(&state, event)
    }

    mutating func transient(_ body: BNAgentEvent.OneOf_Body, item: String) {
        var event = BNAgentEvent()
        event.tsMs = tsMs
        event.turnID = turn
        event.itemID = item
        event.body = body
        ChatStore.apply(&state, event)
    }

    mutating func item(_ item: BNItem) {
        var body = BNItemCompleted()
        body.item = item
        stored(.itemCompleted(body), item: item.itemID)
    }

    mutating func user(_ promptID: String, _ text: String) {
        var block = BNPromptBlock()
        block.text = text
        var item = BNItem()
        item.itemID = "prompt-\(promptID)"
        item.kind = .userMessage
        item.blocks = [block]
        self.item(item)
    }

    mutating func text(_ id: String, _ text: String, model: String = "") {
        var item = BNItem()
        item.itemID = id
        item.kind = .assistantText
        item.text = text
        item.model = model
        self.item(item)
    }

    mutating func checkpoint(_ n: UInt32, _ kind: BNCheckpointKind, restored: Bool = false, savedAs: UInt32 = 0) {
        var body = BNCheckpointEvent()
        body.n = n
        body.kind = kind
        body.restored = restored
        body.savedAs = savedAs
        stored(.checkpoint(body))
    }

    mutating func notice(_ level: BNNoticeLevel, _ text: String) {
        var body = BNNotice()
        body.level = level
        body.text = text
        stored(.notice(body))
    }

    mutating func sessionState(_ value: BNSessionState) {
        var body = BNSessionStateChanged()
        body.state = value
        stored(.sessionState(body))
    }

    mutating func approval(_ requestID: String, item: String, tool: String, title: String = "", description: String = "", input: String = "") {
        var body = BNApprovalRequested()
        body.requestID = requestID
        body.toolName = tool
        body.title = title
        body.description_p = description
        body.inputJson = input
        stored(.approvalRequested(body), item: item)
    }

    mutating func resolve(_ requestID: String) {
        var body = BNApprovalResolved()
        body.requestID = requestID
        body.outcome = .allowOnce
        body.by = .user
        stored(.approvalResolved(body))
    }

    mutating func end(_ status: BNTurnStatus = .completed, durationMs: UInt64? = nil, message: String = "", usageModel: String = "") {
        if !usageModel.isEmpty {
            var amounts = BNModelUsage()
            amounts.model = usageModel
            amounts.output = 10
            var usage = BNUsageUpdated()
            usage.turn = [amounts]
            stored(.usageUpdated(usage))
        }
        var body = BNTurnCompleted()
        body.status = status
        body.errorMessage = message
        if let durationMs { body.durationMs = durationMs }
        stored(.turnCompleted(body))
    }
}

private func tool(_ id: String, _ name: String = "Bash", _ kind: BNToolKind = .execute, title: String = "", input: String = "", status: BNToolStatus = .completed, output: String = "") -> BNItem {
    var item = BNItem()
    item.itemID = id
    item.kind = .toolCall
    item.name = name
    item.toolKind = kind
    item.title = title
    item.inputJson = input
    item.status = status
    item.output = output
    return item
}

private func plain(_ text: String) -> [InlineRun] { [InlineRun(text)] }

/// The kind and the ID of each row, for a short comparison.
private func outline(_ rows: [ChatRow]) -> [String] {
    rows.map { row in
        switch row {
        case .user: "user \(row.id)"
        case .text: "text \(row.id)"
        case .reasoning: "reasoning \(row.id)"
        case .tools(let tools): "tools \(row.id) [\(tools.lines.map(\.id).joined(separator: " "))]"
        case .approval: "approval \(row.id)"
        case .turnEnd: "turnEnd \(row.id)"
        case .notice: "notice \(row.id)"
        case .restored: "restored \(row.id)"
        case .working: "working \(row.id)"
        }
    }
}

private func toolsRows(_ rows: [ChatRow]) -> [ToolsRow] {
    rows.compactMap { if case .tools(let tools) = $0 { tools } else { nil } }
}

private func userRows(_ rows: [ChatRow]) -> [UserRow] {
    rows.compactMap { if case .user(let user) = $0 { user } else { nil } }
}

// MARK: - The reference chat

@Test func a18_theReferenceChatGivesItsRows() throws {
    let all = rows(ChatSamples.reference())
    #expect(
        outline(all) == [
            "user prompt-p1",
            "reasoning r1",
            "tools tool-1 [tool-1 tool-2 tool-3 tool-4]",
            "text text-1#0",
            "text text-1#1",
            "text text-1#2",
            "text text-1#3",
            "tools tool-5 [tool-5]",
            "turnEnd turn-t1",
            "user prompt-p2",
            "text text-2#0",
            "approval approval-req-1",
        ])
    #expect(all.map(\.gapAbove) == [.none, .message, .block, .block, .paragraph, .listItem, .listItem, .block, .block, .message, .message, .block])
    try #require(all.count == 12)

    #expect(
        all[0]
            == .user(
                UserRow(
                    id: "prompt-p1", gapAbove: .none, time: "2:14 PM",
                    blocks: [.paragraph(plain("Two people with 9,000 steps both show #1 but the next person shows #2. It should be 1, 1, 3. And when two people tie, sort them the same way every time."))],
                    attachments: [], restorePoint: 1)))
    let thought = "The rank counts members with a total greater or equal. That puts a tie at the wrong place."
    #expect(all[1] == .reasoning(ReasoningRow(id: "r1", gapAbove: .message, text: thought, redacted: false, isStreaming: false, title: "Thought", preview: thought)))

    let group = try #require(toolsRows(all).first)
    #expect(group.title == "4 tool calls" && group.failed == 0 && !group.running && group.gapAbove == .block)
    #expect(group.lines.map(\.verb) == ["Read", "Searched", "Edited", "Ran"])
    #expect(group.lines.map(\.name) == ["score-fight.ts", "competitionRank", "score-fight.ts", "npx tsc --noEmit"])
    #expect(group.lines.map(\.isPath) == [true, false, true, false])
    #expect(group.lines.allSatisfy { $0.status == .done && !$0.outputCut })
    #expect(group.lines.map(\.command) == ["", "", "", "npx tsc --noEmit"])
    // The last event of each call has no input: the one that the call had stays.
    #expect(group.lines[0].inputJSON == #"{"file_path":"web/lib/scoring/score-fight.ts"}"#)
    #expect(group.lines[1].output.hasPrefix("web/lib/scoring/score-fight.ts:15\n") && group.lines[3].output.isEmpty)

    #expect(
        all[3]
            == .text(
                TextRow(
                    id: "text-1#0", gapAbove: .block,
                    block: .paragraph([
                        InlineRun("Fixed. "), InlineRun("competitionRank", style: .code), InlineRun(" in "), InlineRun("score-fight.ts:15", style: .code),
                        InlineRun(" now counts only the people above you, then adds one. Two people at 9,000 are both #1, and the next person is #3."),
                    ]), isStreaming: false)))
    #expect(
        all[4]
            == .text(TextRow(id: "text-1#1", gapAbove: .paragraph, block: .listItem(ordinal: nil, depth: 0, plain("Ties now sort by user id, so the order never jumps between refreshes.")), isStreaming: false)))
    #expect(
        all[5]
            == .text(
                TextRow(
                    id: "text-1#2", gapAbove: .listItem,
                    block: .listItem(
                        ordinal: nil, depth: 0,
                        [
                            InlineRun("Each row has a new "), InlineRun("tiedWith", style: .code), InlineRun(" count. The standings route sends it as "), InlineRun("tied", style: .code), InlineRun(" in "),
                            InlineRun("route.ts:19", style: .code), InlineRun("."),
                        ]), isStreaming: false)))
    #expect(
        all[6]
            == .text(
                TextRow(id: "text-1#3", gapAbove: .listItem, block: .listItem(ordinal: nil, depth: 0, [InlineRun("2 new tests in "), InlineRun("score-fight.test.ts:5", style: .code), InlineRun(".")]), isStreaming: false)))

    let tests = try #require(toolsRows(all).last)
    #expect(tests.id == "tool-5" && tests.title == "Run the scoring tests" && tests.lines.count == 1)
    #expect(tests.lines[0].command == "npm test -- lib/scoring" && tests.lines[0].output.contains("14 passed"))

    #expect(all[8] == .turnEnd(TurnEndRow(id: "turn-t1", gapAbove: .block, model: "Opus 5.5", time: "2:15 PM", duration: "48s", status: nil, isError: false)))
    #expect(
        all[9]
            == .user(
                UserRow(
                    id: "prompt-p2", gapAbove: .message, time: "2:21 PM", blocks: [.paragraph(plain("Nice. Start the dev server so I can check the fight page on my laptop."))], attachments: [],
                    restorePoint: 3)))
    #expect(
        all[10]
            == .text(
                TextRow(
                    id: "text-2#0", gapAbove: .message,
                    block: .paragraph([InlineRun("I want to start the web app on Home Mac. You can open it at "), InlineRun("http://home-mac:3000", style: .code), InlineRun(" from this laptop or your phone.")]),
                    isStreaming: false)))
    #expect(
        all[11]
            == .approval(
                ApprovalRow(
                    id: "approval-req-1", gapAbove: .block, requestID: "req-1", itemID: "tool-6",
                    summary: ApprovalSummary(title: "Run a command", box: "npm run dev -- --port 3000", boxIsCommand: true, detail: "the dev server"), isFirst: true)))
}

@Test func a18_anEmptyChatAndALongOne() {
    #expect(rows(ChatState()).isEmpty && ChatRows.queue(ChatState()).isEmpty)
    let long = rows(ChatSamples.long(messages: 200))
    #expect(userRows(long).count == 100)
    #expect(long.count(where: { if case .turnEnd = $0 { true } else { false } }) == 100)
    #expect(toolsRows(long).count == 34 && toolsRows(long).allSatisfy { $0.title == "3 tool calls" })
    #expect(Set(long.map(\.id)).count == long.count, "no two rows have the same ID")
    #expect(userRows(long).map(\.restorePoint).prefix(3) == [1, 2, 3])
}

// MARK: - A message of the owner

@Test func a18_theRestorePointIsTheCheckpointBeforeThePrompt() {
    var chat = Chat()
    chat.user("p1", "no checkpoint before this one")
    chat.checkpoint(4, .turnEnd)
    chat.user("p2", "a checkpoint of the end of a turn does not count")
    chat.checkpoint(5, .beforePrompt)
    chat.checkpoint(6, .beforePrompt)
    chat.checkpoint(7, .turnEnd)
    var made = BNItem()
    made.itemID = "made-1"
    made.kind = .userMessage
    made.synthetic = true
    var block = BNPromptBlock()
    block.text = "[Request interrupted by user]"
    made.blocks = [block]
    chat.item(made)
    chat.user("p3", "the nearest one before, also past a message that the agent made")
    chat.user("p4", "the checkpoint belongs to the message before")
    chat.checkpoint(8, .beforeRestore)
    chat.checkpoint(6, .beforePrompt, restored: true, savedAs: 8)
    chat.user("p5", "a restore is not a restore point")

    let all = rows(chat.state)
    #expect(userRows(all).map(\.id) == ["prompt-p1", "prompt-p2", "prompt-p3", "prompt-p4", "prompt-p5"])
    #expect(userRows(all).map(\.restorePoint) == [nil, nil, 6, nil, nil])
    // The message of the agent is a notice, and the restore says what it did.
    let seq = chat.state.lastSeq
    #expect(all.contains(.notice(NoticeRow(id: "made-1", gapAbove: .message, level: .info, text: "[Request interrupted by user]"))))
    #expect(all.contains(.restored(RestoredRow(id: "checkpoint-\(seq - 1)", gapAbove: .message, n: 6, savedAs: 8, text: "Files restored to checkpoint 6. What was there before is checkpoint 8."))))
    #expect(all.count == 7, "plain checkpoints give no row")
}

@Test func a18_aMessageOfTheOwnerHasItsTimeItsMarkdownAndItsFiles() throws {
    var chat = Chat()
    var first = BNPromptBlock()
    first.text = "Look at **this** picture.\nAnd at `the log`."
    var picture = BNPromptBlock()
    picture.attachment.path = ".context/attachments/a1/Screen Shot.png"
    picture.attachment.mediaType = "image/png"
    var second = BNPromptBlock()
    second.text = "- one\n- two"
    var log = BNPromptBlock()
    log.attachment.path = "build.log"
    log.attachment.mediaType = "text/plain"
    var item = BNItem()
    item.itemID = "prompt-p1"
    item.kind = .userMessage
    item.blocks = [first, picture, second, log]
    chat.item(item)

    let berlin = try #require(TimeZone(identifier: "Europe/Berlin"))
    let row = try #require(userRows(ChatRows.make(chat.state, timeZone: berlin, locale: posix)).first)
    #expect(row.time == "3:15 PM")
    #expect(
        row.blocks == [
            .paragraph([InlineRun("Look at "), InlineRun("this", style: .bold), InlineRun(" picture.\nAnd at "), InlineRun("the log", style: .code), InlineRun(".")]),
            .listItem(ordinal: nil, depth: 0, plain("one")),
            .listItem(ordinal: nil, depth: 0, plain("two")),
        ])
    #expect(
        row.attachments == [
            AttachmentChip(name: "Screen Shot.png", path: ".context/attachments/a1/Screen Shot.png", mediaType: "image/png"),
            AttachmentChip(name: "build.log", path: "build.log", mediaType: "text/plain"),
        ])
    #expect(ChatRows.time(quarterPastTwo + 6 * 60_000, timeZone: utc, locale: posix) == "2:21 PM")
    #expect(ChatRows.time(quarterPastTwo + 10 * 3_600_000, timeZone: utc, locale: posix) == "12:15 AM")
}

// MARK: - Tool calls

@Test func a18_toolCallsThatFollowEachOtherAreOneGroup() {
    var chat = Chat(.running)
    chat.user("p1", "go")
    chat.item(tool("a", "Read", .read, title: "a.ts"))
    chat.checkpoint(1, .turnEnd)
    chat.item(tool("b", "Read", .read, title: "b.ts", status: .failed))
    chat.item(tool("c", status: .running))
    chat.text("t1", "Now the rest.")
    chat.item(tool("d", status: .declined))
    var thought = BNItem()
    thought.itemID = "r1"
    thought.kind = .reasoning
    thought.text = "Hm."
    chat.item(thought)
    chat.item(tool("e", "Read", .read, title: "e.ts"))
    chat.text("t2", "   \n")
    chat.item(tool("f", "Read", .read, title: "f.ts"))

    let all = rows(chat.state)
    #expect(
        outline(all) == [
            "user prompt-p1", "tools a [a b c]", "text t1#0", "tools d [d]", "reasoning r1", "tools e [e f]", "working working",
        ], "a checkpoint and a text with no block do not end a group")
    let groups = toolsRows(all)
    #expect(groups.map(\.title) == ["3 tool calls", "Ran Bash", "2 tool calls"])
    #expect(groups.map(\.failed) == [1, 1, 0] && groups.map(\.running) == [true, false, false])
    #expect(all.map(\.gapAbove) == [.none, .message, .block, .block, .block, .block, .message])
    #expect(all.last == .working(WorkingRow(id: "working", gapAbove: .message, text: "Working")))
}

@Test func a18_anApprovalThatWaitsTakesThePlaceOfItsCall() {
    var chat = Chat(.running)
    chat.user("p1", "go")
    chat.item(tool("a", "Read", .read, title: "a.ts"))
    chat.item(tool("b", "Write", .edit, title: "b.ts", input: #"{"file_path":"src/b.ts","content":"x"}"#, status: .awaitingApproval))
    chat.item(tool("c", "Read", .read, title: "c.ts"))
    chat.item(tool("d", "mcp__linear__create_issue", .mcp, status: .awaitingApproval))
    chat.approval("q1", item: "b", tool: "Write", title: "Write", input: #"{"file_path":"src/b.ts","content":"x"}"#)
    chat.approval("q2", item: "d", tool: "mcp__linear__create_issue", title: "Create issue", description: "Create the issue \"Tie rule\" in the team Web", input: #"{"title":"Tie rule"}"#)
    chat.approval("q3", item: "gone", tool: "Bash", title: "Bash", input: #"{"command":"ls"}"#)
    chat.sessionState(.requiresAction)

    var all = rows(chat.state)
    #expect(outline(all) == ["user prompt-p1", "tools a [a]", "approval approval-q1", "tools c [c]", "approval approval-q2", "approval approval-q3"])
    #expect(all[2] == .approval(ApprovalRow(id: "approval-q1", gapAbove: .block, requestID: "q1", itemID: "b", summary: ApprovalSummary(title: "Write a file", box: "src/b.ts", boxIsCommand: false, body: "x"), isFirst: true)))
    #expect(
        all[4]
            == .approval(
                ApprovalRow(
                    id: "approval-q2", gapAbove: .block, requestID: "q2", itemID: "d",
                    summary: ApprovalSummary(title: "Use Create issue", box: "{\n  \"title\" : \"Tie rule\"\n}", boxIsCommand: false, detail: "Create the issue \"Tie rule\" in the team Web"), isFirst: false)))
    #expect(all[5] == .approval(ApprovalRow(id: "approval-q3", gapAbove: .block, requestID: "q3", itemID: "gone", summary: ApprovalSummary(title: "Run a command", box: "ls", boxIsCommand: true), isFirst: false)))

    // After the answer the call is a line again, and the group is one.
    chat.resolve("q1")
    chat.item(tool("b", "Write", .edit, title: "b.ts", status: .running))
    all = rows(chat.state)
    #expect(outline(all) == ["user prompt-p1", "tools a [a b c]", "approval approval-q2", "approval approval-q3"])
    #expect(toolsRows(all).first?.lines[1].inputJSON == #"{"file_path":"src/b.ts","content":"x"}"#)
    if case .approval(let next) = all[2] { #expect(next.isFirst) } else { Issue.record("the second approval is now the first") }
}

private func summary(tool: String, title: String = "", description: String = "", input: String = "", inputCut: Bool = false) -> ApprovalSummary? {
    var chat = Chat(.requiresAction)
    var body = BNApprovalRequested()
    body.requestID = "q"
    body.toolName = tool
    body.title = title
    body.description_p = description
    body.inputJson = input
    body.inputCut = inputCut
    chat.stored(.approvalRequested(body), item: "x")
    if case .approval(let row) = rows(chat.state).first { return row.summary }
    return nil
}

/// An input as JSON text.
private func json(_ input: [String: Any]) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: input), as: UTF8.self)
}

@Test func a18_anApprovalCardShowsTheRealInput() throws {
    // A command: the command is in the box, and what the agent says about it is beside it.
    #expect(
        summary(tool: "Bash", title: "Bash", description: "not shown", input: try json(["command": "npm test\nnpm run lint", "description": "Run the tests"]))
            == ApprovalSummary(title: "Run a command", box: "npm test\nnpm run lint", boxIsCommand: true, detail: "Run the tests"))
    #expect(summary(tool: "Bash", input: try json(["command": "ls", "description": 7])) == ApprovalSummary(title: "Run a command", box: "ls", boxIsCommand: true))
    #expect(summary(tool: "Bash", input: try json(["command": "ls", "description": ""])) == ApprovalSummary(title: "Run a command", box: "ls", boxIsCommand: true))

    // A file: its path, then all that is written.
    #expect(
        summary(tool: "Write", input: try json(["file_path": "src/a.ts", "content": "export const a = 1;\nexport const b = 2;\n"]))
            == ApprovalSummary(title: "Write a file", box: "src/a.ts", boxIsCommand: false, body: "export const a = 1;\nexport const b = 2;\n"))
    #expect(summary(tool: "Write", input: try json(["file_path": "empty.txt", "content": ""])) == ApprovalSummary(title: "Write a file", box: "empty.txt", boxIsCommand: false))

    // A change: the old lines, then the new ones.
    #expect(
        summary(tool: "Edit", description: "not shown", input: try json(["file_path": "a.ts", "old_string": "total >= mine\n  // old", "new_string": "total > mine", "replace_all": false]))
            == ApprovalSummary(title: "Edit a file", box: "a.ts", boxIsCommand: false, body: "- total >= mine\n-   // old\n+ total > mine"))
    #expect(summary(tool: "Edit", input: try json(["file_path": "a.ts", "old_string": "gone", "new_string": ""])) == ApprovalSummary(title: "Edit a file", box: "a.ts", boxIsCommand: false, body: "- gone"))
    #expect(summary(tool: "Edit", input: try json(["file_path": "a.ts", "new_string": "a\n\nb"])) == ApprovalSummary(title: "Edit a file", box: "a.ts", boxIsCommand: false, body: "+ a\n+ \n+ b"))
    #expect(summary(tool: "Edit", input: try json(["file_path": "a.ts"])) == ApprovalSummary(title: "Edit a file", box: "a.ts", boxIsCommand: false))
    let edits: [[String: Any]] = [["old_string": "a", "new_string": "b"], ["old_string": "c\nd", "new_string": "e"], ["new_string": "f"]]
    #expect(
        summary(tool: "MultiEdit", input: try json(["file_path": "b.ts", "edits": edits]))
            == ApprovalSummary(title: "Edit a file", box: "b.ts", boxIsCommand: false, body: "- a\n+ b\n\n- c\n- d\n+ e\n\n+ f"))
    #expect(summary(tool: "MultiEdit", input: try json(["file_path": "b.ts"])) == ApprovalSummary(title: "Edit a file", box: "b.ts", boxIsCommand: false))

    // Every other tool: its input, printed again, and the words of the agent beside it.
    #expect(
        summary(tool: "WebFetch", title: "Fetch", description: "Read example.com", input: #"{"url":"https://example.com/a","prompt":"sum it up","depth":2}"#)
            == ApprovalSummary(
                title: "Use Fetch", box: "{\n  \"depth\" : 2,\n  \"prompt\" : \"sum it up\",\n  \"url\" : \"https://example.com/a\"\n}", boxIsCommand: false, detail: "Read example.com"))
    #expect(summary(tool: "mcp__linear__create_issue", input: "{}") == ApprovalSummary(title: "Use mcp__linear__create_issue", box: "{\n\n}", boxIsCommand: false))

    // A tool of the table without its text, and an input that is no JSON: the input itself. It never fails.
    #expect(summary(tool: "Bash", description: "List the files", input: #"{"command":7}"#) == ApprovalSummary(title: "Run a command", box: "{\n  \"command\" : 7\n}", boxIsCommand: false, detail: "List the files"))
    #expect(summary(tool: "Write", input: #"{"content":"x"}"#) == ApprovalSummary(title: "Write a file", box: "{\n  \"content\" : \"x\"\n}", boxIsCommand: false))
    #expect(summary(tool: "Bash", input: "{\"command\":") == ApprovalSummary(title: "Run a command", box: "{\"command\":", boxIsCommand: false))
    #expect(summary(tool: "Other", input: "") == ApprovalSummary(title: "Use Other", box: "", boxIsCommand: false))
}

@Test func a18_anApprovalCardHidesNothing() throws {
    // The whole command, however long.
    let long = (1...30).map { "echo step \($0) && \\" }.joined(separator: "\n") + "\n" + String(repeating: "é", count: 5_000)
    #expect(summary(tool: "Bash", input: try json(["command": long])) == ApprovalSummary(title: "Run a command", box: long, boxIsCommand: true))

    // What a view would not show is a mark that it does show.
    let hidden = "echo safe\u{202E}; rm -rf ~\u{202C}\u{1B}[8m\u{200B}\u{200D}\u{FEFF}\u{2066}\u{2069}\u{200E}\r\n\tls\u{0}\u{7F}\u{9B}\u{2028}\u{2029}\u{FE0F}\u{E0041}\u{E007F}\u{AD}\u{E000}\u{180E}\u{0378}"
    let marks =
        "echo safe⟨U+202E⟩; rm -rf ~⟨U+202C⟩⟨U+001B⟩[8m⟨U+200B⟩⟨U+200D⟩⟨U+FEFF⟩⟨U+2066⟩⟨U+2069⟩⟨U+200E⟩⟨U+000D⟩\n\tls⟨U+0000⟩⟨U+007F⟩⟨U+009B⟩⟨U+2028⟩⟨U+2029⟩⟨U+FE0F⟩⟨U+E0041⟩⟨U+E007F⟩⟨U+00AD⟩⟨U+E000⟩⟨U+180E⟩⟨U+0378⟩"
    #expect(summary(tool: "Bash", input: try json(["command": hidden]))?.box == marks)
    #expect(summary(tool: "Bash", input: try json(["command": "ls", "description": hidden]))?.detail == marks)
    #expect(summary(tool: "Write", input: try json(["file_path": "a\u{202E}gnp.sh", "content": hidden])) == ApprovalSummary(title: "Write a file", box: "a⟨U+202E⟩gnp.sh", boxIsCommand: false, body: marks))
    #expect(summary(tool: "Edit", input: try json(["file_path": "a.ts", "new_string": "x\u{2066}y"]))?.body == "+ x⟨U+2066⟩y")
    #expect(summary(tool: "WebFetch", description: "Read\u{200B} it", input: "not\u{202E}json") == ApprovalSummary(title: "Use WebFetch", box: "not⟨U+202E⟩json", boxIsCommand: false, detail: "Read⟨U+200B⟩ it"))
    #expect(summary(tool: "Bash", input: try json(["command": "echo é 日本 👍🏽 ok\u{A0}now"]))?.box == "echo é 日本 👍🏽 ok\u{A0}now", "other text stays as it is")

    // White space that can push text out of sight is named. It stays in the box.
    func spaces(_ command: String) throws -> Bool? {
        summary(tool: "Bash", input: try json(["command": command]))?.hasHiddenSpace
    }
    func run(_ scalar: String, _ count: Int) -> String { String(repeating: scalar, count: count) }
    #expect(try spaces("ls -la") == false)
    #expect(try spaces("ls   \nls\t\t\t") == false, "3 at the end of a line are fine")
    #expect(try spaces("ls    \nrm -rf ~") == true, "4 at the end of a line")
    #expect(try spaces("ls \t\u{A0}\u{2003}") == true, "4 at the end of the text, of any white space")
    #expect(try spaces("ls\(run(" ", 40))-la") == false, "40 in a row are fine")
    #expect(try spaces("ls\(run(" ", 40))\t; rm -rf ~") == true, "41 in a row")
    #expect(try spaces("ls\(run("\u{A0}", 41)); rm -rf ~") == true)
    #expect(try spaces("ls\(run("\u{2028}", 41)); rm -rf ~") == true, "counted before the marks")
    #expect(try spaces("ls\(run("\u{2028}", 4))") == true)
    #expect(try spaces("ls\(run("\u{200B}", 60))x") == false, "a character of no width is no white space: it is a mark")
    #expect(try spaces("a\n\n\n\n\n\nb") == false, "empty lines are no run")
    #expect(summary(tool: "Bash", input: try json(["command": "ls\(run(" ", 41));"]))?.box == "ls\(run(" ", 41));")
    #expect(summary(tool: "Write", input: try json(["file_path": "a.sh", "content": "ls\(run(" ", 41)); rm -rf ~"]))?.hasHiddenSpace == true, "also in the body")
    #expect(summary(tool: "Bash", input: try json(["command": "ls", "description": run(" ", 80)]))?.hasHiddenSpace == false, "the words of the agent are not the input")

    // An input that the host cut cannot be allowed.
    #expect(
        summary(tool: "Bash", description: "List the files", input: #"{"cut":true}"#)
            == ApprovalSummary(title: "Run a command", box: "{\n  \"cut\" : true\n}", boxIsCommand: false, detail: "List the files", inputCut: true))
    #expect(summary(tool: "Bash", input: try json(["command": "ls"]), inputCut: true) == ApprovalSummary(title: "Run a command", box: "ls", boxIsCommand: true, inputCut: true))
    #expect(summary(tool: "Bash", input: #"{"cut": true}"#)?.inputCut == false, "only the exact text of the host")
}

@Test func a18_theVerbTheNameAndTheStatusOfEachCall() throws {
    func line(_ item: BNItem) throws -> ToolLine {
        var chat = Chat()
        chat.item(item)
        return try #require(toolsRows(rows(chat.state)).first?.lines.first)
    }
    let kinds: [(BNToolKind, String)] = [
        (.read, "Read"), (.edit, "Edited"), (.search, "Searched"), (.execute, "Ran"), (.fetch, "Fetched"), (.agent, "Asked an agent"), (.question, "Asked"), (.planExit, "Planned"), (.mcp, "Used"),
        (.other, "Used"), (.unspecified, "Used"),
    ]
    for (kind, verb) in kinds {
        let made = try line(tool("x", "Tool", kind))
        #expect(made.verb == verb && made.isPath == (kind == .read || kind == .edit), "\(kind)")
    }
    let statuses: [(BNToolStatus, ToolLineStatus)] = [
        (.pending, .running), (.running, .running), (.completed, .done), (.failed, .failed), (.declined, .declined), (.cancelled, .cancelled), (.awaitingApproval, .waiting), (.unspecified, .running),
    ]
    for (status, expected) in statuses {
        #expect(try line(tool("x", status: status)).status == expected, "\(status)")
    }
    #expect([ToolLineStatus.running, .done, .failed, .declined, .cancelled, .waiting].map(\.label) == ["", "done", "failed", "denied", "stopped", "waiting"])

    // The name: the title, else what the kind says, else the tool name.
    #expect(try line(tool("x", "Grep", .search, title: "the tests", input: #"{"pattern":"rank"}"#)).name == "the tests")
    #expect(try line(tool("x", "Grep", .search, input: #"{"pattern":"rank","query":"other"}"#)).name == "rank")
    #expect(try line(tool("x", "ToolSearch", .search, input: #"{"query":"slack send"}"#)).name == "slack send")
    #expect(try line(tool("x", "Glob", .search, input: #"{"pattern":7}"#)).name == "Glob")
    #expect(try line(tool("x", "Grep", .search, input: "{\"pattern\":\"ra")).name == "Grep", "an input that still streams")
    #expect(try line(tool("x", "mcp__linear__create_issue", .mcp)).name == "create_issue (linear)")
    #expect(try line(tool("x", "mcp__claude_ai__Docs__read", .mcp)).name == "Docs__read (claude_ai)")
    #expect(try line(tool("x", "mcp__broken", .mcp)).name == "mcp__broken")
    // A command: the line shows what runs, its first line.
    #expect(try line(tool("x", "Bash", .execute, title: "Run the tests", input: #"{"command":"npm test\necho done","description":"Run the tests"}"#)).name == "npm test")
    #expect(try line(tool("x", "Bash", .execute, title: "Run the tests", input: #"{"description":"Run the tests"}"#)).name == "Run the tests")
    #expect(try line(tool("x", "WebFetch", .fetch)).name == "WebFetch")

    // The command is the one of a call that runs something.
    #expect(try line(tool("x", "Bash", .execute, title: "the tests", input: #"{"command":"npm test","description":"the tests"}"#)).command == "npm test")
    #expect(try line(tool("x", "Read", .read, input: #"{"command":"npm test"}"#)).command.isEmpty)
    #expect(try line(tool("x", "Bash", .execute, input: "[1]")).command.isEmpty)

    var cut = tool("x", output: "line 1\nline 2")
    cut.outputCut = true
    let made = try line(cut)
    #expect(made.output == "line 1\nline 2" && made.outputCut && made.id == "x")
}

// MARK: - Texts

@Test func a18_markdownBecomesBlocks() {
    #expect(ChatMarkdown.blocks("").isEmpty && ChatMarkdown.blocks("  \n\n ").isEmpty)
    #expect(ChatMarkdown.blocks("One.\n\nTwo.") == [.paragraph(plain("One.")), .paragraph(plain("Two."))])
    #expect(
        ChatMarkdown.blocks("A **bold**, an *italic*, a ~~struck~~, a ***both*** and `code`.")
            == [
                .paragraph([
                    InlineRun("A "), InlineRun("bold", style: .bold), InlineRun(", an "), InlineRun("italic", style: .italic), InlineRun(", a "), InlineRun("struck", style: .strike), InlineRun(", a "),
                    InlineRun("both", style: [.bold, .italic]), InlineRun(" and "), InlineRun("code", style: .code), InlineRun("."),
                ])
            ])
    #expect(
        ChatMarkdown.blocks("See [the docs](https://example.com/a?b=1), <https://example.com> and ![a chart](https://example.com/c.png).")
            == [
                .paragraph([
                    InlineRun("See "), InlineRun("the docs", link: "https://example.com/a?b=1"), InlineRun(", "), InlineRun("https://example.com", link: "https://example.com"), InlineRun(" and "),
                    InlineRun("a chart", link: "https://example.com/c.png"), InlineRun("."),
                ])
            ])
    // Only a link of the web or of mail is a link. Every other one is plain text.
    #expect(
        ChatMarkdown.blocks("[x](file:///etc/passwd) [y](myapp://do) [z](javascript:alert(1)) [r](docs/a.md) ![p](file:///a.png) [m](MAILTO:a@example.com) [h](HTTP://example.com)")
            == [.paragraph([InlineRun("x y z r p "), InlineRun("m", link: "MAILTO:a@example.com"), InlineRun(" "), InlineRun("h", link: "HTTP://example.com")])])
    #expect(ChatMarkdown.blocks("first line\nsecond line  \nthird line") == [.paragraph(plain("first line\nsecond line\nthird line"))], "a line end stays a line end")
    #expect(
        ChatMarkdown.blocks("# One\n## Two\n\n#### Four `x`")
            == [.heading(level: 1, plain("One")), .heading(level: 2, plain("Two")), .heading(level: 4, [InlineRun("Four "), InlineRun("x", style: .code)])])
    #expect(
        ChatMarkdown.blocks("- a\n- b\n  - b1\n    - b11\n- c")
            == [
                .listItem(ordinal: nil, depth: 0, plain("a")), .listItem(ordinal: nil, depth: 0, plain("b")), .listItem(ordinal: nil, depth: 1, plain("b1")), .listItem(ordinal: nil, depth: 2, plain("b11")),
                .listItem(ordinal: nil, depth: 0, plain("c")),
            ])
    #expect(
        ChatMarkdown.blocks("3. three\n4. four\n   - inside\n\n   still four")
            == [
                .listItem(ordinal: 3, depth: 0, plain("three")), .listItem(ordinal: 4, depth: 0, plain("four")), .listItem(ordinal: nil, depth: 1, plain("inside")),
                .listItem(ordinal: 4, depth: 0, plain("still four")),
            ])
    #expect(ChatMarkdown.blocks("1. one\n\n   more of one\n2. two") == [.listItem(ordinal: 1, depth: 0, plain("one\nmore of one")), .listItem(ordinal: 2, depth: 0, plain("two"))])
    #expect(ChatMarkdown.blocks("> a quote\n> of two lines\n\nafter") == [.quote(plain("a quote\nof two lines")), .paragraph(plain("after"))])
    #expect(ChatMarkdown.blocks("before\n\n---\n\nafter") == [.paragraph(plain("before")), .rule, .paragraph(plain("after"))])
    #expect(
        ChatMarkdown.blocks("Run:\n\n```swift\nlet a = 1\n\nlet b = 2\n```\n\n```\nplain\n```")
            == [.paragraph(plain("Run:")), .code(language: "swift", code: "let a = 1\n\nlet b = 2"), .code(language: "", code: "plain")])
    #expect(ChatMarkdown.blocks("- item\n\n  ```sh\n  ls\n  ```\n- next") == [.listItem(ordinal: nil, depth: 0, plain("item")), .code(language: "sh", code: "ls"), .listItem(ordinal: nil, depth: 0, plain("next"))])
    #expect(
        ChatMarkdown.blocks("| Total | Rank |\n|---|---|\n| 9,400 | **1** |\n| 9,000 | |\n\nend")
            == [
                .table(header: [plain("Total"), plain("Rank")], rows: [[plain("9,400"), [InlineRun("1", style: .bold)]], [plain("9,000"), []]]),
                .paragraph(plain("end")),
            ])
    #expect(ChatMarkdown.blocks("<details>\nhidden\n</details>\n\nshown") == [.paragraph(plain("<details>\nhidden\n</details>")), .paragraph(plain("shown"))])
    #expect(ChatMarkdown.blocks("a <b>tag</b>") == [.paragraph(plain("a <b>tag</b>"))])
}

@Test func a18_aTextThatStreamsNeverLosesWhatItHas() {
    // Each of these ends in the middle of a construct.
    #expect(ChatMarkdown.blocks("so **bold and `co") == [.paragraph(plain("so **bold and `co"))])
    #expect(ChatMarkdown.blocks("Run:\n\n```ts\nconst a = 1;\nconst b") == [.paragraph(plain("Run:")), .code(language: "ts", code: "const a = 1;\nconst b")])
    #expect(ChatMarkdown.blocks("see [the docs](docs/chat-li") == [.paragraph(plain("see [the docs](docs/chat-li"))])
    #expect(ChatMarkdown.blocks("| A | B |\n|---|") == [.paragraph(plain("| A | B |\n|---|"))])
    #expect(ChatMarkdown.blocks("[1]: https://example.com") == [.paragraph(plain("[1]: https://example.com"))], "a text that the parser gives no block for is shown as it is")
    let all = "# T\n\ntext **b** `c`\n\n- i\n\n> q\n\n| A |\n|---|\n| 1 |\n\n```\ncode\n```\n\nend"
    for end in all.indices {
        let part = String(all[..<end])
        let blocks = ChatMarkdown.blocks(part)
        #expect(blocks.isEmpty == part.allSatisfy(\.isWhitespace), "\(part.debugDescription)")
    }
}

@Test func a18_theRowsOfATextKeepTheirIDsWhileItStreams() throws {
    var state = ChatSamples.streaming()
    let before = rows(state)
    #expect(outline(before).suffix(3) == ["text text-2#0", "tools tool-6 [tool-6]", "text text-3#0"], "the call was allowed: it is a line, and no row says Working beside a text that streams")
    let first = try #require(before.last)
    #expect(
        first
            == .text(
                TextRow(
                    id: "text-3#0", gapAbove: .block,
                    block: .paragraph([InlineRun("The dev server is up. Open "), InlineRun("http://home-mac:3000/fights/12", style: .code), InlineRun(" and look at the two rows at 9,000")]), isStreaming: true)))

    func add(_ text: String) throws {
        guard case .item(let item)? = state.entries.last?.body else {
            Issue.record("the last entry is the text that streams")
            return
        }
        var delta = BNItemDelta()
        delta.channel = .text
        delta.text = text
        delta.offset = UInt64(item.text.utf8.count)
        var event = BNAgentEvent()
        event.turnID = "t2"
        event.itemID = "text-3"
        event.body = .itemDelta(delta)
        ChatStore.apply(&state, event)
    }

    // More of the same paragraph: one row changes.
    try add(" steps.")
    let grown = rows(state)
    #expect(grown.map(\.id) == before.map(\.id))
    #expect(Array(grown.dropLast()) == Array(before.dropLast()), "a row that did not change is equal to its old value")
    #expect(grown.last != before.last)

    // A new block: one more row, and the rows of the other items stay.
    try add("\n\n- Both show #1")
    let more = rows(state)
    #expect(more.map(\.id) == before.map(\.id) + ["text-3#1"])
    #expect(Array(more.prefix(before.count - 1)) == Array(before.dropLast()))
    #expect(more.suffix(2).map(\.gapAbove) == [.block, .paragraph])
    if case .text(let head) = more[more.count - 2], case .text(let tail) = more[more.count - 1] {
        #expect(!head.isStreaming && tail.isStreaming, "only the last block streams")
        #expect(tail.block == .listItem(ordinal: nil, depth: 0, plain("Both show #1")))
    } else {
        Issue.record("the last two rows are the text")
    }
}

// MARK: - Reasoning, the end of a turn, notices, Working

@Test func a18_aReasoningHasATitleAndAPreview() {
    func row(_ text: String, redacted: Bool = false, streams: Bool = false) -> ReasoningRow? {
        var chat = Chat(.running)
        var item = BNItem()
        item.itemID = "r1"
        item.kind = .reasoning
        item.text = text
        item.redacted = redacted
        if streams {
            var started = BNItemStarted()
            started.item = item
            chat.transient(.itemStarted(started), item: "r1")
        } else {
            chat.item(item)
        }
        if case .reasoning(let row) = rows(chat.state).first { return row }
        return nil
    }
    #expect(row("\n  \t\n  The rank is off by one.  \nThen the sort.") == ReasoningRow(id: "r1", gapAbove: .none, text: "\n  \t\n  The rank is off by one.  \nThen the sort.", redacted: false, isStreaming: false, title: "Thought", preview: "The rank is off by one."))
    #expect(row("Looking", streams: true)?.title == "Thinking" && row("Looking", streams: true)?.isStreaming == true)
    #expect(row("", redacted: true) == ReasoningRow(id: "r1", gapAbove: .none, text: "", redacted: true, isStreaming: false, title: "Thought, hidden", preview: ""))
    #expect(row("") == ReasoningRow(id: "r1", gapAbove: .none, text: "", redacted: false, isStreaming: false, title: "Thought", preview: ""))
    #expect(row(String(repeating: "ab", count: 100))?.preview == String(repeating: "ab", count: 60))
}

@Test func a18_theLineAtTheEndOfATurn() throws {
    func turnEnd(_ change: (inout Chat) -> Void) throws -> TurnEndRow {
        var chat = Chat()
        change(&chat)
        for row in rows(chat.state) {
            if case .turnEnd(let end) = row { return end }
        }
        throw CancellationError()
    }
    #expect(try turnEnd { $0.end(.completed, durationMs: 48_000) } == TurnEndRow(id: "turn-t1", gapAbove: .none, model: "", time: "2:15 PM", duration: "48s", status: nil, isError: false))
    #expect(try turnEnd { $0.end(.interrupted) } == TurnEndRow(id: "turn-t1", gapAbove: .none, model: "", time: "2:15 PM", duration: "", status: "Stopped", isError: false))
    #expect(try turnEnd { $0.end(.maxTurns, durationMs: 125_000) } == TurnEndRow(id: "turn-t1", gapAbove: .none, model: "", time: "2:15 PM", duration: "2m 5s", status: "Stopped at the turn limit", isError: false))
    #expect(
        try turnEnd { $0.end(.failed, durationMs: 3_725_000, message: "The agent stopped: signal 9") }
            == TurnEndRow(id: "turn-t1", gapAbove: .none, model: "", time: "2:15 PM", duration: "1h 2m", status: "Failed: The agent stopped: signal 9", isError: true))
    #expect(try turnEnd { $0.end(.failed) }.status == "Failed")
    #expect(try turnEnd { $0.end(.unspecified) }.status == nil)

    // The model: the last text of the turn that names one, else the usage.
    let named = try turnEnd {
        $0.text("a", "one", model: "claude-sonnet-5-5")
        $0.text("b", "two", model: "claude-haiku-4-5-20251001")
        $0.text("c", "three")
        $0.end(usageModel: "claude-opus-5-5")
    }
    #expect(named.model == "Haiku 4.5" && named.gapAbove == .block)
    #expect(try turnEnd { $0.end(usageModel: "claude-opus-5-5") }.model == "Opus 5.5")
    let other = try turnEnd {
        $0.text("a", "of the turn before", model: "claude-sonnet-5-5")
        $0.end()
        $0.turn = "t2"
        $0.tsMs += 60_000
        $0.end()
    }
    #expect(other.model == "Sonnet 5.5", "the first turn")
    var two = Chat()
    two.text("a", "of the turn before", model: "claude-sonnet-5-5")
    two.end()
    two.turn = "t2"
    two.end()
    two.notice(.warning, "The checkpoint failed: no space left")
    let all = rows(two.state)
    #expect(outline(all) == ["text a#0", "turnEnd turn-t1", "turnEnd turn-t2", "notice notice-\(two.state.lastSeq)"])
    #expect(all[2] == .turnEnd(TurnEndRow(id: "turn-t2", gapAbove: .message, model: "", time: "2:15 PM", duration: "", status: nil, isError: false)), "the text of another turn does not name its model")
    #expect(all[3] == .notice(NoticeRow(id: "notice-\(two.state.lastSeq)", gapAbove: .message, level: .warning, text: "The checkpoint failed: no space left")))

    #expect([0, 999, 1_000, 59_999, 60_000, 125_000, 3_599_999, 3_600_000, 3_725_000, 90_000_000].map { ChatRows.duration($0) } == ["0s", "0s", "1s", "59s", "1m 0s", "2m 5s", "59m 59s", "1h 0m", "1h 2m", "25h 0m"])
}

@Test func a18_aTurnThatDidNotEndHasNoLine() {
    var chat = Chat(.running)
    chat.user("p1", "go")
    var amounts = BNModelUsage()
    amounts.model = "claude-opus-5-5"
    var usage = BNUsageUpdated()
    usage.turn = [amounts]
    chat.stored(.usageUpdated(usage))
    var raw = BNRawEvent()
    raw.nativeType = "system/new"
    chat.stored(.raw(raw))
    #expect(outline(rows(chat.state)) == ["user prompt-p1", "working working"])
}

// The owner approved replacing the app's own Claude list (25 Nov 2026): the
// aliases are named by the host's list (here the fixture's, as the engine
// gives it), a full ID by its form, and an effort by `ModelChoices.effortName`.
@Test func a18_theNamesOfModelsAndEfforts() {
    var lists = ModelLists()
    lists.remember(AgentSamples.claudeModels, host: "home", agent: "claude")
    let names = [
        "": "Default", "fable": "Fable 5.2", "opus": "Opus 5.5", "sonnet": "Sonnet 5.5", "haiku": "Haiku 5.5", "claude-opus-5-5": "Opus 5.5", "claude-fable-5-2": "Fable 5.2",
        "claude-haiku-4-5-20251001": "Haiku 4.5", "claude-sonnet-4-20250514": "Sonnet 4", "claude-opus-4-10": "Opus 4.10", "claude-3-5-sonnet-20241022": "claude-3-5-sonnet-20241022",
        "claude-opus-5-5-preview": "claude-opus-5-5-preview", "claude-opus": "claude-opus", "claude-opus-5-5-2025": "claude-opus-5-5-2025", "claude-opus-555": "claude-opus-555", "gpt-9": "gpt-9",
        "Opus": "Opus", "claude-opus-5-5[1m]": "claude-opus-5-5[1m]",
    ]
    for (id, name) in names {
        #expect(lists.name(of: id, agent: "claude", host: "home") == name, "\(id)")
    }
    // With no list yet, an alias reads as it is; a full ID still reads by its form.
    #expect(lists.name(of: "opus", agent: "claude", host: "work") == "opus")
    #expect(lists.name(of: "claude-opus-5-5", agent: "", host: "work") == "Opus 5.5")
    #expect(lists.name(of: "opus", agent: "", host: "home") == "Opus 5.5", "an empty agent is Claude Code")
    let choices = ModelChoices.models(AgentSamples.claudeModels, current: "")
    #expect(choices.map(\.id) == ["", "fable", "opus", "sonnet", "haiku"])
    #expect(choices.map(\.note) == ["The model of your Claude settings", "For the hardest work", "Deep work", "Everyday work", "Fast and light"])
    #expect(ModelChoices.efforts(AgentSamples.claudeModels.efforts, current: "").map(\.id) == ["", "low", "medium", "high", "xhigh", "max"])
    #expect(["", "low", "medium", "high", "xhigh", "max", "turbo"].map { ModelChoices.effortName($0) } == ["Default", "Low", "Medium", "High", "Extra high", "Max", "Turbo"])
}

@Test func a18_theRowThatSaysTheAgentWorks() {
    func last(_ sessionState: BNSessionState, _ change: (inout Chat) -> Void = { _ in }) -> ChatRow? {
        var chat = Chat(sessionState)
        chat.user("p1", "go")
        change(&chat)
        return rows(chat.state).last
    }
    #expect(last(.starting) == .working(WorkingRow(id: "working", gapAbove: .message, text: "Starting \(AgentKinds.claude.name)")))
    #expect(last(.running) == .working(WorkingRow(id: "working", gapAbove: .message, text: "Working")))
    for quiet in [BNSessionState.idle, .requiresAction, .exited, .compacting, .limitWait, .unspecified] {
        #expect(last(quiet)?.id == "prompt-p1", "\(quiet)")
    }
    #expect(rows(Chat(.starting).state) == [.working(WorkingRow(id: "working", gapAbove: .none, text: "Starting \(AgentKinds.claude.name)"))], "also in a chat with no row yet")
    // A text or a reasoning that streams says it already. One that is complete does not.
    func streams(_ kind: BNItemKind, _ text: String) -> (inout Chat) -> Void {
        { chat in
            var item = BNItem()
            item.itemID = "s1"
            item.kind = kind
            item.text = text
            var started = BNItemStarted()
            started.item = item
            chat.transient(.itemStarted(started), item: "s1")
        }
    }
    #expect(last(.running, streams(.assistantText, "So far"))?.id == "s1#0")
    #expect(last(.running, streams(.reasoning, "Hm"))?.id == "s1")
    #expect(last(.running, streams(.assistantText, ""))?.id == "working", "a text with no block yet gives no row")
    #expect(last(.running) { $0.text("t1", "Done with the first part.") }?.id == "working")
}

@Test func a18_thePromptsThatWait() {
    var state = ChatState()
    var text = BNPromptBlock()
    text.text = "Then run\r\nthe tests\nand   tell me."
    var file = BNPromptBlock()
    file.attachment.path = ".context/attachments/a1/log.txt"
    var second = BNPromptBlock()
    second.text = "not the first text"
    state.queue = [
        ChatQueuedPrompt(id: "p1", blocks: [file, text, file, second], cut: true, state: .accepted),
        ChatQueuedPrompt(id: "p2", blocks: [file], cut: false, state: .sending),
    ]
    #expect(
        ChatRows.queue(state) == [
            ChatQueueRow(id: "p1", text: "Then run the tests and   tell me.", attachments: 2, sending: false, cut: true),
            ChatQueueRow(id: "p2", text: "", attachments: 1, sending: true, cut: false),
        ])
    #expect(rows(state).isEmpty, "a prompt that waits is no row of the chat")
}

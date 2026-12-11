import Foundation
import Testing

@testable import BastionKit

// Batching, the rows: `ChatRows.make` keeps what a tool line reads in the
// input of each call, so a long chat that barely changed is cheap to make
// again. A warm cache gives the rows of a cold one, a call that changed gets
// a new line, and the cache stays under its limit.

private let utc = TimeZone(identifier: "UTC") ?? .gmt
private let posix = Locale(identifier: "en_US_POSIX")

private func rows(_ state: ChatState) -> [ChatRow] {
    ChatRows.make(state, timeZone: utc, locale: posix)
}

private func toolLines(_ rows: [ChatRow]) -> [ToolLine] {
    rows.flatMap { row -> [ToolLine] in
        if case .tools(let tools) = row { return tools.lines }
        return []
    }
}

/// The same text in a buffer of its own, as a decoded frame holds it.
private func copied(_ text: String) -> String {
    String(decoding: Array(text.utf8), as: UTF8.self)
}

/// The line of a call as the doc of `ToolLine` says it, with the input
/// parsed again here at each call: what `make` gave before the cache.
private func expectedLine(_ item: BNItem) -> ToolLine {
    let input = (item.inputJson.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
    let verb: String
    switch item.toolKind {
    case .read: verb = "Read"
    case .edit: verb = "Edited"
    case .search: verb = "Searched"
    case .execute: verb = "Ran"
    case .fetch: verb = "Fetched"
    case .agent: verb = "Asked an agent"
    case .question: verb = "Asked"
    case .planExit: verb = "Planned"
    default: verb = "Used"
    }
    let status: ToolLineStatus
    switch item.status {
    case .completed: status = .done
    case .failed: status = .failed
    case .declined: status = .declined
    case .cancelled: status = .cancelled
    case .awaitingApproval: status = .waiting
    default: status = .running
    }
    let command = item.toolKind == .execute ? (input?["command"] as? String ?? "") : ""
    var names: [String] = []
    if item.toolKind == .execute {
        names.append(command.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? "")
    }
    names.append(item.title)
    if item.toolKind == .search {
        names.append(input?["pattern"] as? String ?? "")
        names.append(input?["query"] as? String ?? "")
    }
    if item.name.hasPrefix("mcp__") {
        let rest = item.name.dropFirst(5)
        if let range = rest.range(of: "__"), !rest[..<range.lowerBound].isEmpty, !rest[range.upperBound...].isEmpty {
            names.append("\(rest[range.upperBound...]) (\(rest[..<range.lowerBound]))")
        }
    }
    names.append(item.name)
    return ToolLine(
        id: item.itemID, verb: verb, name: names.first { !$0.isEmpty } ?? "", isPath: item.toolKind == .read || item.toolKind == .edit, status: status,
        command: command, output: item.output, outputCut: item.outputCut, inputJSON: item.inputJson)
}

private func call(_ id: String, _ kind: BNToolKind, name: String, title: String = "", input: String, status: BNToolStatus = .completed, output: String = "") -> BNItem {
    var item = BNItem()
    item.itemID = id
    item.kind = .toolCall
    item.toolKind = kind
    item.name = name
    item.title = title
    item.inputJson = input
    item.status = status
    item.output = output
    return item
}

/// Calls of every kind, status and shape of input that a line reads, with
/// IDs that no other test uses, so that the cache knows none of them.
private func manyCalls(_ prefix: String) -> [BNItem] {
    let statuses: [BNToolStatus] = [.unspecified, .pending, .awaitingApproval, .running, .completed, .failed, .declined, .cancelled, .UNRECOGNIZED(42)]
    let shapes: [(BNToolKind, String, String, String)] = [
        (.execute, "Bash", "Run the tests", #"{"command":"cd web && npm test\nnpm run lint","description":"Run the tests"}"#),
        (.execute, "Bash", "Only a title", #"{"command":""}"#),
        (.execute, "Bash", "First line empty", #"{"command":"\nls -la"}"#),
        (.execute, "Bash", "", #"{"command":42}"#),
        (.execute, "Bash", "", #"{"command":"echo é — ✓ ‮"}"#),
        (.execute, "Bash", "", #"{"command":"a\r\nb"}"#),
        (.search, "Grep", "", #"{"pattern":"func render.*\\(","path":"/x"}"#),
        (.search, "Grep", "", #"{"pattern":"","query":"what is the cost"}"#),
        (.search, "WebSearch", "", #"{"query":"swift string compare"}"#),
        (.search, "Grep", "Searched the code", #"{"pattern":"foo"}"#),
        (.search, "Grep", "", #"{"pattern":7}"#),
        (.read, "Read", "web/score-fight.ts", #"{"file_path":"web/score-fight.ts"}"#),
        (.edit, "Edit", "", #"{"file_path":"a.swift","old_string":"a","new_string":"b"}"#),
        (.mcp, "mcp__github__create_issue", "", #"{"title":"x"}"#),
        (.mcp, "mcp____tool", "", "{}"),
        (.mcp, "mcp__server__", "", "{}"),
        (.other, "Task", "", "{not json"),
        (.other, "Task", "", "[1,2,3]"),
        (.other, "Task", "", ""),
        (.execute, "Bash", "", #"{"cut":true}"#),
        (.fetch, "WebFetch", "", #"{"url":"https://example.com"}"#),
        (.agent, "Task", "Explore the code", "{}"),
        (.question, "AskUserQuestion", "", "{}"),
        (.planExit, "ExitPlanMode", "", "{}"),
        (.UNRECOGNIZED(77), "Future", "", "{}"),
    ]
    var calls: [BNItem] = []
    for (index, shape) in shapes.enumerated() {
        for (offset, status) in statuses.enumerated() where (index + offset) % 3 == 0 {
            calls.append(
                call(
                    "\(prefix)-\(index)-\(offset)", shape.0, name: shape.1, title: shape.2, input: shape.3, status: status, output: offset % 2 == 0 ? "out \(index)" : ""))
        }
    }
    return calls
}

/// A chat of these calls, a text of the agent between some of them.
private func chat(_ calls: [BNItem], prefix: String) -> ChatState {
    var state = ChatState()
    state.chat.chatID = prefix
    for (index, call) in calls.enumerated() {
        if index % 7 == 0 {
            var text = BNItem()
            text.itemID = "\(prefix)-text-\(index)"
            text.kind = .assistantText
            text.text = "Now the **next** step."
            state.entries.append(ChatEntry(id: text.itemID, turnID: "t1", tsMs: UInt64(index), body: .item(text)))
        }
        state.entries.append(ChatEntry(id: call.itemID, turnID: "t1", tsMs: UInt64(index), body: .item(call)))
    }
    return state
}

/// The chat with each text of each call in a buffer of its own.
private func decodedAgain(_ state: ChatState) -> ChatState {
    var state = state
    for index in state.entries.indices {
        guard case .item(var item) = state.entries[index].body else { continue }
        item.inputJson = copied(item.inputJson)
        item.title = copied(item.title)
        item.output = copied(item.output)
        state.entries[index].body = .item(item)
    }
    return state
}

@Test func batches_rowsFromAWarmCacheAreThoseOfAColdOne() {
    let calls = manyCalls("batches-warm-\(UUID().uuidString)")
    let state = chat(calls, prefix: "batches-warm")
    let cold = rows(state)
    #expect(toolLines(cold) == calls.map(expectedLine), "the first make parses every input")
    #expect(cold.count > 10)

    let warm = rows(state)
    #expect(warm == cold, "the same state again")
    let decoded = rows(decodedAgain(state))
    #expect(decoded == cold, "the same texts in new buffers, as from the wire")
    #expect(rows(decodedAgain(state)) == cold, "and again, once the cache holds the new buffers")
}

@Test func batches_aCallThatChangesGetsANewLine() throws {
    let id = "batches-change-\(UUID().uuidString)"
    var item = call(id, .execute, name: "Bash", input: #"{"command":"ls -a"}"#, status: .running)
    var lines: [ToolLine] = []

    func check(_ note: Comment) throws {
        var state = ChatState()
        state.entries = [ChatEntry(id: id, turnID: "t1", tsMs: 0, body: .item(item))]
        let line = try #require(toolLines(rows(state)).first)
        #expect(line == expectedLine(item), note)
        // The same state again, warm: the same line.
        #expect(toolLines(rows(state)).first == line, note)
        lines.append(line)
    }

    try check("the first input")
    item.inputJson = #"{"command":"ls -b"}"#
    try check("an input of the same length")
    #expect(lines.last?.name == "ls -b")
    #expect(lines.last?.command == "ls -b")
    item.status = .completed
    try check("the status")
    #expect(lines.last?.status == .done)
    item.output = "a.swift\nb.swift"
    try check("the output")
    item.outputCut = true
    try check("the output cut")
    item.inputJson = #"{"command":""}"#
    item.title = "List the files"
    try check("no command: the title")
    #expect(lines.last?.name == "List the files")
    item.title = "List every file"
    try check("another title")
    #expect(lines.last?.name == "List every file")

    item.toolKind = .search
    item.name = "Grep"
    item.title = ""
    item.inputJson = #"{"pattern":"foo"}"#
    try check("another kind")
    #expect(lines.last?.name == "foo")
    #expect(lines.last?.command == "")
    item.inputJson = #"{"pattern":"","query":"bar"}"#
    try check("the query when the pattern is empty")
    #expect(lines.last?.name == "bar")
    item.toolKind = .execute
    item.inputJson = #"{"pattern":"","query":"bar","command":"grep -r bar"}"#
    try check("the same kind of input, read for another kind")
    #expect(lines.last?.name == "grep -r bar")

    item.toolKind = .mcp
    item.name = "mcp__github__create_issue"
    try check("another name")
    #expect(lines.last?.name == "create_issue (github)")

    // An input that streams: every step is parsed again, and the whole
    // input gives the command.
    item.toolKind = .execute
    item.name = "Bash"
    item.status = .pending
    var streamed = ""
    for piece in [#"{"comm"#, #"and":"echo "#, #"hi\nthere"}"#] {
        streamed += piece
        item.inputJson = streamed
        try check("an input that streams")
    }
    #expect(lines.last?.name == "echo hi")
    #expect(lines.last?.command == "echo hi\nthere")

    item.inputJson = copied(item.inputJson)
    try check("the same input in a new buffer")
    item.inputJson = ""
    try check("no input")
    #expect(lines.last?.name == "Bash")
    #expect(lines.last?.command == "")
}

@Test func batches_theCacheOfInputsStaysUnderItsLimit() {
    let prefix = "batches-bound-\(UUID().uuidString)"
    let calls = (0..<(Limits.parsedChatItemsMax + 300)).map { index in
        call("\(prefix)-\(index)", .execute, name: "Bash", input: #"{"command":"echo \#(index)"}"#)
    }
    let state = chat(calls, prefix: prefix)
    let first = rows(state)
    #expect(ChatRows.toolInputs.withLock { $0.count } <= Limits.parsedChatItemsMax)
    #expect(toolLines(first) == calls.map(expectedLine), "a chat longer than the cache still gives the right lines")
    #expect(rows(state) == first)
    #expect(ChatRows.toolInputs.withLock { $0.count } <= Limits.parsedChatItemsMax)
}

import Foundation
import Testing

@testable import BastionKit

private func a3232Rows(_ items: [BNItem], files: Bool = true) -> [ChatRow] {
    var state = ChatState()
    state.chat.state = .idle
    state.entries = items.map { ChatEntry(id: $0.itemID, turnID: "turn", tsMs: 1, body: .item($0)) }
    return ChatRows.make(state, nestedRuns: [], timeZone: .gmt, locale: Locale(identifier: "en_US_POSIX"), agents: [], fileReferences: files)
}

private func a3232Prose(_ text: String, files: Bool = true, user: Bool = false) throws -> [InlineRun] {
    let item = BNItem.with {
        // The user block and assistant item share a parse key without the role.
        $0.itemID = user ? "same" : "same/0"
        $0.kind = user ? .userMessage : .assistantText
        if user { $0.blocks = [.with { $0.text = text }] } else { $0.text = text }
    }
    switch a3232Rows([item], files: files).first {
    case .text(let row):
        if case .paragraph(let runs) = row.block { return runs }
    case .user(let row):
        if case .paragraph(let runs) = row.blocks.first { return runs }
    default: break
    }
    Issue.record("Expected a text paragraph")
    return []
}

@Test func a3232_bracketsBelongToAssistantProseOnly() throws {
    let text = "See [[src/main.swift:13]] and **[[lib/util.swift]]**."
    let runs = try a3232Prose(text)
    #expect(runs.map(\.text).joined() == "See main.swift:13 and util.swift.")
    #expect(runs.compactMap(\.fileReference) == ["src/main.swift:13", "lib/util.swift"])
    #expect(runs.contains { $0.text == "util.swift" && $0.style.contains(.bold) })
    for ordinary in [try a3232Prose(text, user: true), try a3232Prose(text, files: false)] {
        #expect(ordinary.compactMap(\.fileReference).isEmpty)
        #expect(ordinary.map(\.text).joined().contains("[[src/main.swift:13]]"))
    }
    #expect(try a3232Prose(text) == runs)
    #expect(try a3232Prose("[[other/main.swift:13]]").first?.fileReference == "other/main.swift:13")
    #expect(try a3232Prose("[[src/[route]/page.tsx:2]]").first?.fileReference == "src/[route]/page.tsx:2")
    let composed = try a3232Prose("[[src/café.swift]]")
    let decomposed = try a3232Prose("[[src/cafe\u{301}.swift]]")
    #expect(composed != decomposed)
}

@Test func a3232_onlyLiteralUnlinkedPathsAreEligible() throws {
    for text in [
        "[[/src/a.rs]]", "[[../a.rs]]", "[[src/a.rs:0]]", "[[src/a.rs:1:2]]", "[[src/%61.rs]]",
        "[[src/&#97;.rs]]", "\\[[src/a.rs]]", "[[src/a.rs]", "[[src/.git/config]]",
        "[[https://example.com/a.rs]]", "[[[src/a.rs]]](javascript:alert(1))", "![a [[src/a.rs]]](a.png)",
        "[[[src/a.rs]]](https://example.com)", "https://example.com/[[src/a.rs]]",
        "file:///tmp/[[src/a.rs]]", "javascript:void[[src/a.rs]]", "[[/\u{301}tmp/file]]",
    ] {
        #expect(try a3232Prose(text).compactMap(\.fileReference).isEmpty, "\(text)")
    }
    let mixed = try a3232Prose("See `[[src/a.rs]]` and [source](src/b.rs:3) or [[src/c.rs:9]].")
    #expect(mixed.compactMap(\.fileReference) == ["src/b.rs:3", "src/c.rs:9"])
    #expect(mixed.contains { $0.text == "[[src/a.rs]]" && $0.style.contains(.code) })
}

@Test func a3232_onlyUnambiguousCompletedReadAndEditTitles() throws {
    let capped = "d/" + String(repeating: "a", count: Limits.toolTitleMax - "d/".count)
    let steps: [(BNToolKind, String, BNToolStatus)] = [
        (.read, "src/a.rs:9", .completed), (.edit, "src/b.rs", .completed),
        (.execute, "src/a.rs:9", .completed), (.search, "src/a.rs", .completed),
        (.read, "", .completed), (.read, "a.rs", .completed), (.edit, "/src/a.rs", .completed),
        (.read, capped, .completed), (.read, "src/a.rs", .running), (.edit, "src/b.rs", .failed),
    ]
    let items = steps.enumerated().map { index, step in
        BNItem.with {
            $0.itemID = "\(index)"
            $0.kind = .toolCall
            $0.name = "src/fallback.rs"
            $0.inputJson = #"{"file_path":"src/other.rs","command":"src/a.rs"}"#
            $0.output = "[[src/a.rs]]"
            ($0.toolKind, $0.title, $0.status) = step
        }
    }
    guard case .tools(let tools) = a3232Rows(items).first, case .tools(let ordinary) = a3232Rows(items, files: false).first else {
        Issue.record("Expected tool group")
        return
    }
    #expect(tools.lines.count == items.count)
    #expect(tools.lines.compactMap(\.fileReference) == ["src/a.rs:9", "src/b.rs"])
    #expect(ordinary.lines.compactMap(\.fileReference).isEmpty)
}

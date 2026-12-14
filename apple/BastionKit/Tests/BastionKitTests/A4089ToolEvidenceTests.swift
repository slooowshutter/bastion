import BastionKit
import Foundation
import Testing

private func a4089Tool(_ kind: BNToolKind = .edit, id: String = "step") -> BNItem {
    .with {
        $0.kind = .toolCall
        $0.itemID = id
        $0.toolKind = kind
        $0.status = .completed
        $0.name = kind == .edit ? "Edit" : "Read"
        $0.title = "src/File.swift"
        $0.inputJson = kind == .edit
            ? #"{"file_path":"src/File.swift","old_string":"a","new_string":"b"}"#
            : #"{"file_path":"src/File.swift"}"#
        $0.output = kind == .edit ? "updated" : "1→b"
    }
}

private func a4089Entry(_ item: BNItem, turn: String = "turn") -> ChatEntry {
    ChatEntry(id: item.itemID, turnID: turn, tsMs: 1, body: .item(item))
}

private func a4089Lines(_ entries: [ChatEntry], links: Bool = true) -> [ToolLine] {
    var state = ChatState()
    state.entries = entries
    let rows = ChatRows.make(state, nestedRuns: [], timeZone: .gmt, locale: .current, agents: [], fileReferences: links)
    return rows.flatMap { row -> [ToolLine] in
        if case .tools(let group) = row { return group.lines }
        return []
    }
}

@Test func a4089_committedEditsAndReadsKeepTheirOwnCountsAndTypedTitles() throws {
    let edit = a4089Entry(a4089Tool())
    let read = a4089Entry(a4089Tool(.read, id: "read"))
    let lines = a4089Lines([edit, read])
    try #require(lines.count == 2)
    #expect(lines.map(\.fileReference) == ["src/File.swift", "src/File.swift"])
    #expect(lines[0].editCount?.added == 1 && lines[0].editCount?.removed == 1)
    #expect(lines[1].recordedResult == "line 1" && lines[1].editCount == nil)
    let plain = try #require(a4089Lines([edit], links: false).first)
    #expect(plain.fileReference == nil && plain.editCount == lines[0].editCount)
    var title = a4089Tool(.read)
    title.inputJson = ""
    title.title = "src/File.swift:4"
    #expect(a4089Lines([a4089Entry(title)]).first?.fileReference == title.title)
}

@Test func a4089_duplicateAndConflictingClaimsSuppressOnlyTheAmbiguousSteps() throws {
    let edit = a4089Entry(a4089Tool())
    let separate = a4089Entry(a4089Tool(.read, id: "separate"))
    var hidden = a4089Tool(.read)
    hidden.redacted = true
    var split = a4089Entry(hidden)
    split.id = "different"
    var inverse = a4089Entry(a4089Tool(.read, id: "different"))
    inverse.id = edit.id
    for pair in [[edit, edit], [edit, a4089Entry(a4089Tool(), turn: "later")], [edit, split], [split, edit], [inverse, edit]] {
        let rows = a4089Lines(pair + [separate])
        try #require(rows.count == 3)
        #expect(rows.prefix(2).allSatisfy { $0.editCount == nil && $0.fileReference == nil && $0.recordedResult == nil })
        #expect(rows[2].recordedResult == "line 1" && rows[2].fileReference == "src/File.swift")
    }
}

@Test func a4089_uncommittedAndCutStepsKeepTheirTextWithoutAFileActionOrEditCount() throws {
    let changes: [(inout BNItem) -> Void] = [
        { $0.redacted = true }, { $0.synthetic = true }, { $0.inputCut = true }, { $0.textCut = true },
        { $0.outputCut = true }, { $0.inputJson = #"{ "cut": true }"# },
    ]
    for kind in [BNToolKind.read, .edit] {
        let item = a4089Tool(kind)
        for change in changes {
            var changed = item
            change(&changed)
            let line = try #require(a4089Lines([a4089Entry(changed)]).first)
            #expect(line.fileReference == nil && line.editCount == nil)
            #expect(line.status == .done && line.name == changed.title && line.inputJSON == changed.inputJson)
            #expect(line.output == changed.output && line.outputCut == changed.outputCut)
        }
        var streaming = a4089Entry(item)
        streaming.isStreaming = true
        var different = a4089Entry(a4089Tool(kind, id: "café"))
        different.id = "cafe\u{301}"
        for entry in [streaming, different, a4089Entry(item, turn: ""), a4089Entry(a4089Tool(kind, id: ""))] {
            let line = try #require(a4089Lines([entry]).first)
            #expect(line.fileReference == nil && line.editCount == nil)
        }
    }
}

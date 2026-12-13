import BastionKit
import Foundation
import Testing

private func a3574Call(_ json: String, tool: String = "Edit") -> BNItem {
    BNItem.with {
        $0.itemID = "edit"
        $0.kind = .toolCall
        $0.name = tool
        $0.title = "src/file.swift"
        $0.toolKind = .edit
        $0.status = .completed
        $0.inputJson = json
    }
}

private func a3574Line(_ item: BNItem, streaming: Bool = false) throws -> ToolLine {
    var state = ChatState()
    var entry = ChatEntry(id: item.itemID, turnID: "turn", tsMs: 1, body: .item(item))
    entry.isStreaming = streaming
    state.entries = [entry]
    return try a3574Line(in: state)
}

private func a3574Line(in state: ChatState) throws -> ToolLine {
    let rows = ChatRows.make(state, nestedRuns: [], timeZone: .gmt, locale: .current, agents: [], fileReferences: true)
    let tools = rows.compactMap { if case .tools(let tools) = $0 { tools } else { nil } }
    return try #require(tools.first?.lines.first)
}

private func a3574Edit(_ old: String, _ new: String) throws -> BNItem {
    let json = try JSONSerialization.data(withJSONObject: ["file_path": "src/file.swift", "old_string": old, "new_string": new, "replace_all": false])
    return a3574Call(String(decoding: json, as: UTF8.self))
}

private func a3574Patch(_ changes: [[String: String]]) throws -> BNItem {
    let json = try JSONSerialization.data(withJSONObject: ["changes": changes])
    return a3574Call(String(decoding: json, as: UTF8.self), tool: "apply_patch")
}

@Test func a3574_replacementCountsOnlyChangedLinesAndKeepsTheFileReference() throws {
    let edit = try a3574Edit("head\r\n🌗\r\nsame\r\nold\r\nend", "head\r\n🌕\r\nsame\r\nnew\r\nextra\r\nend")
    let line = try a3574Line(edit)
    let count = try #require(line.editCount)
    #expect(line.fileReference == "src/file.swift")
    #expect(line.verb == "Edited" && line.status == .done)
    #expect(count.added == 3 && count.removed == 2)
    #expect(count.addedText == "+3" && count.removedText == "−2")
    #expect(count.accessibilityLabel == "Changes in this edit, 3 lines added, 2 lines removed")
}

@Test func a3574_replacementHandlesEmptyLinesFinalNewlinesAndUnicodeBytes() throws {
    let cases = [("", "\n\n", 2, 0), ("one\ntwo", "", 0, 2), ("café", "cafe\u{301}", 1, 1),
                 ("text", "text\n", 1, 1), ("ab\nc\nab\n", "ab\nab\nc\n", 1, 1)]
    for (old, new, added, removed) in cases {
        let count = try #require(try a3574Line(a3574Edit(old, new)).editCount)
        #expect(count.added == UInt64(added) && count.removed == UInt64(removed))
    }
}

@Test func a3574_declinesUnknownOrAmbiguousReplacementShapes() throws {
    for json in [
        "", "{", "[]", #"{"old_string":"a","new_string":"b"}"#, #"{"file_path":"f","old_string":"a","new_string":"a"}"#,
        #"{"file_path":"f","old_string":"a","new_string":4}"#, #"{"file_path":"f","old_string":"a","new_string":"b","replace_all":true}"#,
        #"{"file_path":"f","old_string":"a","new_string":"b","replace_all":0}"#, #"{"file_path":"f","old_string":"a","new_string":"b","count":3}"#
    ] {
        #expect(try a3574Line(a3574Call(json)).editCount == nil)
    }
    var edit = try a3574Edit("before", "after")
    edit.name = "Write"
    #expect(try a3574Line(edit).editCount == nil)
    edit.name = "Edit"
    edit.toolKind = .read
    #expect(try a3574Line(edit).editCount == nil)
}

@Test func a3574_requiresAnUncutStoredSuccessfulCall() throws {
    let edit = try a3574Edit("before", "after")
    for status in BNToolStatus.allCases where status != .completed {
        var item = edit
        item.status = status
        #expect(try a3574Line(item).editCount == nil)
    }
    for key in [\BNItem.inputCut, \BNItem.outputCut, \BNItem.textCut, \BNItem.redacted] {
        var item = edit
        item[keyPath: key] = true
        #expect(try a3574Line(item).editCount == nil)
    }
    #expect(try a3574Line(edit, streaming: true).editCount == nil)
}

@Test func a3574_validatesEveryHunkAndAllFilesBeforeDisplayingATotal() throws {
    let patch = try a3574Patch([
        ["kind": "add", "path": "new", "diff": "@@ -0,0 +1 @@\r\n+📌\r\n"],
        ["kind": "delete", "path": "old", "diff": "@@ -1 +0,0 @@\n-π\n\\ No newline at end of file\n"],
        ["kind": "update", "path": "a", "move_path": "b",
         "diff": "--- a/a\n+++ b/b\n@@ -1,2 +1,3 @@\n context\n-a\n+b\n+c\n@@ -6 +7 @@ fn\n-d\n+e\n\\ No newline at end of file"],
    ])
    let count = try #require(try a3574Line(patch).editCount)
    #expect(count.added == 4 && count.removed == 3)
}

@Test func a3574_patchWithMalformedOrIncompleteHunksNeverShowsPartialTotals() throws {
    let valid = ["kind": "update", "path": "good", "diff": "@@ -1 +1 @@\n-a\n+b\n"]
    for diff in [
        "", "not a patch", "@@ -1 +1 @@\n-old", "@@ -1 +1 @@\n-a\n+b\n+extra", "@@ -1 +1 @@\n-a\n+b\nunrecognized",
        "@@ -0 +0 @@\n-a\n+b", "@@ -1 +1 @@\n-a\n+b\n@@ -1 +1 @@\n-c\n+d", "@@ -1 +1 @@\n-a\n+b\n\\ invalid",
        "@@ -1 +1 @@\n-a\n+b\n@@ -3 +3 @@", "@@ -\(Int.max) +1 @@\n-a\n+b", "@@ -1 +1,\(Int.max)9 @@\n-a\n+b"
    ] {
        let item = try a3574Patch([valid, ["kind": "update", "path": "bad", "diff": diff]])
        #expect(try a3574Line(item).editCount == nil)
    }
    for changes in [[], [valid, valid], [["kind": "unknown", "path": "bad", "diff": "@@ -1 +1 @@\n-a\n+b"]],
                    [["kind": "add", "path": "bad", "diff": "@@ -1 +1 @@\n-a\n+b"]]] {
        #expect(try a3574Line(a3574Patch(changes)).editCount == nil)
    }
}

@Test func a3574_retainsOnlyCompleteInputWhenCodexCompletesWithoutRepeatingIt() throws {
    for cut in [true, false] {
        var state = ChatState()
        var patch = try a3574Patch([["kind": "update", "path": "file", "diff": "@@ -1 +1 @@\n-a\n+b"]])
        patch.status = .running
        patch.inputCut = cut
        var event = BNAgentEvent.with {
            $0.turnID = "turn"
            $0.itemID = patch.itemID
            $0.seq = 1
            $0.body = .itemCompleted(.with { $0.item = patch })
        }
        ChatStore.apply(&state, event)
        #expect(try a3574Line(in: state).editCount == nil)
        patch.status = .completed
        patch.inputJson = ""
        patch.inputCut = false
        event.seq = 2
        event.body = .itemUpdated(.with { $0.item = patch })
        ChatStore.apply(&state, event)
        let count = try a3574Line(in: state).editCount
        #expect(cut ? count == nil : count?.added == 1 && count?.removed == 1)
    }
}

@Test func a3574_boundsLargePayloadsAndRepeatedLineMatches() throws {
    let old = String(repeating: "a\n", count: 10_000)
    let new = String(repeating: "b\n", count: 10_000)
    let count = try #require(try a3574Line(a3574Edit(old, new)).editCount)
    #expect(count.addedText == "+10k" && count.removedText == "−10k")
    #expect(count.accessibilityLabel == "Changes in this edit, 10000 lines added, 10000 lines removed")
    #expect(try a3574Line(a3574Edit("x\n" + old + "x", "y\n" + old + "y")).editCount == nil)
    let excess = String(repeating: "a", count: Limits.toolInputEventMaxBytes)
    #expect(try a3574Line(a3574Edit("before", excess)).editCount == nil)
}

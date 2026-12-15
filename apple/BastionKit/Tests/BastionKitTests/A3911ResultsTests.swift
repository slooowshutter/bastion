import Foundation
import Testing

@testable import BastionKit

private func a3911Read(_ output: String) -> BNItem {
    .with {
        $0.itemID = "lookup"
        $0.kind = .toolCall
        $0.toolKind = .read
        $0.name = "Read"
        $0.inputJson = #"{"file_path":"file","offset":12,"limit":100}"#
        $0.output = output
        $0.status = .completed
    }
}

private func a3911Lines(_ item: BNItem, duplicate: Bool = false) -> [ToolLine] {
    var state = ChatState()
    let entry = ChatEntry(id: item.itemID, turnID: "turn", tsMs: 1, body: .item(item))
    state.entries = duplicate ? [entry, entry] : [entry]
    return ChatRows.make(state, timeZone: .gmt, locale: .current).flatMap { row -> [ToolLine] in
        if case .tools(let tools) = row { return tools.lines }
        return []
    }
}

@Test func a3911_rangeUsesReturnedNumbersEvenWhenFewerThanRequested() throws {
    let item = a3911Read("  12→start\r\n  13→end\r\n")
    let actual = try #require(a3911Lines(item).first)
    #expect(actual.recordedResult == "lines 12–13")
    #expect(actual.output == item.output)
    #expect(a3911Lines(a3911Read("12\tsingle")).first?.recordedResult == "line 12")
    let duplicate = a3911Lines(item, duplicate: true)
    #expect(duplicate.count == 2 && duplicate.allSatisfy { $0.recordedResult == nil })
}

@Test func a3911_untrustedCallsAndGapsHaveNoOutcome() {
    for output in ["12→a\n14→b", "1→a\n1→a", "1→a\n\n2→b", "0→zero", "1→a\nnote",
                   "a\nb", "", "18446744073709551616→large", "12→password:"] {
        #expect(a3911Lines(a3911Read(output)).first?.recordedResult == nil)
    }
    let changes: [(inout BNItem) -> Void] = [
        { $0.status = .running }, { $0.status = .failed }, { $0.status = .cancelled },
        { $0.inputCut = true }, { $0.outputCut = true }, { $0.textCut = true }, { $0.redacted = true },
        { $0.inputJson = "{}" }, { $0.inputJson = "{" }, { $0.inputJson = #"{"file_path":"file","cut":true}"# },
        { $0.name = "AnotherTool" }, { $0.toolKind = .search },
    ]
    for change in changes {
        var item = a3911Read("12→start")
        change(&item)
        #expect(a3911Lines(item).allSatisfy { $0.recordedResult == nil })
    }
}

@Test func a3911_searchDistinguishesTheReportedUnitAndIgnoresContextLines() {
    var item = a3911Read("")
    item.name = "Grep"
    item.toolKind = .search
    item.inputJson = #"{"pattern":"needle"}"#
    for (output, result) in [("Found 2 files\nOne\nTwo", "2 files"), ("Found 1 match", "1 hit"),
                             ("Found 6 matches\ncontent", "6 hits"), ("No matches found", "0 hits")] {
        item.output = output
        #expect(a3911Lines(item).first?.recordedResult == result)
    }
    for output in ["line 1\nline 2", "some log\nFound 1 match", "Found 9 lines", "Found 2 files, truncated"] {
        item.output = output
        #expect(a3911Lines(item).first?.recordedResult == nil)
    }
}

@Test func a3911_reportsOnlyACompleteSingleTestSummaryForTheRightRunner() {
    let swift = "✔ Test run with 14 tests in 0 suites passed after 0.125 seconds."
    let cargo = "test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 1 filtered out; finished in 0.01s"
    var item = a3911Read(swift)
    item.name = "Bash"
    item.toolKind = .execute
    item.inputJson = #"{"command":"swift test --filter a3911_"}"#
    #expect(a3911Lines(item).first?.recordedResult == "14 passed")
    for output in [cargo, "14 passed", swift + "\n" + swift, swift + "\nerror"] {
        item.output = output
        #expect(a3911Lines(item).first?.recordedResult == nil)
    }
    item.name = "shell"
    item.inputJson = #"{"command":"cargo test -p unit"}"#
    item.output = cargo + "\n\n"
    #expect(a3911Lines(item).first?.recordedResult == "1 passed")
    item.inputJson = #"{"command":"cargo test && echo text"}"#
    #expect(a3911Lines(item).first?.recordedResult == nil)
}

import BastionKit
import Foundation
import Testing

private func a4102Lines(_ state: ChatState) -> [ToolLine] {
    ChatRows.make(state, timeZone: .gmt, locale: .current).flatMap { row -> [ToolLine] in
        if case .tools(let tools) = row { return tools.lines }
        return []
    }
}

private func a4102Result(_ item: BNItem, duplicate: Bool = false) -> String? {
    let entry = ChatEntry(id: item.itemID, turnID: "one", tsMs: 1, body: .item(item))
    var state = ChatState()
    state.entries = duplicate ? [entry, entry] : [entry]
    return a4102Lines(state).first?.recordedResult
}

private func a4102Run() throws -> BNItem {
    let entry = try #require(ChatSamples.reference().entries.first { $0.id == "tool-5" })
    guard case .item(let item) = entry.body else { throw CocoaError(.coderReadCorrupt) }
    return item
}

@Test func a4102_bothScoringSamplesReportTheVerifiedTestCount() throws {
    let full = try #require(a4102Lines(ChatSamples.reference()).first { $0.id == "tool-5" })
    let single = try #require(a4102Lines(ChatSamples.long(messages: 2)).first { $0.id == "long-1-c" })
    #expect(full.recordedResult == "14 passed" && full.recordedDuration != nil)
    #expect(single.recordedResult == "14 passed" && single.recordedDuration == nil)
    var run = try a4102Run()
    run.name = "shell"
    run.inputJson = #"{"command":"npm test"}"#
    #expect(a4102Result(run) == nil)
    run.output = run.output.replacingOccurrences(of: " lib/scoring", with: "") + "\n"
    #expect(a4102Result(run) == "14 passed")
    run.output = "1 passed"
    #expect(a4102Result(run) == "1 passed")
}

@Test func a4102_rejectsUnmatchedCommandsFailuresAndUnreliableCalls() throws {
    let original = try a4102Run()
    for command in ["npm test || true", "npm test && npm test", "npm test -- --watch", "npm test -- a b",
                    "npm test -- ../other", "npm run test", "npm test; echo done", "npm test -- $(pwd)"] {
        var item = original
        item.inputJson = #"{"command":"\#(command)"}"#
        item.output = "14 passed"
        #expect(a4102Result(item) == nil)
    }
    let changes: [(inout BNItem) -> Void] = [
        { $0.status = .failed }, { $0.status = .running }, { $0.outputCut = true },
        { $0.redacted = true }, { $0.synthetic = true }, { $0.inputCut = true }, { $0.textCut = true },
        { $0.name = "Other" }, { $0.inputJson = #"{"command":"npm test -- lib/scoring","cut":true}"# },
    ]
    for change in changes {
        var item = original
        change(&item)
        #expect(a4102Result(item) == nil)
    }
    #expect(a4102Result(original, duplicate: true) == nil)
}

@Test func a4102_rejectsAmbiguousCountsAndMalformedVitestReports() throws {
    var item = try a4102Run()
    let report = item.output
    for mismatch in ["0 passed", "18446744073709551616 passed", "14 passed\n1 failed", "14 passed\n14 passed",
                     report + "\n" + report, "failed\n" + report, report + "\nignored",
                     report.replacingOccurrences(of: "vitest", with: "jest"),
                     report.replacingOccurrences(of: "lib/scoring", with: "lib/other"),
                     report.replacingOccurrences(of: "(14)", with: "(15)"),
                     report.replacingOccurrences(of: "(2)", with: "(3)"),
                     report.replacingOccurrences(of: "14 passed (14)", with: "1 passed (1)"),
                     report.replacingOccurrences(of: "14 passed", with: "14 failed"),
                     report.replacingOccurrences(of: "3.1s", with: "-1s"),
                     report.replacingOccurrences(of: "3.1s", with: "3xs")] {
        item.output = mismatch
        #expect(a4102Result(item) == nil)
    }
}

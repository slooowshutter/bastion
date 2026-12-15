import Foundation
import Testing
@testable import BastionKit

private let chart4190 = ".context/artifacts/chart.html"
private let table4190 = ".context/artifacts/table.html"

@Test func a4190_onlyVisibleLiteralPathsInAssistantProseAreCandidates() {
    let reply = """
        An overview in `\(chart4190)` and the [table](\(table4190)).

        * [Overview](\(chart4190))
        * Another copy of `\(table4190)`
        """
    #expect(WorkspaceArtifact.references(in: reply) == [chart4190, table4190])
    #expect(WorkspaceArtifact.references(in: "[[\(table4190)]]") == [table4190])
    let unrelated = [
        "> `\(chart4190)`", "```\n\(chart4190)\n```", "~~`\(chart4190)`~~",
        "[guide](https://example.invalid/\(chart4190))", "![image](\(chart4190))", "\(chart4190)",
        "`.context/artifacts/../elsewhere.html`", "`.context/artifacts/a%2Fb.html`",
        "`.context/artifacts/sales.html?other.html`", "`/\(chart4190)`", "`.context/artifacts/nested/a.html`"
    ]
    for example in unrelated { #expect(WorkspaceArtifact.references(in: example).isEmpty) }
    let linked = InlineRun(chart4190, style: .code, link: "https://example.invalid")
    #expect(WorkspaceArtifact.references(in: .paragraph([linked])).isEmpty)
}

@MainActor private final class Pages4190 {
    var names = [chart4190, table4190]
    var cut = false
    var live = true
    var reads: [String] = []

    func make() -> WorkspaceArtifactReader {
        WorkspaceArtifactReader(window: RGB(red: 240, green: 240, blue: 240), list: {
            .init(paths: self.names, incomplete: self.cut)
        }, read: { path in
            self.reads.append(path)
            throw ConnectionError.stopped
        }, current: { self.live })
    }
}

@MainActor @Test func a4190_onlyTheClickedFileMayBeReadAndBackDoesNotReopenIt() async {
    let source = Pages4190()
    let ordinary = source.make()
    ordinary.load()
    await ordinary.task?.value
    #expect(source.reads.isEmpty && ordinary.atList)
    let reader = source.make()
    reader.load(opening: table4190)
    while let task = reader.task { await task.value }
    #expect(reader.path == table4190 && source.reads == [table4190])
    reader.back()
    #expect(reader.path == nil && reader.atList)
    reader.load()
    await reader.task?.value
    #expect(source.reads == [table4190])
}

@MainActor @Test func a4190_missingDuplicateIncompleteAndRetiredListingsNeverOpenSomethingElse() async {
    let source = Pages4190()
    let first = ".context/artifacts/café.html"
    let second = ".context/artifacts/cafe\u{301}.html"
    for names in [[chart4190], [first, first], [second], [second, first], [first]] {
        source.names = names
        source.cut = names.count == 1 && names[0].utf8.elementsEqual(first.utf8)
        let reader = source.make()
        reader.load(opening: first)
        while let task = reader.task { await task.value }
        #expect(reader.path == nil && reader.referenceUnavailable && reader.atList)
    }
    source.cut = false
    let stale = source.make()
    stale.load(opening: first)
    source.live = false
    await stale.task?.value
    #expect(stale.path == nil && !stale.active && source.reads.isEmpty)
}

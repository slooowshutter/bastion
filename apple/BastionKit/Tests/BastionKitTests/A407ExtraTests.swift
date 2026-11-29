import Foundation
import Testing

@testable import BastionKit

private func chat(_ id: String, parent: String = "") -> BNChat {
    var chat = BNChat()
    chat.chatID = id
    chat.parentChatID = parent
    return chat
}

@Test func a407_extraCycleAndSelfParentAreKept() {
    let rows = NestedRuns.ordered([chat("a", parent: "b"), chat("b", parent: "a"), chat("s", parent: "s"), chat("z")])
    #expect(Set(rows.map(\.chat.chatID)) == ["a", "b", "s", "z"])
    #expect(rows.count == 4)
}

@Test func a407_extraNestedUnderOrphanKeepsOrder() {
    let rows = NestedRuns.ordered([chat("n", parent: "gone"), chat("k1", parent: "n"), chat("k2", parent: "n")])
    #expect(rows.map(\.chat.chatID) == ["n", "k1", "k2"])
    #expect(rows.map(\.depth) == [0, 1, 1])
    #expect(rows.map(\.orphan) == [true, false, false])
}

@Test func a407_extraRowWithEmptyAgentKeepsTitle() {
    var run = BNNestedRun()
    run.chatID = "c1"
    run.title = "T"
    #expect(NestedRuns.row(run).chatID == "c1")
}

import Testing
@testable import BastionKit

@Test func a4804_quietOnlyCollapsesConfirmedRoutineSuccesses() {
    var state = ChatState()
    let turn = BastionID.make()
    let tool = BNItem.with { $0.itemID = "read"; $0.kind = .toolCall; $0.status = .completed; $0.toolKind = .read }
    let failed = BNItem.with { $0.itemID = "fail"; $0.kind = .toolCall; $0.status = .failed; $0.toolKind = .read }
    let approval = BNItem.with { $0.itemID = "permission"; $0.kind = .toolCall; $0.status = .awaitingApproval; $0.toolKind = .execute }
    let answer = BNItem.with { $0.itemID = "answer"; $0.kind = .assistantText }
    for item in [tool, failed, approval, answer] {
        state.entries.append(ChatEntry(id: item.itemID, turnID: turn, tsMs: 1, body: .item(item)))
    }
    #expect(!QuietChief(state).hides("read"))
    var completed = ChatTurn()
    completed.completed = .with { $0.status = .completed }
    state.entries.append(ChatEntry(id: "turn-" + turn, turnID: turn, tsMs: 2, body: .turn(completed)))
    let quiet = QuietChief(state)
    #expect(quiet.hides("read"))
    #expect(!quiet.hides("fail"))
    #expect(!quiet.hides("permission"))
    #expect(!quiet.hides("answer"))
    #expect(!quiet.hides("missing"))
    func line(_ id: String, _ status: ToolLineStatus) -> ToolLine {
        ToolLine(id: id, verb: "Read", name: "sample", isPath: true, status: status, command: "", output: "", outputCut: false, inputJSON: "")
    }
    let mixed = ToolsRow(id: "read", gapAbove: .block, lines: [line("read", .done), line("fail", .failed)], title: "", failed: 1, running: false)
    #expect(!quiet.hides(.tools(mixed)))
    #expect(state.entries.count == 5)
}

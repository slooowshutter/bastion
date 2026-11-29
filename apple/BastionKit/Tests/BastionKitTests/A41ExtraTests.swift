import Foundation
import Testing

@testable import BastionKit

// Tests of card A41 beside the acceptance tests.

@Test func a41_checkpointZeroIsGone() {
    #expect(NoticeActions.checkpointProblem(fromMessage: "Checkpoint 0 is gone from the repository.") == .gone(n: 0))
    #expect(NoticeActions.checkpointProblem(fromMessage: "Checkpoint 4294967295 is damaged in the repository.") == .damaged(n: UInt32.max))
    #expect(NoticeActions.checkpointProblem(fromMessage: "Checkpoint 4294967296 is damaged in the repository.") == nil)
    #expect(NoticeActions.checkpointProblem(fromMessage: "Checkpoint +3 is gone from the repository.") == nil)
    #expect(NoticeActions.checkpointProblem(fromMessage: "Checkpoint  is gone from the repository.") == nil)
    #expect(NoticeActions.checkpointProblem(fromMessage: "Checkpoint 3 is lost.") == nil)
}

@Test func a41_aTimeThatWouldOverflowStillReads() {
    #expect(NoticeActions.checkNeededText(n: 1, estimatedMs: UInt64.max).hasPrefix("Checking checkpoint 1 takes about "))
    #expect(NoticeActions.checkNeededText(n: 1, estimatedMs: 59_000) == "Checking checkpoint 1 takes about 59 seconds.")
    #expect(NoticeActions.checkNeededText(n: 1, estimatedMs: 59_001) == "Checking checkpoint 1 takes about 1 minute.")
}

@Test func a41_theTextOfANoticeNeverChoosesItsButtons() {
    let context = NoticeContext(agentID: "codex", agentName: "Codex", hostName: "Home")
    // The path that the agent chose is in the text: it is never a subject.
    let buttons = NoticeActions.buttons(action: "project_config", subject: "", text: "A link: ../secret/", context: context)
    #expect(buttons.map(\.action) == [.openTerminalThere, .startAnyway])
}

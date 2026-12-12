import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func bug_theRestoreQuestionStopsWorkingWhenThereIsNoConnection() throws {
    let chat = try FixtureDock.chat(agents: true).chat
    let shown = try #require(chat.shown)
    chat.connection = { _ in nil }
    chat.part5.sheet = .checkpoint(chat: shown, model: CheckpointCheckModel(problem: .checkNeeded(n: 4, estimatedMs: 1_000)))
    chat.send(CheckpointCheckAction.checkThenRestore(n: 4))
    guard case .checkpoint(_, let model)? = chat.part5.sheet else { Issue.record("the sheet went"); return }
    #expect(!model.isWorking && !model.error.isEmpty)
}

import Testing

@testable import BastionKit

// Extra tests of card A22: the state dot of a chat and of a workspace,
// beside the acceptance tests of `A22AgentDotTests.swift`.

private func chat(_ state: BNSessionState, lastSeq: UInt64 = 0, approvals: UInt32 = 0) -> BNChat {
    var chat = BNChat()
    chat.chatID = "c1"
    chat.state = state
    chat.lastSeq = lastSeq
    chat.pendingApprovals = approvals
    return chat
}

@MainActor @Test func a22_aWorkspaceDotTakesTheStrongestOfItsChats() {
    let needs = AgentDot.of(chat: chat(.requiresAction, lastSeq: 5), seenSeq: 5, lastTurnFailed: false)
    let works = AgentDot.of(chat: chat(.running, lastSeq: 7), seenSeq: 0, lastTurnFailed: false)
    #expect(needs == .needsYou && works == .working)
    #expect(AgentDot.of(workspace: [needs, works]) == .needsYou)
    #expect(AgentDot.of(workspace: [works, .idle]) == .working)
    #expect(AgentDot.of(workspace: [.unread]) == .unread)
}

@MainActor @Test func a22_aChatNeverOpenedWithNoTurnIsIdle() {
    #expect(AgentDot.of(chat: chat(.idle, lastSeq: 0), seenSeq: 0, lastTurnFailed: false) == .idle)
    #expect(AgentDot.of(chat: chat(.exited, lastSeq: 0), seenSeq: 0, lastTurnFailed: false) == .idle)
    #expect(AgentDot.of(chat: chat(.idle, lastSeq: 4), seenSeq: 4, lastTurnFailed: false) == .idle)
}

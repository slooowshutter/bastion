import Testing

@testable import BastionKit

// Acceptance tests of card A22: the state dot of a chat and of a workspace.

private func chat(_ state: BNSessionState, lastSeq: UInt64 = 0, approvals: UInt32 = 0) -> BNChat {
    var chat = BNChat()
    chat.chatID = "c1"
    chat.state = state
    chat.lastSeq = lastSeq
    chat.pendingApprovals = approvals
    return chat
}

@Test func a22_theDotOfAChat() {
    // The agent waits for the owner: before everything else.
    #expect(AgentDot.of(chat: chat(.requiresAction, lastSeq: 9), seenSeq: 9, lastTurnFailed: false) == .needsYou)
    #expect(AgentDot.of(chat: chat(.limitWait), seenSeq: 0, lastTurnFailed: true) == .needsYou)
    // To-do 23: a chat that goes on by itself at the reset does not need the owner.
    var goesOn = chat(.limitWait, lastSeq: 9)
    goesOn.continuesAtMs = 1_794_500_000_000
    #expect(AgentDot.of(chat: goesOn, seenSeq: 9, lastTurnFailed: true) == .error)
    #expect(AgentDot.of(chat: goesOn, seenSeq: 9, lastTurnFailed: false) == .idle)
    #expect(AgentDot.of(chat: chat(.running, approvals: 1), seenSeq: 0, lastTurnFailed: false) == .needsYou)
    #expect(AgentDot.of(chat: chat(.idle, approvals: 2), seenSeq: 0, lastTurnFailed: true) == .needsYou)

    for state in [BNSessionState.starting, .running, .compacting] {
        #expect(AgentDot.of(chat: chat(state, lastSeq: 9), seenSeq: 2, lastTurnFailed: true) == .working, "\(state)")
    }

    for state in [BNSessionState.idle, .exited, .unspecified] {
        #expect(AgentDot.of(chat: chat(state, lastSeq: 9), seenSeq: 2, lastTurnFailed: true) == .error, "\(state)")
        #expect(AgentDot.of(chat: chat(state, lastSeq: 9), seenSeq: 2, lastTurnFailed: false) == .unread, "\(state)")
        #expect(AgentDot.of(chat: chat(state, lastSeq: 9), seenSeq: 9, lastTurnFailed: false) == .idle, "\(state)")
        #expect(AgentDot.of(chat: chat(state, lastSeq: 9), seenSeq: 12, lastTurnFailed: false) == .idle, "\(state)")
        #expect(AgentDot.of(chat: chat(state), seenSeq: 0, lastTurnFailed: false) == .idle, "a chat with no event is not unread")
    }
    #expect(AgentDot.of(chat: chat(.idle, lastSeq: 1), seenSeq: 0, lastTurnFailed: false) == .unread)
}

@Test func a22_theDotOfAWorkspace() {
    #expect(AgentDot.of(workspace: []) == .idle)
    #expect(AgentDot.of(workspace: [.idle, .idle]) == .idle)
    #expect(AgentDot.of(workspace: [.idle, .unread]) == .unread)
    #expect(AgentDot.of(workspace: [.unread, .error, .idle]) == .error)
    #expect(AgentDot.of(workspace: [.unread, .error, .working]) == .working)
    #expect(AgentDot.of(workspace: [.working, .unread, .needsYou, .error]) == .needsYou)
    #expect([AgentDot.needsYou, .working, .error, .unread, .idle].map(\.label) == ["Needs you", "Working", "Error", "Unread", "Idle"])
}

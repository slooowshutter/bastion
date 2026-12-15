import Foundation
import Testing
@testable import BastionKit

private func reported4133() -> BNChat {
    .with {
        $0.chatID = BastionID.make()
        $0.workspaceID = BastionID.make()
        $0.state = .idle
        $0.createdMs = 1_000
        $0.activeMs = 63_000
        $0.lastSeq = 10
        $0.lastTurn = .with {
            $0.status = .failed
            $0.seq = 9
            $0.completedMs = 62_000
        }
    }
}

@Test func a4133_outcomeIsDisplayOnlyAndKeepsRealTimingsAcrossTheWire() throws {
    var chat = reported4133()
    let unmeasured = try BNChat(serializedBytes: chat.serializedData())
    #expect(unmeasured.recordedTurnOutcome?.outcomeLine == "Failed")
    #expect(!unmeasured.lastTurn.hasDurationMs)
    #expect(AgentDot.of(chat: unmeasured, seenSeq: 10, lastTurnFailed: false) == .idle)
    chat.lastTurn.durationMs = 0
    chat.state = .exited
    let measured = try BNChat(serializedBytes: chat.serializedData())
    #expect(measured.recordedTurnOutcome?.outcomeLine == "Failed · 0s")
    chat.lastTurn.status = .completed
    chat.lastTurn.durationMs = 61_000
    #expect(chat.recordedTurnOutcome?.outcomeLine == "Finished in 1m 1s")
    chat.lastTurn.clearDurationMs()
    #expect(chat.recordedTurnOutcome?.outcomeLine == "Finished")
    chat.lastTurn.status = .interrupted
    #expect(chat.recordedTurnOutcome?.outcomeLine == "Stopped")
    chat.lastTurn.status = .maxTurns
    #expect(chat.recordedTurnOutcome?.outcomeLine == "Stopped at the turn limit")
}

@Test func a4133_activeMissingAndContradictoryOutcomesStayHidden() {
    let changes: [(inout BNChat) -> Void] = [
        { $0.clearLastTurn() }, { $0.chatID = "" }, { $0.workspaceID = " " },
        { $0.pendingApprovals = 1 }, { $0.queued = 1 }, { $0.retry = .init() }, { $0.turnStartedMs = 2_000 },
        { $0.lastTurn.status = .unspecified }, { $0.lastTurn.status = .UNRECOGNIZED(20) },
        { $0.lastTurn.seq = 0 }, { $0.lastTurn.seq = 11 },
        { $0.createdMs = 0 }, { $0.lastTurn.completedMs = 999 }, { $0.lastTurn.completedMs = 63_001 },
        { $0.state = .running }, { $0.state = .compacting }, { $0.state = .requiresAction },
        { $0.state = .starting }, { $0.state = .limitWait }, { $0.state = .unspecified }
    ]
    for change in changes {
        var chat = reported4133()
        change(&chat)
        #expect(chat.recordedTurnOutcome == nil)
    }
}

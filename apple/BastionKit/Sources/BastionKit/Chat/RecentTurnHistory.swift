import Foundation

/// Complete pairs in journal order, limited to the selected chat's latest recorded page.
public struct RecentTurnHistory: Sendable {
    public let turns: [BNRecordedTurn]
    public let hasEarlierEvents: Bool

    static func target(_ chat: BNChat) -> BNReadRecentTurns? {
        guard let source = RecentToolHistory.target(chat) else { return nil }
        return .with {
            $0.workspaceID = source.workspaceID
            $0.chatID = source.chatID
            $0.chatCreatedMs = source.chatCreatedMs
            $0.throughSeq = source.throughSeq
        }
    }

    init?(_ page: BNRecentTurns, target: BNReadRecentTurns) {
        guard page.unknownFields.data.isEmpty, page.hasTarget, page.target == target,
              page.target.unknownFields.data.isEmpty,
              page.target.workspaceID.utf8.elementsEqual(target.workspaceID.utf8),
              page.target.chatID.utf8.elementsEqual(target.chatID.utf8),
              RecentToolHistory.validPage(first: page.firstSeq, through: target.throughSeq) else { return nil }
        var previousSeq = page.firstSeq - 1
        var earliest = target.chatCreatedMs
        for turn in page.turns {
            let end = turn.outcome
            // The reported duration is independent of the two event timestamps.
            guard turn.unknownFields.data.isEmpty, turn.hasOutcome, end.unknownFields.data.isEmpty,
                  turn.startedSeq > previousSeq, end.seq > turn.startedSeq, end.seq <= target.throughSeq,
                  turn.startedMs >= earliest, end.completedMs >= turn.startedMs,
                  BranchHistory.validTime(end.completedMs), end.outcomeLine != nil else { return nil }
            previousSeq = end.seq
            earliest = end.completedMs
        }
        turns = page.turns
        hasEarlierEvents = page.firstSeq > 1
    }
}

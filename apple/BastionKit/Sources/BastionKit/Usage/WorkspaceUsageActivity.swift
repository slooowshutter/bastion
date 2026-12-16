import Foundation

/// Current chat signals beside a report. A running chat may have no recorded cost yet.
public struct WorkspaceUsageActivity: Equatable, Sendable {
    public let running: Int
    public let failed: Int

    public static func index(
        work: WorkState, interval: Range<UInt64>, hostNow: Date, allows: (BNChat) -> Bool
    ) -> [String: Self] {
        guard hostNow < .distantFuture, Date(timeIntervalSince1970: Double(interval.upperBound) / 1000) <= hostNow
        else { return [:] }
        let projects = Dictionary(grouping: work.projects, by: \.projectID)
        let spaces = Dictionary(grouping: work.workspaces, by: \.workspaceID).compactMapValues { rows -> BNWorkspace? in
            guard rows.count == 1, let space = rows.first,
                  WorkspaceTurnReport.valid(space.workspaceID, fromMs: interval.lowerBound, toMs: interval.upperBound),
                  space.state == .ready, space.archivedMs == 0, space.createdMs < interval.upperBound,
                  space.movedMs == 0, space.moveID.isEmpty, space.movedToHostID.isEmpty,
                  BastionID.isValid(space.projectID), let owners = projects[space.projectID], owners.count == 1,
                  let owner = owners.first, owner.createdMs > 0, owner.createdMs <= space.createdMs, !owner.chief,
                  work.chief.home?.workspaceID != space.workspaceID, work.chief.home?.projectID != owner.projectID
            else { return nil }
            return space
        }
        var counts: [String: (running: Int, failed: Int)] = [:]
        for rows in Dictionary(grouping: work.chats, by: \.chatID).values {
            guard rows.count == 1, let chat = rows.first, BastionID.isValid(chat.chatID),
                  let space = spaces[chat.workspaceID], chat.parentChatID.isEmpty, chat.createdMs >= space.createdMs,
                  chat.resetsAtMs == 0, chat.continuesAtMs == 0, !chat.hasRetry,
                  Date(timeIntervalSince1970: Double(chat.activeMs) / 1000) <= hostNow, allows(chat) else { continue }
            if chat.runningTurnStart(hostNow: hostNow) != nil, interval.contains(chat.turnStartedMs),
               !chat.hasLastTurn, !chat.hasFailureSetAside,
               AgentDot.of(chat: chat, seenSeq: chat.lastSeq, lastTurnFailed: false) == .working {
                counts[space.workspaceID, default: (0, 0)].running += 1
            } else if let turn = chat.recordedTurnOutcome, turn.status == .failed,
                      interval.contains(turn.completedMs), !chat.failureIsSetAside {
                counts[space.workspaceID, default: (0, 0)].failed += 1
            }
        }
        return counts.mapValues { Self(running: $0.running, failed: $0.failed) }
    }
}

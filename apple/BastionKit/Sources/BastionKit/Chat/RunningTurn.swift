import Foundation

extension BNChat {
    /// This is host time. A wait during the turn counts towards elapsed time.
    public func runningTurnStart(hostNow: Date) -> Date? {
        guard state == .running, pendingApprovals == 0, lastSeq > 0, hasTurnStartedMs,
              ChatToolAccess.validID(chatID), ChatToolAccess.validID(workspaceID),
              createdMs > 0, turnStartedMs >= createdMs, activeMs >= turnStartedMs,
              hostNow < .distantFuture else { return nil }
        let start = Date(timeIntervalSince1970: Double(turnStartedMs) / 1000)
        return start <= hostNow ? start : nil
    }
}

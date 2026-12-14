import Foundation

extension BNChat {
    private var supportedFailure: Bool {
        hasFailureSetAside && recordedTurnOutcome?.status == .failed && parentChatID.isEmpty
            && resetsAtMs == 0 && continuesAtMs == 0
            && BastionID.isValid(chatID) && BastionID.isValid(workspaceID)
    }

    public var canSetFailureAside: Bool { supportedFailure && !failureSetAside }

    public var failureIsSetAside: Bool { supportedFailure && failureSetAside }

    /// A passive summary for chat lists. Active sessions and pending answers take precedence.
    public var recordedTurnOutcome: BNChatTurnOutcome? {
        guard hasLastTurn, state == .idle || state == .exited,
              pendingApprovals == 0, queued == 0, !hasRetry, !hasTurnStartedMs,
              ChatToolAccess.validID(chatID), ChatToolAccess.validID(workspaceID),
              lastTurn.seq > 0, lastTurn.seq <= lastSeq,
              createdMs > 0, createdMs <= lastTurn.completedMs, lastTurn.completedMs <= activeMs,
              lastTurn.outcomeLabel != nil else { return nil }
        return lastTurn
    }
}

extension BNChatTurnOutcome {
    fileprivate var outcomeLabel: String? {
        switch status {
        case .completed: "Finished"
        case .failed: "Failed"
        case .interrupted: "Stopped"
        case .maxTurns: "Stopped at the turn limit"
        case .unspecified, .UNRECOGNIZED: nil
        }
    }

    public var outcomeLine: String? {
        guard let label = outcomeLabel else { return nil }
        guard hasDurationMs else { return label }
        let duration = ChatRows.duration(durationMs)
        return status == .completed ? "Finished in \(duration)" : "\(label) · \(duration)"
    }
}

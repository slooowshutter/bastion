// Card A22. What the agent of a chat does, as the one dot that the chat
// tabs and the rail show. CONTRACTS-3.md section 6.1.

/// The state of a chat, or of all the chats of a workspace, for the owner.
public enum AgentDot: String, Equatable, Sendable {
    /// The agent waits for the owner: an approval, or a limit.
    case needsYou
    /// A turn runs.
    case working
    /// The last turn failed.
    case error
    /// The chat has events that the owner did not see.
    case unread
    case idle

    /// The word for the state, for a tooltip and for accessibility.
    public var label: String {
        switch self {
        case .needsYou: "Needs you"
        case .working: "Working"
        case .error: "Error"
        case .unread: "Unread"
        case .idle: "Idle"
        }
    }

    /// The dot of one chat. A pure function of its arguments: no clock and
    /// no stored value. The first of these that fits:
    /// 1. `.needsYou`: `chat.pending_approvals` is above 0, or the state
    ///    is `requiresAction`, or `limitWait` with no `continues_at_ms`
    ///    (a chat that goes on by itself at the reset does not need him,
    ///    to-do 23).
    /// 2. `.working`: the state is `starting`, `running` or `compacting`.
    /// 3. `.error`: `lastTurnFailed` is true.
    /// 4. `.unread`: `chat.last_seq` is above `seenSeq` and above 0.
    /// 5. `.idle`.
    ///
    /// - Parameters:
    ///   - seenSeq: `last_seq` of the chat when the owner last looked at
    ///     it. 0: he never opened it.
    ///   - lastTurnFailed: the newest turn of the chat ended with the
    ///     status `failed`.
    public static func of(chat: BNChat, seenSeq: UInt64, lastTurnFailed: Bool) -> AgentDot {
        if chat.pendingApprovals > 0 || chat.state == .requiresAction || (chat.state == .limitWait && chat.continuesAtMs == 0) {
            return .needsYou
        }
        switch chat.state {
        case .starting, .running, .compacting:
            return .working
        default:
            break
        }
        if lastTurnFailed {
            return .error
        }
        if chat.lastSeq > seenSeq && chat.lastSeq > 0 {
            return .unread
        }
        return .idle
    }

    /// The dot of a workspace, from the dots of its chats: the first of
    /// `.needsYou`, `.working`, `.error`, `.unread` that one of them has.
    /// Else, and with no chat, `.idle`.
    public static func of(workspace: [AgentDot]) -> AgentDot {
        for candidate in [AgentDot.needsYou, .working, .error, .unread] where workspace.contains(candidate) {
            return candidate
        }
        return .idle
    }
}

import Foundation

// Card A31. Which notifications a change of the chat dots gives, and which
// chat "next unread" shows. Pure: no notification center, no clock and no
// stored value. CONTRACTS-6.md section 8. The thin part that posts is
// `Notifier` in the Mac app.

/// One chat as the rail knows it.
public struct ChatDotInfo: Equatable, Sendable, Identifiable {
    /// The chat ID.
    public var id: String
    public var workspaceID: String
    /// The name of the workspace. Empty: "New workspace" is written.
    public var workspaceName: String
    /// `Chat.title`. Empty: "New chat" is written.
    public var chatTitle: String
    public var dot: AgentDot
    /// The name of the tool of the oldest approval that waits ("Bash").
    /// Empty: none waits, or the chat waits at a limit.
    public var approvalTool: String

    public init(id: String, workspaceID: String, workspaceName: String, chatTitle: String, dot: AgentDot, approvalTool: String = "") {
        self.id = id
        self.workspaceID = workspaceID
        self.workspaceName = workspaceName
        self.chatTitle = chatTitle
        self.dot = dot
        self.approvalTool = approvalTool
    }
}

/// One notification of macOS.
public struct ChatNotification: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case needsYou, finished, failed
    }

    /// A click on the notification shows this chat of this workspace.
    public var chatID: String
    public var workspaceID: String
    public var kind: Kind
    public var title: String
    public var body: String

    public init(chatID: String, workspaceID: String, kind: Kind, title: String, body: String) {
        self.chatID = chatID
        self.workspaceID = workspaceID
        self.kind = kind
        self.title = title
        self.body = body
    }
}

public enum NotifyRule {
    /// The notifications of one change of the dots, in the order of `current`.
    ///
    /// - Parameters:
    ///   - previous: the dot of each chat (by chat ID) before the change.
    ///     `nil`: there is no "before" (the first snapshot after a start
    ///     of the app or after a reconnect): the answer is empty.
    ///   - current: every chat now.
    ///   - onScreenChatID: the chat that the window shows. `nil`: none.
    ///   - appActive: the app is the active app of the Mac.
    ///   - lastNotified: when each chat (by chat ID) had its last notification.
    ///   - now: the time of the change.
    ///
    /// A chat of `current` gives a notification when all of this holds:
    ///
    /// 1. **It changed live.** `previous` holds the chat, with another dot.
    ///    A chat that `previous` does not hold gives none.
    /// 2. **The change is one of these three:**
    ///    - to `.needsYou`, from any other dot: the kind `.needsYou`, the
    ///      title "<workspace> · <chat title> needs you", and the body
    ///      "Approve or deny: <approvalTool>" (with no tool: an empty body).
    ///    - from `.working` to `.unread`: the kind `.finished`, the title
    ///      "<workspace> · <chat title> finished", an empty body.
    ///    - from `.working` to `.error`: the kind `.failed`, the title
    ///      "<workspace> · <chat title> failed", an empty body.
    ///
    ///    Every other change gives none (to `.idle`, to `.working`, from
    ///    `.needsYou` to `.unread`, from `.unread` to `.error`).
    /// 3. **The owner does not look at it.** Not both of: `appActive`, and
    ///    the chat is `onScreenChatID`.
    /// 4. **The gap.** `lastNotified` has no time for the chat, or `now` is
    ///    at least `Limits.notifyMinGap` seconds after it.
    ///
    /// The separator of the title is " · " (a space, U+00B7, a space). An
    /// empty workspace name reads "New workspace", an empty chat title
    /// "New chat". The caller writes `now` into its `lastNotified` for
    /// each chat of the answer.
    public static func notifications(
        previous: [String: AgentDot]?, current: [ChatDotInfo], onScreenChatID: String?, appActive: Bool, lastNotified: [String: Date], now: Date
    ) -> [ChatNotification] {
        guard let previous else { return [] }
        var out: [ChatNotification] = []
        for info in current {
            guard let before = previous[info.id], before != info.dot else { continue }
            if appActive, onScreenChatID == info.id { continue }
            if let last = lastNotified[info.id], now.timeIntervalSince(last) < Limits.notifyMinGap { continue }

            let kind: ChatNotification.Kind
            let body: String
            switch (before, info.dot) {
            case (_, .needsYou):
                kind = .needsYou
                body = info.approvalTool.isEmpty ? "" : "Approve or deny: \(info.approvalTool)"
            case (.working, .unread):
                kind = .finished
                body = ""
            case (.working, .error):
                kind = .failed
                body = ""
            default:
                continue
            }

            let workspace = info.workspaceName.isEmpty ? "New workspace" : info.workspaceName
            let chatTitle = info.chatTitle.isEmpty ? "New chat" : info.chatTitle
            let word = kind == .needsYou ? "needs you" : (kind == .finished ? "finished" : "failed")
            out.append(
                ChatNotification(
                    chatID: info.id, workspaceID: info.workspaceID, kind: kind,
                    title: "\(workspace) · \(chatTitle) \(word)", body: body))
        }
        return out
    }
}

/// "Next unread" (cmd-J) and the count beside the button of the rail.
public enum NextUnread {
    /// The chat that "next unread" shows, or `nil` when there is none (the
    /// menu item is then off).
    ///
    /// `rail` holds every chat in the order of the rail (the workspaces
    /// from the top down, the chats of each in the order of their tabs).
    /// The chats with the dot `.needsYou` count first; when no chat but
    /// `currentChatID` has that dot, those with `.unread`; then those with
    /// `.error`. Among the chats of that dot, the answer is the first one
    /// after `currentChatID` in the order of the rail, going on from the
    /// top after the last (so cmd-J again and again visits each). The
    /// current chat is never the answer. With `currentChatID` `nil` or not
    /// in the rail: the first chat of that dot from the top.
    public static func next(rail: [ChatDotInfo], currentChatID: String?) -> String? {
        guard let currentIndex = currentChatID.flatMap({ id in rail.firstIndex(where: { $0.id == id }) }) else {
            for dot in [AgentDot.needsYou, .unread, .error] {
                if let hit = rail.first(where: { $0.dot == dot && $0.id != currentChatID }) { return hit.id }
            }
            return nil
        }
        for dot in [AgentDot.needsYou, .unread, .error] {
            let indices = rail.indices.filter { rail[$0].dot == dot && rail[$0].id != currentChatID }
            guard !indices.isEmpty else { continue }
            if let after = indices.first(where: { $0 > currentIndex }) { return rail[after].id }
            return rail[indices[0]].id
        }
        return nil
    }

    /// The count of chats whose dot is `.needsYou`, `.unread` or `.error`,
    /// the one on the screen included. The rail shows it beside its bottom
    /// button when it is above 0.
    public static func count(rail: [ChatDotInfo]) -> Int {
        rail.reduce(0) { total, info in
            switch info.dot {
            case .needsYou, .unread, .error: total + 1
            default: total
            }
        }
    }

    /// The text of that count: the number, and "99+" above 99.
    public static func countText(_ count: Int) -> String {
        count > 99 ? "99+" : "\(count)"
    }
}

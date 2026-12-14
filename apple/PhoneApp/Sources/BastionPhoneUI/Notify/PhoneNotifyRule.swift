import Foundation
import BastionKit

// Card A710. The rule of 7.1 on the phone: `NotifyRule` (BastionKit, the
// rule of the Mac and of `rule.json`) with the four rules that were decided
// after the check of E707a, and what the phone adds (7.1: no "finished" for a
// chat whose `session:` stream it does not read). One function with no clock
// and no state of its own: what it remembers is handed in and out, so the
// table tests and the timed tests call it directly.

/// One chat as the phone gives it to the rule.
public struct PhoneNotifyChat: Equatable, Sendable {
    /// The chat, with its dot as the host has it (`AgentDot.of` with no
    /// `seenSeq`: every end of work is unread, as on the host, 7.1), the
    /// workspace name and the chat title for the title, and the tool of the
    /// oldest approval that waits when the phone knows it.
    public var info: ChatDotInfo
    /// The phone reads the `session:` stream of the chat now and it is
    /// current, so it can tell finished from failed. False: no "finished"
    /// and no "failed" (7.1, the phone; the facts of an older watch may be
    /// stale).
    public var followed: Bool
    /// The `host` stream is ahead of the `session:` stream of a followed
    /// chat (its `last_seq` is above what the stream gave): the end of a
    /// turn may not be known yet. The chat keeps its dot before, and gives
    /// nothing, until the stream catches up.
    public var held: Bool
    /// The agent ended before its first turn completed (it did not start, or
    /// crashed): its end is "failed", never "finished" (7.1 rule 2).
    public var endedBeforeFirstTurn: Bool
    /// Its workspace is `ARCHIVING` or `ARCHIVED`: nothing (7.1 rule 4). A
    /// workspace that the phone does not know is not archived.
    public var archived: Bool

    public init(info: ChatDotInfo, followed: Bool, held: Bool = false, endedBeforeFirstTurn: Bool = false, archived: Bool = false) {
        self.info = info
        self.followed = followed
        self.held = held
        self.endedBeforeFirstTurn = endedBeforeFirstTurn
        self.archived = archived
    }
}

/// What the rule remembers of the chats of one host between two calls. In
/// memory only; a chat that is not in a call any more is forgotten.
public struct PhoneNotifyMemory: Equatable, Sendable {
    /// The dot of each chat at the call before. Nil: no "before" (the first
    /// state after a start or a reconnect): the next call gives nothing.
    public var previous: [String: AgentDot]?
    /// When each chat had its last notification that was shown.
    public var lastShown: [String: Date] = [:]
    /// The `lastShown` before the last one, for `notShown`.
    public var shownBefore: [String: Date] = [:]
    /// A change to "needs you" that fell inside the gap: when the gap ends
    /// (7.1 rule 1).
    public var due: [String: Date] = [:]

    public init(previous: [String: AgentDot]? = nil) {
        self.previous = previous
    }

    /// The connection stopped, dropped or catches up: no "before" any more,
    /// and nothing waits for the end of a gap. The times of the gap stay.
    public mutating func forgetBefore() {
        previous = nil
        due = [:]
    }
}

public enum PhoneNotifyRule {
    /// The notifications of one look at the chats of a host, in the order
    /// of `chats`. `memory` is read and written; `now` is the only clock.
    ///
    /// - With no `previous`: the dots become the "before", nothing else.
    /// - A chat that is `held` keeps its dot before and gives nothing.
    /// - Rule 2: `endedBeforeFirstTurn` turns an `unread` or `idle` dot into
    ///   `error`, so the end is "failed".
    /// - Rule 4: an `archived` chat gives nothing, and nothing waits for it.
    /// - Else `NotifyRule.notifications` for the chat, with `lastShown` as
    ///   the times of the gap. A "finished" or "failed" of a chat that is not
    ///   `followed` is dropped (7.1, the phone).
    /// - Rule 1: a change to "needs you" that only the gap holds back waits
    ///   in `due` until `lastShown + Limits.notifyMinGap`; a call at or after
    ///   that time gives it when the chat still needs the owner and he does
    ///   not look at it (else it is dropped). A dot that leaves "needs you"
    ///   drops what waits. A "finished" or "failed" in the gap is dropped.
    ///
    /// Each notification writes `now` as the last of its chat
    /// (`lastShown`); `notShown` takes that back (rule 3).
    public static func step(
        _ memory: inout PhoneNotifyMemory, chats: [PhoneNotifyChat], onScreenChatID: String?, appActive: Bool, now: Date
    ) -> [ChatNotification] {
        step(&memory, chats: chats, onScreenChatID: onScreenChatID, appActive: appActive, now: now, allowing: { _ in true })
    }

    static func step(
        _ memory: inout PhoneNotifyMemory, chats: [PhoneNotifyChat], onScreenChatID: String?, appActive: Bool, now: Date,
        allowing: (ChatNotification.Kind) -> Bool
    ) -> [ChatNotification] {
        let ids = Set(chats.map(\.info.id))
        memory.lastShown = memory.lastShown.filter { ids.contains($0.key) }
        memory.shownBefore = memory.shownBefore.filter { ids.contains($0.key) }
        let needsYou = allowing(.needsYou)
        memory.due = needsYou ? memory.due.filter { ids.contains($0.key) } : [:]
        guard let previous = memory.previous else {
            memory.previous = Dictionary(chats.map { ($0.info.id, dot(of: $0)) }, uniquingKeysWith: { first, _ in first })
            memory.due = [:]
            return []
        }
        var next: [String: AgentDot] = [:]
        var out: [ChatNotification] = []
        for chat in chats {
            let id = chat.info.id
            if chat.held {
                if let before = previous[id] { next[id] = before }
                continue
            }
            var info = chat.info
            info.dot = dot(of: chat)
            next[id] = info.dot
            if chat.archived || info.dot != .needsYou { memory.due[id] = nil }
            if chat.archived { continue }
            let looks = appActive && onScreenChatID == id
            let made = NotifyRule.notifications(
                previous: previous, current: [info], onScreenChatID: onScreenChatID, appActive: appActive,
                lastNotified: memory.lastShown, now: now
            ).first
            if let note = made {
                guard allowing(note.kind) else { continue }
                if note.kind != .needsYou && !chat.followed { continue }
                record(note, in: &memory, now: now, into: &out)
                continue
            }
            guard needsYou else { continue }
            let withoutGap = NotifyRule.notifications(
                previous: previous, current: [info], onScreenChatID: onScreenChatID, appActive: appActive, lastNotified: [:], now: now
            ).first
            if withoutGap?.kind == .needsYou, let last = memory.lastShown[id] {
                memory.due[id] = last.addingTimeInterval(Limits.notifyMinGap)
            }
            guard let due = memory.due[id], due <= now else { continue }
            memory.due[id] = nil
            if looks { continue }
            // The gap ended and the chat still needs the owner: the "needs you" that waited.
            let waited = NotifyRule.notifications(
                previous: [id: .working], current: [info], onScreenChatID: nil, appActive: false, lastNotified: [:], now: now
            ).first
            if let waited { record(waited, in: &memory, now: now, into: &out) }
        }
        memory.previous = next
        return out
    }

    /// The notification of `chatID` made at `at` was not shown (the owner
    /// looked at the chat before it was posted, the post failed, the
    /// permission is refused, the connections stopped): it does not start the
    /// gap (7.1 rule 3). The gap of the one before counts again, and a "needs
    /// you" that waits for the gap waits for that one (at once with none). A
    /// later notification of the chat (another `at`) changes nothing.
    public static func notShown(_ memory: inout PhoneNotifyMemory, chatID: String, at: Date) {
        guard memory.lastShown[chatID] == at else { return }
        memory.lastShown[chatID] = memory.shownBefore.removeValue(forKey: chatID)
        if memory.due[chatID] != nil {
            memory.due[chatID] = memory.lastShown[chatID].map { $0.addingTimeInterval(Limits.notifyMinGap) } ?? at
        }
    }

    /// When the next call has something that waits for the end of a gap, or nil.
    public static func nextDue(_ memory: PhoneNotifyMemory) -> Date? {
        memory.due.values.min()
    }

    /// The dot that the rule uses: rule 2 applied.
    private static func dot(of chat: PhoneNotifyChat) -> AgentDot {
        if chat.endedBeforeFirstTurn && (chat.info.dot == .unread || chat.info.dot == .idle) { return .error }
        return chat.info.dot
    }

    private static func record(_ note: ChatNotification, in memory: inout PhoneNotifyMemory, now: Date, into out: inout [ChatNotification]) {
        memory.shownBefore[note.chatID] = memory.lastShown[note.chatID]
        memory.lastShown[note.chatID] = now
        memory.due[note.chatID] = nil
        out.append(note)
    }
}

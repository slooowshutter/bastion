import Foundation
import BastionKit
import os

// Card A710. What the `session:` streams that the phone reads tell the
// notifications (CONTRACTS-7.md 7.1, 7.2): for each chat that is followed
// (the chat on screen, or one that this watch subscribed), the approvals that
// wait, how its turns end, and how far its stream is. And the look of 7.2:
// a chat that needs the owner is subscribed until its oldest approval that
// waits is known, for at most `NOTIFY_APPROVAL_WAIT`, then unsubscribed.

/// The log of the notifications. Never the text of a chat or of a command.
let notifyLog = Logger(subsystem: "com.marclamy.bastion", category: "notify")

/// One chat of one host record.
public struct PhoneChatRef: Hashable, Sendable {
    public var recordID: String
    public var chatID: String

    public init(recordID: String, chatID: String) {
        self.recordID = recordID
        self.chatID = chatID
    }
}

/// What the `session:` stream of one chat told, since its first reset.
struct PhoneChatFollow: Equatable, Sendable {
    /// A reset came: the rest means something.
    var based = false
    /// No `catchingUp(true)` since the last `catchingUp(false)` or reset.
    var current = false
    /// The highest `seq` of a stored event, of the reset and of its chat.
    var seq: UInt64 = 0
    /// The approvals that wait, oldest first.
    var approvals: [BNApprovalRequested] = []
    /// The newest turn that ended had the status `failed`.
    var lastTurnFailed = false
    /// A process started and no turn of it completed yet (7.1 rule 2).
    var fresh = false
    /// The process ended while `fresh` (7.1 rule 2), until the next start.
    var endedBeforeFirstTurn = false

    /// The stream can be trusted now.
    var usable: Bool { based && current }

    /// One event of the stream, as `ChatStore` would fold it for what is kept here.
    mutating func apply(_ event: ChatEvent) {
        switch event {
        case .catchingUp(_, let behind):
            current = !behind && based
        case .reset(_, let reset):
            based = true
            current = true
            seq = max(reset.seq, reset.chat.lastSeq)
            approvals = reset.pendingApprovals.compactMap { if case .approvalRequested(let request)? = $0.body { request } else { nil } }
            // A reset holds no turn: what an older event told stays.
            if reset.chat.state == .starting { fresh = true }
        case .event(_, let event):
            if event.seq > 0 { seq = max(seq, event.seq) }
            apply(event.body)
        case .streamFailed:
            current = false
        }
    }

    private mutating func apply(_ body: BNAgentEvent.OneOf_Body?) {
        switch body {
        case .approvalRequested(let request)?:
            approvals.removeAll { $0.requestID == request.requestID }
            approvals.append(request)
        case .approvalResolved(let resolved)?:
            approvals.removeAll { $0.requestID == resolved.requestID }
        case .turnCompleted(let completed)?:
            fresh = false
            endedBeforeFirstTurn = false
            lastTurnFailed = completed.status == .failed
        case .sessionState(let changed)? where changed.state == .starting:
            fresh = true
            endedBeforeFirstTurn = false
        case .sessionExited?:
            // The process is gone: no approval of it waits any more.
            approvals = []
            if fresh { endedBeforeFirstTurn = true }
            fresh = false
        default:
            break
        }
    }
}

/// The follows of the `session:` streams that the phone reads, and the look
/// of 7.2. `PhoneModel.notifyChatEvent` hands it every event; `LocalNotifier`
/// reads what it knows.
@MainActor
public final class ApprovalWatch {
    let model: PhoneModel
    /// What each followed chat told. Only chats that are followed now: the
    /// rest is forgotten (`prune`).
    private(set) var follows: [PhoneChatRef: PhoneChatFollow] = [:]
    /// The chats that this watch subscribed, with the count of looks that
    /// use each.
    private var watching: [PhoneChatRef: Int] = [:]
    /// Called after an event that changed what a follow knows (never for a
    /// piece of streamed text, which changes nothing here): the notifier
    /// looks again.
    var changed: (@MainActor () -> Void)?

    init(model: PhoneModel) {
        self.model = model
    }

    /// True when the phone reads the stream of `ref` now: it is the chat on
    /// screen, or this watch subscribed it.
    func isFollowed(_ ref: PhoneChatRef) -> Bool {
        watching[ref] != nil || (model.chatRecordID == ref.recordID && model.chat?.chatID == ref.chatID)
    }

    /// What the stream of `ref` told, when it is followed and current.
    func follow(of ref: PhoneChatRef) -> PhoneChatFollow? {
        guard isFollowed(ref), let follow = follows[ref], follow.usable else { return nil }
        return follow
    }

    /// One event of a `session:` stream of `recordID` (`PhoneModel.notifyChatEvent`).
    /// An event of a chat that is not followed is dropped.
    func received(recordID: String, _ event: ChatEvent) {
        let ref = PhoneChatRef(recordID: recordID, chatID: Self.chatID(of: event))
        guard isFollowed(ref) else { return }
        let before = follows[ref]
        follows[ref, default: PhoneChatFollow()].apply(event)
        if follows[ref] != before { changed?() }
    }

    /// Forgets what is kept of chats that are not followed any more.
    func prune() {
        follows = follows.filter { isFollowed($0.key) }
    }

    /// The approvals that wait in `ref`, oldest first, once the phone knows
    /// them, or nil when it does not within `wait` seconds (7.2). A chat that
    /// is followed and current answers at once. Else it is subscribed
    /// (`PhoneModel.watchForNotification`) until its reset is applied and
    /// the stream is current, or `wait` ends, and then unsubscribed, unless
    /// another look still uses it. A connection of the record that is not
    /// ready ends the look at once with nil (the keep ended, or it dropped).
    func approvals(of ref: PhoneChatRef, wait: TimeInterval) async -> [BNApprovalRequested]? {
        await checkedFollow(of: ref, wait: wait)?.approvals
    }

    /// Keep the sequence and requests from the same observation, even after
    /// the last short watch releases its subscription.
    func checkedFollow(of ref: PhoneChatRef, wait: TimeInterval) async -> PhoneChatFollow? {
        if let known = follow(of: ref) { return known }
        let first = watching[ref] == nil
        watching[ref, default: 0] += 1
        if first {
            // Nothing older than this subscription counts. The chat on screen
            // is subscribed already: its stream is the one to wait for.
            if !(model.chatRecordID == ref.recordID && model.chat?.chatID == ref.chatID) { follows[ref] = nil }
            model.watchForNotification(ref.chatID, on: ref.recordID)
        }
        let deadline = Date().addingTimeInterval(wait)
        var answer: PhoneChatFollow?
        while true {
            if let known = follow(of: ref) {
                answer = known
                break
            }
            if Date() >= deadline || Task.isCancelled { break }
            if model.hosts.first(where: { $0.id == ref.recordID })?.state != .ready { break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        release(ref)
        return answer
    }

    /// One look ended: the last one unsubscribes the chat.
    private func release(_ ref: PhoneChatRef) {
        guard let count = watching[ref] else { return }
        if count > 1 {
            watching[ref] = count - 1
            return
        }
        watching[ref] = nil
        model.unwatchForNotification(ref.chatID, on: ref.recordID)
        prune()
    }

    private static func chatID(of event: ChatEvent) -> String {
        switch event {
        case .reset(let chatID, _), .event(let chatID, _), .streamFailed(let chatID, _, _), .catchingUp(let chatID, _): chatID
        }
    }
}

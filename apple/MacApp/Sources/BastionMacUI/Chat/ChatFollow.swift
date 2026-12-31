import AppKit
import BastionKit

// Card A966. The chat controller follows, in the background, each chat that
// waits on the owner and is not in front of a group: on every host, the same
// watch (`watchChat`, the `session:` stream of CONTRACTS-3.md 11.2) and the
// same state (`ChatModel`, `ChatStore`) as a chat in front, so the Dashboard's
// pages (A959, A964) can show its approvals and notices and answer it. A
// followed chat has no pane: its rows (and their markdown) are made only when
// it comes in front, where its pane takes its model with the state it holds.
// It is let go when it stops waiting. Every lookup is by host and chat: a
// chat ID (a Codex one, `<process>:<rpc id>`) can repeat on another host.

/// A chat of a host.
public struct ChatKey: Hashable, Sendable {
    public var hostID: String
    public var chatID: String

    public init(hostID: String, chatID: String) {
        self.hostID = hostID
        self.chatID = chatID
    }
}

/// One chat followed in the background.
@MainActor
final class FollowedChat {
    let chat: ShownChat
    let model: ChatModel
    /// Card A966b. The connection that watches it. When the app replaces the
    /// connection of the host (a new token, an engine started again), this
    /// one is stopped and its watch with it: the chat is followed again on
    /// the new one, and nothing is answered on the old.
    let connection: Connection
    /// A replay or a replacement watch must retire every drawn Dashboard approval.
    var approvalVisit = UUID()
    /// Why the last answer sent from outside its pane failed; nil when it did not.
    var lastError: String?

    init(chat: ShownChat, model: ChatModel, connection: Connection) {
        self.chat = chat
        self.model = model
        self.connection = connection
    }
}

/// What `syncFollows` saw of a host the last time.
struct FollowedHost {
    weak var connection: Connection?
    var ready: Bool
}

/// The chats followed in the background, in the order they were followed.
@MainActor
final class ChatFollows {
    var chats: [ChatKey: FollowedChat] = [:]
    var order: [ChatKey] = []
    /// The followed chats that the owner looked at last, the newest first (`ChatController.recentMax`).
    var recent: [ChatKey] = []
    /// Chats whose stream the host ended with `NOT_FOUND`: not watched again
    /// until they stop waiting and wait again, or their host connects again,
    /// so a stream that cannot be read is not asked for at each render.
    var failed: Set<ChatKey> = []
    /// Card A966b. The chats whose stream is behind (`ChatEvent.catchingUp`),
    /// in front or followed: what is held may be old, so nothing is answered
    /// from outside their card (CONTRACTS-7.md section 10).
    var behind: Set<ChatKey> = []
    var hosts: [String: FollowedHost] = [:]
}

extension ChatController {
    /// How many chats are followed at once, besides the chats in front. A
    /// watch costs a `SessionReset` of up to `SESSION_RESET_MAX_BYTES`
    /// (786,432) and the events of the last `SESSION_REPLAY_TURNS` (20) turns
    /// (CONTRACTS-3.md 11.2), and the state stays in memory: 8 bounds the
    /// resets to about 6 MB on a link to a far host, while covering the chats
    /// that wait at one time in practice. Past it, the chats that waited
    /// longest are followed first; the others show their record's words
    /// until a place frees.
    static let followMax = 8

    /// How many chats that left the front stay followed besides those, so
    /// that going back to one shows it at once, with no replay. The same
    /// bound as `followMax`, for the same cost.
    static let recentMax = 8

    /// How long a history that replays may bring nothing before its pane is drawn without its end.
    static let stalledAfter = Duration.milliseconds(250)

    /// True when the record of a chat says it waits on the owner, as the
    /// workspaces list's mark does (`AgentDot.needsYou`): an approval, an
    /// engine question or a part-5 choice that waits, or a usage limit.
    static func waitsOnOwner(_ chat: BNChat) -> Bool {
        chat.pendingApprovals > 0 || chat.state == .requiresAction || chat.state == .limitWait
    }

    // MARK: What the pages read

    /// The state that this app holds of a chat, by host and chat: of a chat
    /// in front of a group (its pane), of one followed in the background, or
    /// the fixture's sample. `nil` until its stream gave its first reset, and
    /// for a chat that is neither.
    public func heldState(ofChat chatID: String, onHost hostID: String) -> ChatState? {
        let state = state(in: ShownChat(hostID: hostID, workspaceID: "", chatID: chatID))
        return state.chat.chatID.isEmpty ? nil : state
    }

    /// The chats followed in the background now, in the order they were followed.
    public var followedChats: [ShownChat] {
        follows.order.compactMap { follows.chats[$0]?.chat }
    }

    /// Card A966b. True while the stream of a chat catches up: a page shows
    /// its answers off, as the phone does (CONTRACTS-7.md section 10). A
    /// sample of the fixture mode stands for its stream: never behind.
    public func isBehind(ofChat chatID: String, onHost hostID: String) -> Bool {
        sampleState(chatID) == nil && follows.behind.contains(ChatKey(hostID: hostID, chatID: chatID))
    }

    /// Why the last answer to a followed chat failed, for its page; `nil` when it did not.
    public func answerError(ofChat chatID: String, onHost hostID: String) -> String? {
        if let slot = slots[chatID], slot.chat.hostID == hostID { return slot.lastError }
        return follows.chats[ChatKey(hostID: hostID, chatID: chatID)]?.lastError
    }

    /// The answers that the chat's own approval card offers for `request`,
    /// in the order of its buttons, each with whether it allows (its look)
    /// and whether it is on (`ChatBlockViews`): an engine question's
    /// options; a part-5 card's buttons; else "Allow" and "Deny". With an
    /// input that the host cut, only what does not allow is on.
    static func offeredAnswers(_ request: BNApprovalRequested) -> [(answer: ApprovalAnswer, allows: Bool, isOn: Bool)] {
        let inputCut = request.inputCut || request.inputJson == #"{"cut":true}"#
        if !request.server.isEmpty {
            return [BNApprovalOption.allowOnce, .allowAlways, .deny].filter(request.options.contains).map { option in
                (.decision(option), option != .deny, !(inputCut && option != .deny))
            }
        }
        if !ApprovalChoices.isPartThree(request) {
            return ApprovalChoices.make(request).map { button in (button.answer, button.style == .allow, !(inputCut && button.style == .allow)) }
        }
        return [(.decision(.allowOnce), true, !inputCut), (.decision(.deny), false, true)]
    }

    /// Answers a request of a chat that this app holds, in front or
    /// followed, by host and chat, with the guards of the chat's own card:
    /// the host is connected, on the connection that watches the chat; its
    /// stream is current (A966b); the request waits in the state held now;
    /// the workspace neither moves nor moved (A945b); the answer is one that
    /// the card offers, and is on ("Always" only where offered; nothing that
    /// allows when the host cut the input). It sends exactly what the card
    /// sends, in the order of the host's calls. True: the answer is on its
    /// way. False: a guard refused, and nothing was sent.
    @discardableResult
    public func answer(_ requestID: String, with answer: ApprovalAnswer, ofChat chatID: String, onHost hostID: String) -> Bool {
        let key = ChatKey(hostID: hostID, chatID: chatID)
        let followed = follows.chats[key]
        let inFront = slots[chatID].map { $0.chat.hostID == hostID } ?? false
        guard let chat = inFront ? slots[chatID]?.chat : followed?.chat, let connection = connection(hostID),
            inFront || followed?.connection === connection, !isBehind(ofChat: chatID, onHost: hostID),
            let state = heldState(ofChat: chatID, onHost: hostID), let approval = state.approvals.first(where: { $0.id == requestID }),
            movedReason(of: chat) == nil, Self.offeredAnswers(approval.request).contains(where: { $0.answer == answer && $0.isOn })
        else { return false }
        if inFront {
            self.answer(requestID, with: answer, in: chat)
            return true
        }
        // A followed chat has no pane for the error: it is kept for its page, and logged.
        followed?.lastError = nil
        let call = enqueue(on: connection, ofHost: hostID) { connection in
            switch answer {
            case .decision(let decision): try await connection.answerApproval(requestID, in: chatID, decision: decision)
            case .choice(let id, let kind): try await connection.answerApproval(requestID, in: chatID, decision: kind, choiceID: id)
            }
        }
        Task {
            do {
                try await call.value
            } catch {
                let text = Self.text(of: error)
                self.follows.chats[key]?.lastError = text
                self.notice("The answer was not sent: \(text)")
                self.changed()
            }
        }
        return true
    }

    // MARK: Following

    /// Follows each chat that waits on the owner and has no pane, up to
    /// `followMax`, and lets go of each followed chat that stopped waiting.
    /// A followed chat that came in front gives its model to its pane: the
    /// stream goes on, with no second watch. Called after the panes change.
    func syncFollows() {
        // Card A962d: the connections of every host are looked up below, the sample's hosts too.
        guard followsInBackground else { return }
        noteConnections()
        adoptFollowed()
        let waiting = waitingChats().filter { slots[$0.chat.chatID]?.chat.hostID != $0.chat.hostID }
        let wanted = Set(waiting.map { ChatKey(hostID: $0.chat.hostID, chatID: $0.chat.chatID) })
        // One that the owner looked at last stays, while its workspace is in the list.
        follows.recent.removeAll { key in follows.chats[key].map { !isListed($0.chat) } ?? true }
        // Let go: no longer waiting, in front now, or its host is gone.
        for key in follows.order where !wanted.contains(key) && !follows.recent.contains(key) {
            unfollow(key)
        }
        follows.failed.formIntersection(wanted)
        // The ones that wait longest first; the ones followed keep their places.
        let fresh = waiting.filter { follows.chats[ChatKey(hostID: $0.chat.hostID, chatID: $0.chat.chatID)] == nil }.sorted { $0.activeMs < $1.activeMs }
        for (chat, _) in fresh {
            guard waitingFollows < Self.followMax else { break }
            let key = ChatKey(hostID: chat.hostID, chatID: chat.chatID)
            guard !follows.failed.contains(key), let connection = connection(chat.hostID) else { continue }
            follows.chats[key] = FollowedChat(chat: chat, model: ChatModel(chatID: chat.chatID, connection: connection), connection: connection)
            follows.order.append(key)
            // A new watch starts behind, until its first reset.
            follows.behind.insert(key)
            let chatID = chat.chatID
            inOrder { await connection.watchChat(chatID) }
        }
    }

    /// How many chats are followed because they wait: the recent ones have room of their own.
    private var waitingFollows: Int { follows.order.count { !follows.recent.contains($0) } }

    /// The chat is in the list of its host, in a workspace that is ready.
    private func isListed(_ chat: ShownChat) -> Bool {
        guard let work = workHost(chat.hostID)?.work, work.chats.contains(where: { $0.chatID == chat.chatID }) else { return false }
        return work.workspaces.contains { $0.workspaceID == chat.workspaceID && $0.state == .ready }
    }

    /// Card A966b. A host whose connection was replaced, or that is ready
    /// again: its follows on the old connection are dropped (that one is
    /// stopped, with its watches), to be followed again on the new one, and
    /// the chats whose stream failed there may be watched again.
    private func noteConnections() {
        for host in currentHosts() {
            let hostID = host.chip.id
            let link = connection(hostID)
            let ready = isReady(hostID)
            if let seen = follows.hosts[hostID], seen.connection !== link || (ready && !seen.ready) {
                follows.failed = follows.failed.filter { $0.hostID != hostID }
            }
            follows.hosts[hostID] = FollowedHost(connection: link, ready: ready)
        }
        for key in follows.order {
            guard let followed = follows.chats[key], followed.connection !== connection(key.hostID) else { continue }
            follows.chats[key] = nil
            follows.order.removeAll { $0 == key }
            follows.behind.remove(key)
        }
    }

    /// The chats that wait on the owner, on every host, with when they
    /// became active: not of a workspace archived or moved (it lives on its
    /// other host now), nor of the fixture mode (its sample stands in for
    /// its stream).
    private func waitingChats() -> [(chat: ShownChat, activeMs: UInt64)] {
        var waiting: [(chat: ShownChat, activeMs: UInt64)] = []
        for host in currentHosts() {
            let work = WorkController.active(host.work)
            let workspaces = Dictionary(work.workspaces.map { ($0.workspaceID, $0) }, uniquingKeysWith: { first, _ in first })
            for record in work.chats where Self.waitsOnOwner(record) {
                guard let workspace = workspaces[record.workspaceID], workspace.state != .moved, sampleState(record.chatID) == nil else { continue }
                waiting.append((ShownChat(hostID: host.chip.id, workspaceID: record.workspaceID, chatID: record.chatID), record.activeMs))
            }
        }
        return waiting
    }

    /// A chat that leaves the front while it waits keeps its watch and its
    /// state: its model goes to the follows before `syncSlots` lets go of
    /// its pane, which then does not unwatch it (a new watch would cost the
    /// host a new reset). With `followMax` reached, it is let go as before.
    /// Called at the start of `syncSlots`.
    func keepLeavingChats() {
        guard followsInBackground else { return }
        let wanted = wantedChats()
        let leaving = slots.values.filter { $0.model != nil && !wanted.contains($0.chat) }
        guard !leaving.isEmpty else { return }
        let waiting = Set(waitingChats().map { ChatKey(hostID: $0.chat.hostID, chatID: $0.chat.chatID) })
        for slot in leaving {
            let key = ChatKey(hostID: slot.chat.hostID, chatID: slot.chat.chatID)
            let waits = waiting.contains(key) && waitingFollows < Self.followMax
            guard let model = slot.model, let connection = connection(key.hostID), waits || (keepsRecent && isListed(slot.chat)) else { continue }
            follows.chats[key] = FollowedChat(chat: slot.chat, model: model, connection: connection)
            follows.order.append(key)
            // Past the bound, the one looked at the longest ago goes at the next `syncFollows`.
            if keepsRecent { follows.recent = Array(([key] + follows.recent).prefix(Self.recentMax)) }
            slot.approvalVisit = UUID()
            slot.model = nil
        }
    }

    /// Each pane made for a chat that was followed takes its model.
    func adoptFollowed() {
        guard !follows.chats.isEmpty else { return }
        for slot in slots.values where adopt(slot) {
            if !rendering { renderPane(slot) }
        }
    }

    /// A pane made for a chat that was followed takes its model: the
    /// connection watches a chat once (`watchChat` of a watched chat does
    /// nothing), so a new model would never get the state. True: it did.
    @discardableResult
    func adopt(_ slot: ChatPaneSlot) -> Bool {
        let key = ChatKey(hostID: slot.chat.hostID, chatID: slot.chat.chatID)
        guard let followed = follows.chats[key], followed.connection === connection(key.hostID) else { return false }
        follows.chats[key] = nil
        follows.order.removeAll { $0 == key }
        follows.recent.removeAll { $0 == key }
        slot.approvalVisit = UUID()
        slot.model = followed.model
        slot.rowsAreStale = true
        return true
    }

    /// Stops following a chat, and lets go of its stream on its host.
    private func unfollow(_ key: ChatKey) {
        let followed = follows.chats.removeValue(forKey: key)
        follows.order.removeAll { $0 == key }
        follows.recent.removeAll { $0 == key }
        follows.behind.remove(key)
        guard let connection = followed?.connection, connection === self.connection(key.hostID) else { return }
        let chatID = key.chatID
        inOrder { await connection.unwatchChat(chatID) }
    }

    /// Card A966b. The stream of a chat, in front or followed, is behind or
    /// current again. A followed chat draws once at each change: not at each
    /// event of a replay, which comes while it is behind.
    func noteCatchingUp(_ chatID: String, _ behind: Bool, from hostID: String) {
        let key = ChatKey(hostID: hostID, chatID: chatID)
        let changedNow = behind ? follows.behind.insert(key).inserted : follows.behind.remove(key) != nil
        guard changedNow else { return }
        if behind, let slot = slots[chatID], slot.chat.hostID == hostID { slot.approvalVisit = UUID() }
        if let followed = follows.chats[key] {
            if behind { followed.approvalVisit = UUID() }
            if !follows.recent.contains(key) { changed() }
        } else if !behind {
            caughtUp(key)
        }
    }

    /// An event of the stream of a chat with no pane: one followed takes it.
    /// The window draws again only when what the pages show changed (the
    /// approvals, a stored event, the state of the session), not at each
    /// piece of streamed text, and not while the stream catches up.
    func receiveFollowed(_ event: ChatEvent, from hostID: String) {
        switch event {
        case .streamFailed(let chatID, let code, let message):
            let key = ChatKey(hostID: hostID, chatID: chatID)
            guard follows.chats[key] != nil else { return }
            notice("The stream of a chat that waits stopped: \(message)")
            // Another code: the connection keeps the watch and subscribes it
            // again at its next connection; it stays behind until then.
            if code == .notFound {
                follows.failed.insert(key)
                unfollow(key)
            }
            changed()
        case .reset(let chatID, _), .event(let chatID, _):
            let key = ChatKey(hostID: hostID, chatID: chatID)
            guard let followed = follows.chats[key] else { return }
            if case .reset = event { followed.approvalVisit = UUID() }
            let model = followed.model
            // Only what the pages show, not the whole state: a second hold
            // on it would copy the rows and the streamed text at each delta.
            let approvals = model.state.approvals
            let lastSeq = model.state.lastSeq
            let session = model.state.sessionState
            // Card A1901: the first text that streams ends a retry, and stores no event.
            let retrying = model.state.retry != nil
            model.receive(event)
            // A recent chat only waits to come back in front: the list draws its state from the host's record.
            guard !follows.behind.contains(key), !follows.recent.contains(key) || model.state.approvals != approvals else { return }
            if model.state.approvals != approvals || model.state.lastSeq != lastSeq || model.state.sessionState != session
                || (model.state.retry != nil) != retrying
            {
                changed()
            }
        case .catchingUp(let chatID, let behind):
            noteCatchingUp(chatID, behind, from: hostID)
        }
    }

    /// A message of the `host` stream: the record of a followed chat may be in it.
    func receiveFollowed(_ message: BNHostMessage, from hostID: String) {
        for followed in follows.chats.values where followed.chat.hostID == hostID {
            followed.model.receive(message)
        }
    }

    /// The state of a followed chat, by host and chat.
    func followedState(_ chat: ShownChat) -> ChatState? {
        follows.chats[ChatKey(hostID: chat.hostID, chatID: chat.chatID)]?.model.state
    }
}

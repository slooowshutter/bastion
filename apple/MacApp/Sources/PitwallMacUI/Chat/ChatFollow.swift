import AppKit
import PitwallKit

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
    /// Why the last answer sent from outside its pane failed; nil when it did not.
    var lastError: String?

    init(chat: ShownChat, model: ChatModel) {
        self.chat = chat
        self.model = model
    }
}

/// The chats followed in the background, in the order they were followed.
@MainActor
final class ChatFollows {
    var chats: [ChatKey: FollowedChat] = [:]
    var order: [ChatKey] = []
    /// Chats whose stream the host ended (`streamFailed`): not watched again
    /// until they stop waiting and wait again, so a stream that cannot be
    /// read is not asked for at each render.
    var failed: Set<ChatKey> = []
}

extension ChatController {
    /// How many chats are followed at once, besides the chats in front. A
    /// watch costs a `SessionReset` of up to `SESSION_RESET_MAX_BYTES`
    /// (786,432) and the events of the last `SESSION_REPLAY_TURNS` (20) turns
    /// (CONTRACTS-3.md 11.2), and the state stays in memory: 8 bounds that to
    /// a few megabytes on a link to a far host, while covering the chats that
    /// wait at one time in practice. Past it, the chats that waited longest
    /// are followed first; the others show their record's words until a
    /// place frees.
    static let followMax = 8

    /// True when the record of a chat says it waits on the owner, as the
    /// workspaces list's mark does (`AgentDot.needsYou`): an approval, an
    /// engine question or a part-5 choice that waits, or a usage limit.
    static func waitsOnOwner(_ chat: PWChat) -> Bool {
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

    /// Why the last answer to a followed chat failed, for its page; `nil` when it did not.
    public func answerError(ofChat chatID: String, onHost hostID: String) -> String? {
        if let slot = slots[chatID], slot.chat.hostID == hostID { return slot.lastError }
        return follows.chats[ChatKey(hostID: hostID, chatID: chatID)]?.lastError
    }

    /// The answers that the chat's own approval card offers for `request`,
    /// each with whether it is on (`ChatBlockViews`): an engine question's
    /// options; a part-5 card's buttons; else "Allow" and "Deny". With an
    /// input that the host cut, only what does not allow is on.
    static func offeredAnswers(_ request: PWApprovalRequested) -> [(answer: ApprovalAnswer, isOn: Bool)] {
        let inputCut = request.inputCut || request.inputJson == #"{"cut":true}"#
        if !request.server.isEmpty {
            return [PWApprovalOption.allowOnce, .allowAlways, .deny].filter(request.options.contains).map { option in
                (.decision(option), !(inputCut && option != .deny))
            }
        }
        if !ApprovalChoices.isPartThree(request) {
            return ApprovalChoices.make(request).map { button in (button.answer, !(inputCut && button.style == .allow)) }
        }
        return [(.decision(.allowOnce), !inputCut), (.decision(.deny), true)]
    }

    /// Answers a request of a chat that this app holds, in front or
    /// followed, by host and chat, with the guards of the chat's own card:
    /// the request waits in the state held now; the workspace neither moves
    /// nor moved (A945b); the answer is one that the card offers, and is on
    /// ("Always" only where offered; nothing that allows when the host cut
    /// the input). It sends exactly what the card sends, in the order of the
    /// host's calls. False: a guard refused, and nothing was sent.
    @discardableResult
    public func answer(_ requestID: String, with answer: ApprovalAnswer, ofChat chatID: String, onHost hostID: String) -> Bool {
        let key = ChatKey(hostID: hostID, chatID: chatID)
        let chat: ShownChat
        if let slot = slots[chatID], slot.chat.hostID == hostID {
            chat = slot.chat
        } else if let followed = follows.chats[key] {
            chat = followed.chat
        } else {
            return false
        }
        guard let state = heldState(ofChat: chatID, onHost: hostID), let approval = state.approvals.first(where: { $0.id == requestID }),
            movedReason(of: chat) == nil, Self.offeredAnswers(approval.request).contains(where: { $0.answer == answer && $0.isOn })
        else { return false }
        if slots[chatID]?.chat == chat {
            self.answer(requestID, with: answer, in: chat)
            return true
        }
        // A followed chat has no pane for the error: it is kept for its page, and logged.
        guard let connection = connection(hostID) else {
            follows.chats[key]?.lastError = "no connection to this host"
            notice("The answer was not sent: no connection to this host")
            return false
        }
        follows.chats[key]?.lastError = nil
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
        adoptFollowed()
        let waiting = waitingChats().filter { slots[$0.chat.chatID]?.chat.hostID != $0.chat.hostID }
        let wanted = Set(waiting.map { ChatKey(hostID: $0.chat.hostID, chatID: $0.chat.chatID) })
        // Let go: no longer waiting, in front now, or its host is gone.
        for key in follows.order where !wanted.contains(key) {
            unfollow(key)
        }
        follows.failed.formIntersection(wanted)
        // The ones that wait longest first; the ones followed keep their places.
        let fresh = waiting.filter { follows.chats[ChatKey(hostID: $0.chat.hostID, chatID: $0.chat.chatID)] == nil }.sorted { $0.activeMs < $1.activeMs }
        for (chat, _) in fresh {
            guard follows.order.count < Self.followMax else { break }
            let key = ChatKey(hostID: chat.hostID, chatID: chat.chatID)
            guard !follows.failed.contains(key), let connection = connection(chat.hostID) else { continue }
            follows.chats[key] = FollowedChat(chat: chat, model: ChatModel(chatID: chat.chatID, connection: connection))
            follows.order.append(key)
            let chatID = chat.chatID
            inOrder { await connection.watchChat(chatID) }
        }
    }

    /// The chats that wait on the owner, on every host, with when they
    /// became active: not of a workspace archived or moved (it lives on its
    /// other host now), nor of the fixture mode (its sample stands in for
    /// its stream).
    private func waitingChats() -> [(chat: ShownChat, activeMs: UInt64)] {
        var waiting: [(chat: ShownChat, activeMs: UInt64)] = []
        for host in hosts() {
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
    /// host a new reset). Called before `syncSlots`.
    func keepLeavingChats() {
        let wanted = wantedChats()
        let leaving = slots.values.filter { $0.model != nil && !wanted.contains($0.chat) }
        guard !leaving.isEmpty else { return }
        let waiting = Set(waitingChats().map { ChatKey(hostID: $0.chat.hostID, chatID: $0.chat.chatID) })
        for slot in leaving {
            let key = ChatKey(hostID: slot.chat.hostID, chatID: slot.chat.chatID)
            guard let model = slot.model, waiting.contains(key), follows.order.count < Self.followMax else { continue }
            follows.chats[key] = FollowedChat(chat: slot.chat, model: model)
            follows.order.append(key)
            slot.model = nil
        }
    }

    /// A pane made for a chat that was followed takes its model: the
    /// connection watches a chat once (`watchChat` of a watched chat does
    /// nothing), so a new model would never get the state.
    func adoptFollowed() {
        for slot in slots.values {
            let key = ChatKey(hostID: slot.chat.hostID, chatID: slot.chat.chatID)
            guard let followed = follows.chats[key] else { continue }
            follows.chats[key] = nil
            follows.order.removeAll { $0 == key }
            slot.model = followed.model
            slot.rowsAreStale = true
            if !rendering { renderPane(slot) }
        }
    }

    /// Stops following a chat, and lets go of its stream on its host.
    private func unfollow(_ key: ChatKey) {
        follows.chats[key] = nil
        follows.order.removeAll { $0 == key }
        guard let connection = connection(key.hostID) else { return }
        let chatID = key.chatID
        inOrder { await connection.unwatchChat(chatID) }
    }

    /// An event of the stream of a chat with no pane: one followed takes it.
    /// The window draws again only when what the pages show changed (the
    /// approvals, a stored event, the state of the session), not at each
    /// piece of streamed text.
    func receiveFollowed(_ event: ChatEvent, from hostID: String) {
        switch event {
        case .streamFailed(let chatID, _, let message):
            let key = ChatKey(hostID: hostID, chatID: chatID)
            guard follows.chats[key] != nil else { return }
            follows.failed.insert(key)
            unfollow(key)
            notice("The stream of a chat that waits stopped: \(message)")
            changed()
        case .reset(let chatID, _), .event(let chatID, _):
            guard let followed = follows.chats[ChatKey(hostID: hostID, chatID: chatID)] else { return }
            let before = followed.model.state
            followed.model.receive(event)
            let after = followed.model.state
            if after.approvals != before.approvals || after.lastSeq != before.lastSeq || after.sessionState != before.sessionState { changed() }
        case .catchingUp:
            return
        }
    }

    /// A message of the `host` stream: the record of a followed chat may be in it.
    func receiveFollowed(_ message: PWHostMessage, from hostID: String) {
        for followed in follows.chats.values where followed.chat.hostID == hostID {
            followed.model.receive(message)
        }
    }

    /// The state of a followed chat, by host and chat.
    func followedState(_ chat: ShownChat) -> ChatState? {
        follows.chats[ChatKey(hostID: chat.hostID, chatID: chat.chatID)]?.model.state
    }
}

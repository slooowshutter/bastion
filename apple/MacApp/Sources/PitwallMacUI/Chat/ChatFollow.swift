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
    /// Card A966b. The connection that watches it. When the app replaces the
    /// connection of the host (a new token, an engine started again), this
    /// one is stopped and its watch with it: the chat is followed again on
    /// the new one, and nothing is answered on the old.
    let connection: Connection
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

/// Why `ChatController.answer(_:with:ofChat:onHost:done:)` sent nothing.
enum AnswerRefusal: Equatable {
    /// No connection to the host.
    case noConnection
    /// The stream of the chat catches up: what is held may be old.
    case catchingUp
    /// The workspace moves or moved, in the chat's words.
    case moved(String)
    /// The request does not wait in what the app holds of the chat.
    case notWaiting
    /// The chat's card does not offer this answer, or has it off.
    case notOffered

    /// Why a page's answers are off while the stream of its chat catches up, on a line of its own.
    static let catchingUpWords = "Catching up with its host"

    /// In the words of a page, after "Not answered:" or "The answer was not sent:".
    var words: String {
        switch self {
        case .noConnection: "no connection to this host"
        case .catchingUp: "the chat is catching up with its host"
        case .moved(let reason): reason
        case .notWaiting: "it no longer waits"
        case .notOffered: "its card does not offer this answer"
        }
    }
}

/// The chats followed in the background, in the order they were followed.
@MainActor
final class ChatFollows {
    var chats: [ChatKey: FollowedChat] = [:]
    var order: [ChatKey] = []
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
    static func offeredAnswers(_ request: PWApprovalRequested) -> [(answer: ApprovalAnswer, allows: Bool, isOn: Bool)] {
        let inputCut = request.inputCut || request.inputJson == #"{"cut":true}"#
        if !request.server.isEmpty {
            return [PWApprovalOption.allowOnce, .allowAlways, .deny].filter(request.options.contains).map { option in
                (.decision(option), option != .deny, !(inputCut && option != .deny))
            }
        }
        if !ApprovalChoices.isPartThree(request) {
            return ApprovalChoices.make(request).map { button in (button.answer, button.style == .allow, !(inputCut && button.style == .allow)) }
        }
        return [(.decision(.allowOnce), true, !inputCut), (.decision(.deny), false, true)]
    }

    /// Answers a request of a chat that this app holds, in front, followed
    /// or a sample of the fixture mode, by host and chat, with the guards
    /// of the chat's own card: the host is connected, on the connection
    /// that watches the chat; its stream is current (A966b); the request
    /// waits in the state held now; the workspace neither moves nor moved
    /// (A945b); the answer is one that the card offers, and is on
    /// ("Always" only where offered; nothing that allows when the host cut
    /// the input). It sends exactly what the card sends, in the order of
    /// the host's calls. True: the answer is on its way. False: a guard
    /// refused, and nothing was sent.
    @discardableResult
    public func answer(_ requestID: String, with answer: ApprovalAnswer, ofChat chatID: String, onHost hostID: String) -> Bool {
        self.answer(requestID, with: answer, ofChat: chatID, onHost: hostID) { _ in } == nil
    }

    /// The same, for a page that shows what became of the answer. Nil: it
    /// is on its way, and `done` gets nil once the host took it, else the
    /// error in the chat's words (said for the chat too, as for its own
    /// card). Else why nothing was sent, and `done` is not called.
    func answer(
        _ requestID: String, with answer: ApprovalAnswer, ofChat chatID: String, onHost hostID: String, done: @escaping @MainActor (String?) -> Void
    ) -> AnswerRefusal? {
        let key = ChatKey(hostID: hostID, chatID: chatID)
        let followed = follows.chats[key]
        let inFront = slots[chatID].map { $0.chat.hostID == hostID } ?? false
        guard let chat = inFront ? slots[chatID]?.chat : followed?.chat ?? sampleChat(chatID, onHost: hostID) else { return .notWaiting }
        guard let connection = connection(hostID) else { return .noConnection }
        // A follow on a connection that was replaced is followed again on the new one, from a new reset.
        if !inFront, let followed, followed.connection !== connection { return .catchingUp }
        if isBehind(ofChat: chatID, onHost: hostID) { return .catchingUp }
        guard let state = heldState(ofChat: chatID, onHost: hostID), let approval = state.approvals.first(where: { $0.id == requestID }) else {
            return .notWaiting
        }
        if let moved = movedReason(of: chat) { return .moved(moved) }
        guard Self.offeredAnswers(approval.request).contains(where: { $0.answer == answer && $0.isOn }) else { return .notOffered }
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
                done(nil)
            } catch {
                let text = Self.text(of: error)
                self.answerNotSent(text, ofChat: chatID, onHost: hostID)
                done(text)
            }
        }
        return nil
    }

    /// Says that an answer to a chat was not sent: above its composer when
    /// it has a pane; else kept for its page (a followed chat) and logged,
    /// never on the pane of another chat.
    func answerNotSent(_ text: String, ofChat chatID: String, onHost hostID: String) {
        if let slot = slots[chatID], slot.chat.hostID == hostID {
            fail("The answer was not sent", text, in: slot.chat)
            return
        }
        follows.chats[ChatKey(hostID: hostID, chatID: chatID)]?.lastError = text
        notice("The answer was not sent: \(text)")
        changed()
    }

    /// A sample of the fixture mode as a chat of `hostID`: it stands for
    /// the chat's stream, and its workspace is its record's.
    private func sampleChat(_ chatID: String, onHost hostID: String) -> ShownChat? {
        guard let sample = sampleState(chatID) else { return nil }
        let record = hosts().first { $0.chip.id == hostID }?.work.chats.first { $0.chatID == chatID }
        return ShownChat(hostID: hostID, workspaceID: record?.workspaceID ?? sample.chat.workspaceID, chatID: chatID)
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
            follows.chats[key] = FollowedChat(chat: chat, model: ChatModel(chatID: chat.chatID, connection: connection), connection: connection)
            follows.order.append(key)
            // A new watch starts behind, until its first reset.
            follows.behind.insert(key)
            let chatID = chat.chatID
            inOrder { await connection.watchChat(chatID) }
        }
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
                guard let workspace = workspaces[record.workspaceID], !WorkController.movedAway(workspace), sampleState(record.chatID) == nil else { continue }
                waiting.append((ShownChat(hostID: host.chip.id, workspaceID: record.workspaceID, chatID: record.chatID), record.activeMs))
            }
        }
        return waiting
    }

    /// A chat that leaves the front while it waits keeps its watch and its
    /// state: its model goes to the follows before `syncSlots` lets go of
    /// its pane, which then does not unwatch it (a new watch would cost the
    /// host a new reset). With `followMax` reached, it is let go as before.
    /// Called before `syncSlots`.
    func keepLeavingChats() {
        guard followsInBackground else { return }
        let wanted = wantedChats()
        let leaving = slots.values.filter { $0.model != nil && !wanted.contains($0.chat) }
        guard !leaving.isEmpty else { return }
        let waiting = Set(waitingChats().map { ChatKey(hostID: $0.chat.hostID, chatID: $0.chat.chatID) })
        for slot in leaving {
            let key = ChatKey(hostID: slot.chat.hostID, chatID: slot.chat.chatID)
            guard let model = slot.model, let connection = connection(key.hostID), waiting.contains(key), follows.order.count < Self.followMax else { continue }
            follows.chats[key] = FollowedChat(chat: slot.chat, model: model, connection: connection)
            follows.order.append(key)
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
        slot.model = followed.model
        slot.rowsAreStale = true
        return true
    }

    /// Stops following a chat, and lets go of its stream on its host.
    private func unfollow(_ key: ChatKey) {
        let followed = follows.chats.removeValue(forKey: key)
        follows.order.removeAll { $0 == key }
        follows.behind.remove(key)
        guard let connection = followed?.connection, connection === self.connection(key.hostID) else { return }
        let chatID = key.chatID
        inOrder { await connection.unwatchChat(chatID) }
    }

    /// Card A966b. The stream of a chat, in front or followed, is behind or
    /// current again. The window draws once at each change, for a chat with
    /// a pane too: the Dashboard's pages turn its answers off and on again
    /// (A966). A followed chat draws nothing at each event of a replay,
    /// which comes while it is behind.
    func noteCatchingUp(_ chatID: String, _ behind: Bool, from hostID: String) {
        let key = ChatKey(hostID: hostID, chatID: chatID)
        let changedNow = behind ? follows.behind.insert(key).inserted : follows.behind.remove(key) != nil
        if changedNow { changed() }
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
            guard let model = follows.chats[key]?.model else { return }
            // Only what the pages show, not the whole state: a second hold
            // on it would copy the rows and the streamed text at each delta.
            let approvals = model.state.approvals
            let lastSeq = model.state.lastSeq
            let session = model.state.sessionState
            // Card A1901: the first text that streams ends a retry, and stores no event.
            let retrying = model.state.retry != nil
            model.receive(event)
            guard !follows.behind.contains(key) else { return }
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

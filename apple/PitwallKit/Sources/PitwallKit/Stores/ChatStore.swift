import Foundation
import Observation

// Card A17. One chat as a view shows it, and its reducer: pure functions of
// the events of its `session:` stream. CONTRACTS-3.md sections 5.5, 5.10
// rule 1, 7.1, 8 and 11.2.

/// The end of one turn.
public struct ChatTurn: Equatable, Sendable {
    /// `nil`: only the usage of the turn is known yet. Its `turn_completed`
    /// is the next event.
    public var completed: PWTurnCompleted?
    /// One entry for each model that the turn used. Empty: none reported.
    public var usage: [PWModelUsage] = []

    public init() {}

    public var status: PWTurnStatus { completed?.status ?? .unspecified }
}

/// One row of a chat.
public struct ChatEntry: Equatable, Sendable, Identifiable {
    public enum Body: Equatable, Sendable {
        /// A message of the owner, a text or the reasoning of the agent, or
        /// a tool call: `item.kind` says which.
        case item(PWItem)
        case notice(PWNotice)
        /// A checkpoint that was made, or a restore.
        case checkpoint(PWCheckpointEvent)
        case turn(ChatTurn)
    }

    /// The same for the whole life of the row: the ID of the item,
    /// `turn-<turn_id>`, `notice-<seq>` or `checkpoint-<seq>`. Part 14
    /// (CONTRACTS-14.md 8.1 point 4): an item whose ID already names an
    /// entry of another turn is `<turn_id>/<item_id>`.
    public var id: String
    public var turnID: String
    /// The time of the first stored event of the row, on the clock of the
    /// host. For an item that streams: the time of its start.
    public var tsMs: UInt64
    public var body: Body
    /// True for an item that is known only from transient events: its text
    /// still streams, and it is dropped when the turn ends without it.
    public var isStreaming = false
    /// The bytes of each channel that the transient events gave so far.
    var held: [PWDeltaChannel: UInt64] = [:]

    public init(id: String, turnID: String, tsMs: UInt64, body: Body) {
        self.id = id
        self.turnID = turnID
        self.tsMs = tsMs
        self.body = body
    }
}

/// A prompt that waits for its turn.
public struct ChatQueuedPrompt: Equatable, Sendable, Identifiable {
    public enum State: Equatable, Sendable {
        /// This client sent it, and the host did not answer yet.
        case sending
        /// The host has it in its journal (CONTRACTS-3.md 7.1).
        case accepted
    }

    /// The `prompt_id`.
    public var id: String
    /// `sending`: the blocks as the owner wrote them. `accepted`: the preview of the host.
    public var blocks: [PWPromptBlock]
    /// A text of the preview was cut.
    public var cut: Bool
    public var state: State

    public init(id: String, blocks: [PWPromptBlock], cut: Bool, state: State) {
        self.id = id
        self.blocks = blocks
        self.cut = cut
        self.state = state
    }
}

/// A question of the agent that waits for the owner.
public struct ChatApproval: Equatable, Sendable, Identifiable {
    /// The `request_id`, for `answerApproval`.
    public var id: String
    /// The tool call that waits.
    public var itemID: String
    /// Part 14: the turn of the tool call that waits (an item ID can repeat
    /// in another turn, CONTRACTS-14.md 8.1 point 4). Empty when the event
    /// had none.
    public var turnID: String
    /// The tool, the title, the description, the input and the options.
    public var request: PWApprovalRequested

    public init(itemID: String, request: PWApprovalRequested, turnID: String = "") {
        self.id = request.requestID
        self.itemID = itemID
        self.turnID = turnID
        self.request = request
    }
}

/// How full the context of the agent is.
public struct ChatUsage: Equatable, Sendable {
    /// The tokens that the last request of the agent held. `nil`: not known yet.
    public var contextUsed: UInt64?
    /// The model of that request.
    public var model = ""
    /// The context size of each model that reported one.
    public var contextWindows: [String: UInt64] = [:]

    public init() {}

    /// The context size of `model`. `nil`: not known yet.
    public var contextWindow: UInt64? { contextWindows[model] }
}

/// What the app holds of one chat.
public struct ChatState: Equatable, Sendable {
    /// The record of the chat. `state` follows the `session_state` events.
    /// The two counts are those of the last reset or `chat_upserted`: a view
    /// counts `queue` and `approvals`.
    public var chat = PWChat()
    /// The rows of the chat, oldest first, in the order of the first stored
    /// event of each. An item that streams is where its start came.
    public var entries: [ChatEntry] = []
    /// In the order of acceptance. A prompt that is still `sending` is last.
    public var queue: [ChatQueuedPrompt] = []
    /// In the order of the requests.
    public var approvals: [ChatApproval] = []
    public var usage = ChatUsage()
    /// The newest value of each limit window, in the order of the IDs.
    public var limitWindows: [PWLimitWindow] = []
    /// The stored `nested_run` events (CONTRACTS-4.md 11.6), in the order
    /// of the stream: the first one of each nested chat only.
    /// `ChatRows.make` gives each its row.
    public var nestedRuns: [PWAgentEvent] = []
    /// The last stored event that was applied.
    public var lastSeq: UInt64 = 0
    /// The oldest stored event that `entries` holds: `before_seq` of the
    /// next `read_events`. With no event held, the one that comes next.
    public var oldestSeq: UInt64 = 1

    public init() {}

    public var sessionState: PWSessionState { chat.state }
    /// True while `read_events` has older events to give.
    public var hasOlder: Bool { oldestSeq > 1 }

    /// The tool call that `approval` waits on: the newest entry of a tool
    /// call with its item ID in its turn (part 14: an item ID can repeat in
    /// another turn). An approval with no turn takes the newest tool call of
    /// its item ID. `nil`: no entry holds it.
    public func entry(of approval: ChatApproval) -> ChatEntry? {
        entries.last { entry in
            guard case .item(let item) = entry.body, item.kind == .toolCall, item.itemID == approval.itemID else { return false }
            return approval.turnID.isEmpty || entry.turnID == approval.turnID
        }
    }
}

public enum ChatStore {
    /// `resume_reset` of the stream: everything is replaced by what the
    /// reset holds (the record, the queue, the approvals that wait), and the
    /// events after `reset.seq` follow. Only a prompt that this client is
    /// still sending stays, at the end of the queue.
    public static func reset(_ state: inout ChatState, _ reset: PWSessionReset) {
        let sending = state.queue.filter { $0.state == .sending }
        state = ChatState()
        state.chat = reset.chat
        state.lastSeq = reset.seq
        state.oldestSeq = reset.seq + 1
        state.queue = reset.queue.map { ChatQueuedPrompt(id: $0.promptID, blocks: $0.blocks, cut: $0.cut, state: .accepted) }
        state.queue += sending.filter { prompt in !reset.queue.contains { $0.promptID == prompt.id } }
        for event in reset.pendingApprovals { fold(&state, event) }
    }

    /// One event of the stream, in the order of the stream.
    ///
    /// - A stored event (`seq` above 0) with a number at or below `lastSeq`
    ///   changes nothing. The connection already checked that none is missing.
    /// - `item_started` adds the item. `item_delta` adds its text to the item
    ///   when `offset` is the count of bytes held for that channel, and is
    ///   dropped else. `item_updated` and `item_completed` replace the item,
    ///   or add it. The `input_json` that is held stays when the new item
    ///   has none.
    /// - Part 14 (CONTRACTS-14.md 8.1 point 4): two agents, or two sessions
    ///   of one agent, can give the same item ID in one chat. An item event
    ///   matches only the entry of an item of its own `turn_id`. A new item
    ///   whose ID already names an entry of another turn gets the entry ID
    ///   `<turn_id>/<item_id>`; every other entry keeps the item's ID.
    /// - `turn_completed` drops every item that is known only from transient
    ///   events, and adds the row of the turn with its status and its usage.
    /// - `prompt`: `ACCEPTED` puts the prompt in the queue, `DELIVERED` and
    ///   `CANCELLED` take it out.
    /// - `approval_requested` adds a waiting approval. `approval_resolved`
    ///   removes it, whatever the outcome. `session_exited` removes all.
    /// - Card A38. `item_delta` of the channel `OUTPUT` (the output of a tool
    ///   call while it runs, CONTRACTS-5.md section 22): see
    ///   `output(_:_:to:)`.
    /// - `nested_run` is kept in `nestedRuns`, unless one of the same nested
    ///   chat is held already.
    /// - `raw`, `session_started` and `turn_started` add nothing. A transient
    ///   event that is not `item_started` or `item_delta` changes nothing.
    ///
    /// So the state is the same for a client that saw the transient events
    /// and for one that did not, at each end of a turn.
    public static func apply(_ state: inout ChatState, _ event: PWAgentEvent) {
        if event.seq > 0 {
            guard event.seq > state.lastSeq else { return }
            state.lastSeq = event.seq
        }
        fold(&state, event)
    }

    /// One answer of `read_events`: older events, put before what is held.
    /// Their `nested_run` events come before the held ones.
    /// The state is then the one that `apply` gives for all these events
    /// and the held ones in one row. The queue and the approvals do not
    /// change: the reset already said what waits.
    ///
    /// Returns false, and changes nothing, when the page is empty, has a
    /// gap, or does not end just before `oldestSeq` (a reset came while the
    /// page was on its way).
    @discardableResult
    public static func prepend(_ state: inout ChatState, _ page: [PWAgentEvent]) -> Bool {
        guard let first = page.first, let last = page.last, first.seq >= 1, last.seq + 1 == state.oldestSeq,
            zip(page, page.dropFirst()).allSatisfy({ $1.seq == $0.seq + 1 })
        else { return false }
        var older = ChatState()
        older.lastSeq = first.seq - 1
        for event in page { apply(&older, event) }

        // A row that both parts hold keeps the place of the older part.
        var entries = older.entries
        let places = Dictionary(entries.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        for var entry in state.entries {
            // Part 14: an item ID that the older part has in another turn
            // is a repeated ID, as `apply` of all the events would make it.
            if let place = places[entry.id], entries[place].turnID != entry.turnID, case .item(let item) = entry.body {
                entry.id = repeatedID(turnID: entry.turnID, itemID: item.itemID)
            }
            if let place = places[entry.id] {
                entries[place] = joined(entries[place], entry)
            } else {
                entries.append(entry)
            }
        }
        state.entries = entries
        for event in state.nestedRuns { keepNestedRun(&older, event) }
        state.nestedRuns = older.nestedRuns
        // Of the values that only the newest event counts for, the held one wins.
        if state.usage.contextUsed == nil {
            state.usage.contextUsed = older.usage.contextUsed
            state.usage.model = older.usage.model
        }
        state.usage.contextWindows.merge(older.usage.contextWindows) { held, _ in held }
        for window in older.limitWindows where !state.limitWindows.contains(where: { $0.id == window.id }) {
            put(&state.limitWindows, window)
        }
        state.oldestSeq = first.seq
        return true
    }

    /// The owner sent a prompt: it shows at once, as `sending`.
    public static func sending(_ state: inout ChatState, promptID: String, blocks: [PWPromptBlock]) {
        guard !state.queue.contains(where: { $0.id == promptID }) else { return }
        state.queue.append(ChatQueuedPrompt(id: promptID, blocks: blocks, cut: false, state: .sending))
    }

    /// The answer of `send_prompt`. Only a prompt that is still `sending`
    /// changes: the events of the stream may have said more already.
    public static func sent(_ state: inout ChatState, _ status: PWPromptStatus) {
        guard let index = state.queue.firstIndex(where: { $0.id == status.promptID && $0.state == .sending }) else { return }
        if status.state == .accepted {
            state.queue[index].state = .accepted
        } else {
            state.queue.remove(at: index)
        }
    }

    /// `send_prompt` failed: the prompt leaves the queue. The caller still
    /// has the text and shows the error.
    public static func sendFailed(_ state: inout ChatState, promptID: String) {
        state.queue.removeAll { $0.id == promptID && $0.state == .sending }
    }

    /// `chat_upserted` of the `host` stream for this chat: the new record.
    /// `state` stays the one of the events of the chat, which are in order.
    public static func upsert(_ state: inout ChatState, _ chat: PWChat) {
        guard chat.chatID == state.chat.chatID else { return }
        let held = state.chat.state
        state.chat = chat
        state.chat.state = held
    }

    // MARK: - Private

    private static func fold(_ state: inout ChatState, _ event: PWAgentEvent) {
        let stored = event.seq > 0
        switch event.body {
        case .itemStarted(let started)?:
            put(&state, started.item, event)
        case .itemDelta(let delta)? where delta.channel == .output:
            output(&state, delta, to: event.itemID, turnID: event.turnID)
        case .itemDelta(let delta)?:
            append(&state, delta, to: event.itemID, turnID: event.turnID)
        case .itemUpdated(let updated)? where stored:
            put(&state, updated.item, event)
        case .itemCompleted(let completed)? where stored:
            put(&state, completed.item, event)
        case .sessionState(let changed)? where stored:
            state.chat.state = changed.state
        case .prompt(let prompt)? where stored:
            let index = state.queue.firstIndex { $0.id == prompt.promptID }
            switch (prompt.state, index) {
            case (.accepted, let index?):
                state.queue[index] = ChatQueuedPrompt(id: prompt.promptID, blocks: prompt.blocks, cut: prompt.cut, state: .accepted)
            case (.accepted, nil):
                state.queue.append(ChatQueuedPrompt(id: prompt.promptID, blocks: prompt.blocks, cut: prompt.cut, state: .accepted))
            case (.delivered, let index?), (.cancelled, let index?):
                state.queue.remove(at: index)
            default:
                break
            }
        // Also for a waiting approval of a reset, which is such an event.
        case .approvalRequested(let request)?:
            let approval = ChatApproval(itemID: event.itemID, request: request, turnID: event.turnID)
            if let index = state.approvals.firstIndex(where: { $0.id == approval.id }) {
                state.approvals[index] = approval
            } else {
                state.approvals.append(approval)
            }
        case .approvalResolved(let resolved)? where stored:
            state.approvals.removeAll { $0.id == resolved.requestID }
        case .sessionExited? where stored:
            state.approvals.removeAll()
        case .usageUpdated(let usage)? where stored:
            if usage.hasContextUsed {
                state.usage.contextUsed = usage.contextUsed
                state.usage.model = usage.model
            }
            for model in usage.turn where model.hasContextWindow {
                state.usage.contextWindows[model.model] = model.contextWindow
            }
            if !usage.turn.isEmpty { turn(&state, event) { $0.usage = usage.turn } }
        case .ratelimitUpdated(let limits)? where stored:
            for window in limits.windows { put(&state.limitWindows, window) }
        case .notice(let notice)? where stored:
            state.entries.append(ChatEntry(id: "notice-\(event.seq)", turnID: event.turnID, tsMs: event.tsMs, body: .notice(notice)))
        case .checkpoint(let checkpoint)? where stored:
            state.entries.append(ChatEntry(id: "checkpoint-\(event.seq)", turnID: event.turnID, tsMs: event.tsMs, body: .checkpoint(checkpoint)))
        case .turnCompleted(let completed)? where stored:
            // The agent can leave a block that it started (CONTRACTS-3.md 5.5).
            state.entries.removeAll { $0.isStreaming }
            turn(&state, event) { $0.completed = completed }
        case .nestedRun? where stored:
            keepNestedRun(&state, event)
        default:
            break
        }
    }

    /// Keeps a `nested_run` event, unless one of the same nested chat is held.
    private static func keepNestedRun(_ state: inout ChatState, _ event: PWAgentEvent) {
        guard case .nestedRun(let run)? = event.body else { return }
        let held = state.nestedRuns.contains { if case .nestedRun(let other)? = $0.body { other.chatID == run.chatID } else { false } }
        if !held { state.nestedRuns.append(event) }
    }

    /// The place of a row. The rows that change are the newest ones.
    private static func index(_ state: ChatState, _ id: String) -> Int? {
        state.entries.lastIndex { $0.id == id }
    }

    /// The place of the row of the item `itemID` of the turn `turnID`
    /// (CONTRACTS-14.md 8.1 point 4): an entry of an item of that turn,
    /// by the ID of the item or by the one that a repeated ID got.
    private static func itemIndex(_ state: ChatState, turnID: String, itemID: String) -> Int? {
        let repeated = repeatedID(turnID: turnID, itemID: itemID)
        return state.entries.lastIndex { entry in
            guard entry.turnID == turnID, case .item = entry.body else { return false }
            return entry.id == itemID || entry.id == repeated
        }
    }

    /// The entry ID of an item whose ID names an entry of another turn.
    private static func repeatedID(turnID: String, itemID: String) -> String {
        "\(turnID)/\(itemID)"
    }

    /// `item_started`, `item_updated` or `item_completed`.
    private static func put(_ state: inout ChatState, _ item: PWItem, _ event: PWAgentEvent) {
        var entry = ChatEntry(id: item.itemID, turnID: event.turnID, tsMs: event.tsMs, body: .item(item))
        entry.isStreaming = event.seq == 0
        guard let index = itemIndex(state, turnID: event.turnID, itemID: item.itemID) else {
            if index(state, entry.id) != nil { entry.id = repeatedID(turnID: event.turnID, itemID: item.itemID) }
            state.entries.append(entry)
            return
        }
        let old = state.entries[index]
        entry.id = old.id
        // Rule 3 of `output(_:_:to:)`: an item with no output does not wipe
        // what streamed. `item_completed` replaces it.
        if !entry.isStreaming, !isCompleted(event), item.kind == .toolCall, item.output.isEmpty, case .item(let held) = old.body,
            held.kind == .toolCall, !held.output.isEmpty
        {
            var kept = item
            kept.output = held.output
            kept.outputCut = held.outputCut
            entry.body = .item(kept)
            entry.held[.output] = old.held[.output]
        }
        if entry.isStreaming {
            // The start of an item that streams came again, with its text so
            // far after it (CONTRACTS-3.md 11.2 rule 5). A stored item stays.
            if old.isStreaming { state.entries[index] = entry }
        } else if old.isStreaming {
            // Its first stored event: the row takes the place that a client
            // with the stored events only gives it. That is nearly always
            // the place where it is.
            state.entries.remove(at: index)
            state.entries.append(entry)
        } else {
            // CONTRACTS-3.md 5.10 rule 1.
            if case .item(let held) = old.body, item.inputJson.isEmpty, case .item(var kept) = entry.body {
                kept.inputJson = held.inputJson
                kept.inputCut = held.inputCut
                entry.body = .item(kept)
            }
            entry.turnID = old.turnID
            entry.tsMs = old.tsMs
            state.entries[index] = entry
        }
    }

    private static func isCompleted(_ event: PWAgentEvent) -> Bool {
        if case .itemCompleted? = event.body { return true }
        return false
    }

    /// Card A38. An `item_delta` of the channel `OUTPUT`, stored or
    /// transient (Codex sends it transient: CONTRACTS-5.md 4.2).
    ///
    /// 1. It is for the row of the item `itemID` of the turn `turnID`
    ///    (part 14: an ID can repeat in another turn) when that row holds an
    ///    item of the kind `toolCall` whose status is not final: not
    ///    `COMPLETED`, `FAILED`, `DECLINED` or `CANCELLED`. The row may be
    ///    stored (its `item_started` was stored, as Codex does) or known
    ///    only from transient events. Any other delta of this channel
    ///    changes nothing.
    /// 2. It is taken when `offset` is the count of bytes of this channel
    ///    held for the row (`held[.output]`, 0 when none), or when the
    ///    delta is `cut` and nothing is held yet (a late subscriber,
    ///    CONTRACTS-3.md 11.2 rule 5). Then `held[.output]` becomes
    ///    `offset` + the count of UTF-8 bytes of the text, and the text is
    ///    added at the end of the `output` of the item. The `output` holds
    ///    at most `Limits.toolOutputEventMaxBytes` UTF-8 bytes, and its
    ///    start is kept, as in an event: a text that does not fit is cut
    ///    where a character starts, `outputCut` becomes true, and while it
    ///    is true no text is added. `held[.output]` still counts every byte
    ///    of a delta that is taken, so the next delta at its offset is not
    ///    a gap. Any other offset: the delta is dropped (a repeat, or a
    ///    gap). An empty text changes nothing.
    /// 3. A stored `item_started` or `item_updated` that replaces a tool
    ///    call whose new `output` is empty keeps the output and the count
    ///    that the row held: the output streams on. `item_completed`
    ///    replaces the item with its output, whatever was held, and the
    ///    count held for the channel goes back to 0.
    /// 4. The row does not move, and `isStreaming` of the row does not
    ///    change. `estimated_tokens` of the delta is not read.
    ///
    /// So at the end of a call, a client that saw the transient deltas and
    /// one that did not hold the same output: the one of `item_completed`.
    static func output(_ state: inout ChatState, _ delta: PWItemDelta, to itemID: String, turnID: String) {
        guard let index = itemIndex(state, turnID: turnID, itemID: itemID), case .item(var item) = state.entries[index].body, item.kind == .toolCall
        else { return }
        switch item.status {
        case .completed, .failed, .declined, .cancelled: return
        default: break
        }
        let held = state.entries[index].held[.output] ?? 0
        guard !delta.text.isEmpty, delta.offset == held || (delta.cut && held == 0) else { return }
        state.entries[index].held[.output] = delta.offset + UInt64(delta.text.utf8.count)
        // Text after a cut would leave a hole in the output.
        guard !item.outputCut else { return }
        // The row lets go of the item, so that the output grows in place.
        state.entries[index].body = .item(PWItem())
        let room = max(0, Limits.toolOutputEventMaxBytes - item.output.utf8.count)
        if delta.text.utf8.count <= room {
            item.output += delta.text
        } else {
            item.output += start(of: delta.text, maxBytes: room)
            item.outputCut = true
        }
        state.entries[index].body = .item(item)
    }

    /// The start of `text` in at most `maxBytes` UTF-8 bytes, cut where a
    /// character starts, never inside one.
    private static func start(of text: String, maxBytes: Int) -> String {
        let bytes = text.utf8
        var end = bytes.index(bytes.startIndex, offsetBy: maxBytes, limitedBy: bytes.endIndex) ?? bytes.endIndex
        while end != bytes.startIndex, end != bytes.endIndex, UTF8.isContinuation(bytes[end]) {
            bytes.formIndex(before: &end)
        }
        return String(decoding: bytes[..<end], as: UTF8.self)
    }

    private static func append(_ state: inout ChatState, _ delta: PWItemDelta, to itemID: String, turnID: String) {
        guard let index = itemIndex(state, turnID: turnID, itemID: itemID), state.entries[index].isStreaming,
            case .item(var item) = state.entries[index].body
        else { return }
        // The row lets go of the item, so that the text grows in place and
        // is not copied for each delta.
        state.entries[index].body = .item(PWItem())
        if delta.hasEstimatedTokens { item.estimatedTokens = delta.estimatedTokens }
        let held = state.entries[index].held[delta.channel] ?? 0
        // A late subscriber gets the text so far in one delta. When the host
        // cut it, `offset` counts the bytes that it left out (11.2 rule 5).
        if !delta.text.isEmpty, delta.offset == held || (delta.cut && held == 0) {
            switch delta.channel {
            case .text, .reasoning: item.text += delta.text
            case .args: item.inputJson += delta.text
            default: break
            }
            state.entries[index].held[delta.channel] = delta.offset + UInt64(delta.text.utf8.count)
        }
        state.entries[index].body = .item(item)
    }

    /// Changes the row of the turn of an event, or adds it.
    private static func turn(_ state: inout ChatState, _ event: PWAgentEvent, _ change: (inout ChatTurn) -> Void) {
        let id = "turn-\(event.turnID)"
        if let index = index(state, id), case .turn(var turn) = state.entries[index].body {
            change(&turn)
            state.entries[index].body = .turn(turn)
        } else {
            var turn = ChatTurn()
            change(&turn)
            state.entries.append(ChatEntry(id: id, turnID: event.turnID, tsMs: event.tsMs, body: .turn(turn)))
        }
    }

    /// One row from its older part and its newer part: the place, `turnID`
    /// and `tsMs` of the older part, the body of the newer part.
    ///
    /// Card A38: the joined row also takes `held` of the newer part
    /// (`isStreaming` stays the one of the older part, which is stored).
    /// The stream goes on from the newer part, so after
    /// `prepend` the next `OUTPUT` delta at the offset that the row held
    /// is kept, not dropped as a gap.
    private static func joined(_ older: ChatEntry, _ newer: ChatEntry) -> ChatEntry {
        var entry = older
        entry.held = newer.held
        switch (older.body, newer.body) {
        case (.item(let held), .item(var item)):
            if item.inputJson.isEmpty {
                item.inputJson = held.inputJson
                item.inputCut = held.inputCut
            }
            entry.body = .item(item)
        case (.turn(let held), .turn(var turn)):
            turn.completed = turn.completed ?? held.completed
            if turn.usage.isEmpty { turn.usage = held.usage }
            entry.body = .turn(turn)
        default:
            entry.body = newer.body
        }
        return entry
    }

    private static func put(_ windows: inout [PWLimitWindow], _ window: PWLimitWindow) {
        if let index = windows.firstIndex(where: { $0.id == window.id }) {
            windows[index] = window
        } else {
            windows.append(window)
            windows.sort { $0.id < $1.id }
        }
    }
}

/// One chat for a view: the state, and the two calls that change it from
/// this side. The app passes what the connection tells to `receive`: each
/// event of `chatEvents`, and each message of the `host` stream.
@MainActor
@Observable
public final class ChatModel {
    public let chatID: String
    public private(set) var state = ChatState()
    /// True while a `read_events` is on its way.
    public private(set) var isLoadingOlder = false
    @ObservationIgnored private let connection: Connection

    /// The app also calls `watchChat` of the connection, and `unwatchChat`
    /// when the view goes.
    public init(chatID: String, connection: Connection) {
        self.chatID = chatID
        self.connection = connection
    }

    /// Takes an event of the stream of this chat. One of another chat
    /// changes nothing.
    public func receive(_ event: ChatEvent) {
        switch event {
        case .reset(let id, let reset) where id == chatID:
            ChatStore.reset(&state, reset)
        case .event(let id, let event) where id == chatID:
            ChatStore.apply(&state, event)
        default:
            break
        }
    }

    /// Takes the new record of this chat from a message of the `host`
    /// stream: a `chat_upserted`, or the snapshot of a reset. The snapshot
    /// counts because a `chat_upserted` that was sent while the connection
    /// was down never comes, and the stream of the chat itself does not
    /// hold the record when it resumes. Any other message changes nothing.
    public func receive(_ message: PWHostMessage) {
        switch message.body {
        case .hostEvent(let host)?:
            if case .chatUpserted(let chat)? = host.event { ChatStore.upsert(&state, chat) }
        case .resumeReset(let reset)?:
            guard case .host(let host)? = reset.state, let chat = host.snapshot.chats.first(where: { $0.chatID == chatID }) else { return }
            ChatStore.upsert(&state, chat)
        default:
            break
        }
    }

    /// Sends a prompt. It is in the queue at once, as `sending`. An error
    /// takes it out again and is thrown: the caller keeps the text.
    public func send(_ blocks: [PWPromptBlock]) async throws {
        let promptID = PitwallID.make()
        ChatStore.sending(&state, promptID: promptID, blocks: blocks)
        do {
            ChatStore.sent(&state, try await connection.sendPrompt(blocks, to: chatID, promptID: promptID))
        } catch {
            ChatStore.sendFailed(&state, promptID: promptID)
            throw error
        }
    }

    /// Reads one page of older events and puts it before the rows. It does
    /// nothing when nothing is older, or while a page is on its way.
    public func loadOlder() async throws {
        guard state.hasOlder, !isLoadingOlder else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        let page = try await connection.readEvents(chatID, beforeSeq: state.oldestSeq)
        ChatStore.prepend(&state, page.events)
    }
}

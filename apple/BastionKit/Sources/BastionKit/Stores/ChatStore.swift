import Foundation
import Observation

// Card A17. One chat as a view shows it, and its reducer: pure functions of
// the events of its `session:` stream. CONTRACTS-3.md sections 5.5, 5.10
// rule 1, 7.1, 8 and 11.2.

/// The end of one turn.
public struct ChatTurn: Equatable, Sendable {
    /// `nil`: only the usage of the turn is known yet. Its `turn_completed`
    /// is the next event.
    public var completed: BNTurnCompleted?
    /// One entry for each model that the turn used. Empty: none reported.
    public var usage: [BNModelUsage] = []

    public init() {}

    public var status: BNTurnStatus { completed?.status ?? .unspecified }
}

/// Only the decision travels with the tool row. Its command still has
/// exactly one source, the input of that stored tool call.
public struct ChatCommandApproval: Equatable, Sendable {
    public let outcome: BNApprovalOutcome
    public let by: BNApprovalBy

    public static func label(_ outcome: BNApprovalOutcome, by: BNApprovalBy) -> String {
        if outcome == .expired {
            switch by {
            case .processEnd: return "Request expired when the process ended"
            case .timeLimit: return "Request timed out"
            default: return "Request expired"
            }
        }
        let action: String
        switch outcome {
        case .allowOnce: action = "allowed once"
        case .allowSession: action = "allowed for this chat"
        case .allowAlways: action = "allowed always"
        case .deny: action = "denied"
        case .denyAndStop: action = "chose Deny and stop"
        case .cancelled: action = "cancelled the request"
        default: return "Approval outcome unknown"
        }
        switch by {
        case .user: return "You " + action
        case .agent: return "Agent " + action
        default: return "Unknown source · " + action
        }
    }
}

/// The same two stored item_completed events used by the host usage fold.
/// A page may contain only one endpoint until an older page is prepended.
private struct ToolTimes: Equatable, Sendable {
    var start: UInt64?
    var end: UInt64?
    var invalid = false
    var lastWasStart = false

    init() {}

    init(item: BNItem, event: BNAgentEvent) {
        guard event.seq > 0, item.kind == .toolCall, case .itemCompleted = event.body else { return }
        guard !item.redacted, !item.itemID.isEmpty, !event.turnID.isEmpty,
              event.itemID.utf8.elementsEqual(item.itemID.utf8) else { invalid = true; return }
        switch item.status {
        case .running:
            start = event.tsMs
            lastWasStart = true
        case .completed, .failed, .declined, .cancelled: end = event.tsMs
        default: break
        }
    }

    mutating func append(_ later: Self, sameIdentity: Bool) {
        if invalid || later.invalid || !sameIdentity || (end != nil && (later.start != nil || later.end != nil)) {
            invalid = true
            return
        }
        lastWasStart = later.lastWasStart
        start = later.start ?? start
        end = later.end ?? end
    }

    var elapsed: UInt64? {
        guard !invalid, let start, let end, start > 0, end >= start else { return nil }
        return end - start
    }
}

/// One row of a chat.
public struct ChatEntry: Equatable, Sendable, Identifiable {
    public enum Body: Equatable, Sendable {
        /// A message of the owner, a text or the reasoning of the agent, or
        /// a tool call: `item.kind` says which.
        case item(BNItem)
        case notice(BNNotice)
        /// A checkpoint that was made, or a restore.
        case checkpoint(BNCheckpointEvent)
        case turn(ChatTurn)
        /// Card A1201. The steps of a start that ended, from its stored
        /// `start_steps` event (CONTRACTS-12.md 2.3): the folded line of
        /// the transcript.
        case start(BNStartSteps)
    }

    /// The same for the whole life of the row: the ID of the item,
    /// `turn-<turn_id>`, `notice-<seq>`, `checkpoint-<seq>` or (card
    /// A1201) `start-<start_id>`.
    public var id: String
    public var turnID: String
    /// The time of the first stored event of the row, on the clock of the
    /// host. For an item that streams: the time of its start.
    public var tsMs: UInt64
    public var body: Body
    /// True for an item that is known only from transient events: its text
    /// still streams, and it is dropped when the turn ends without it.
    public var isStreaming = false
    public fileprivate(set) var commandApproval: ChatCommandApproval?
    fileprivate var toolTimes = ToolTimes()

    func runningStart(in state: ChatState) -> UInt64? {
        guard !isStreaming, state.sessionState == .running,
              case .open(let turn, let opened) = state.toolTurn,
              !turn.isEmpty, turnID.utf8.elementsEqual(turn.utf8),
              toolTimes.lastWasStart, !toolTimes.invalid, toolTimes.end == nil,
              let start = toolTimes.start, opened > 0, start >= opened, start >= tsMs else { return nil }
        return start
    }

    var toolDurationMs: UInt64? { toolTimes.elapsed }
    var toolStartedAtMs: UInt64? { toolTimes.elapsed == nil ? nil : toolTimes.start }

    fileprivate func timing(through later: Self) -> ToolTimes {
        var times = toolTimes
        times.append(later.toolTimes, sameIdentity: id.utf8.elementsEqual(later.id.utf8)
                     && turnID.utf8.elementsEqual(later.turnID.utf8))
        return times
    }
    /// Part 30 (CONTRACTS-30.md 2.1): who wrote the prompt, for the row of a
    /// message (`prompt-<prompt_id>`), from the stored `prompt` events of
    /// that prompt. `owner` for every other row, and for a message whose
    /// `prompt` events said no author. Never read from the text.
    public var author = PromptAuthor.owner
    /// The bytes of each channel that the transient events gave so far.
    var held: [BNDeltaChannel: UInt64] = [:]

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
    public var blocks: [BNPromptBlock]
    /// A text of the preview was cut.
    public var cut: Bool
    public var state: State
    /// Part 30: who wrote it, from its `prompt` event. The queue of a reset
    /// has no author field (CONTRACTS-30.md 14): its prompts are read from
    /// their first line (`PromptAuthor(firstLineOf:)`). The blocks of a
    /// prompt of Chief, Bastion or the command line start with the first
    /// line of 5.2: `author.blocks(blocks)` is what a view draws, with
    /// `author.name` above it. A voice message keeps its line.
    public var author: PromptAuthor

    public init(id: String, blocks: [BNPromptBlock], cut: Bool, state: State, author: PromptAuthor = .owner) {
        self.id = id
        self.blocks = blocks
        self.cut = cut
        self.state = state
        self.author = author
    }
}

/// A question of the agent that waits for the owner.
public struct ChatApproval: Equatable, Sendable, Identifiable {
    /// The `request_id`, for `answerApproval`.
    public var id: String
    /// The tool call that waits.
    public var itemID: String
    /// The tool, the title, the description, the input and the options.
    public var request: BNApprovalRequested
    /// Only a unique stored shell request can leave a decision on its row.
    fileprivate var commandTurn: String?
    /// A reset can already list a request from the replay that follows.
    fileprivate var announcedSeq: UInt64?

    public init(itemID: String, request: BNApprovalRequested) {
        self.id = request.requestID
        self.itemID = itemID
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
    // When older pages arrive, a known closure must take precedence over a start.
    fileprivate enum ToolTurn: Equatable, Sendable {
        case open(String, UInt64)
        case closed
    }
    fileprivate var toolTurn: ToolTurn?

    /// The record of the chat. `state` follows the `session_state` events.
    /// The two counts are those of the last reset or `chat_upserted`: a view
    /// counts `queue` and `approvals`.
    public var chat = BNChat()
    /// The rows of the chat, oldest first, in the order of the first stored
    /// event of each. An item that streams is where its start came.
    public var entries: [ChatEntry] = []
    /// In the order of acceptance. A prompt that is still `sending` is last.
    public var queue: [ChatQueuedPrompt] = []
    /// In the order of the requests.
    public var approvals: [ChatApproval] = []
    public var usage = ChatUsage()
    /// The newest value of each limit window, in the order of the IDs.
    public var limitWindows: [BNLimitWindow] = []
    /// The stored `nested_run` events (CONTRACTS-4.md 11.6), in the order
    /// of the stream: the first one of each nested chat only.
    /// `ChatRows.make` gives each its row.
    public var nestedRuns: [BNAgentEvent] = []
    /// Card A1201. The steps of the start that runs: the newest transient
    /// `start_steps` event (CONTRACTS-12.md 2.3). `nil` when no start runs,
    /// and once the stored event of that start came.
    public var startSteps: BNStartSteps?
    /// `ts_ms` of that event: the host's clock when it was sent.
    public var startStepsTsMs: UInt64 = 0
    /// Card A1901. The model request that the agent retries now: its
    /// stored `api_retry` events since the last frame of the model
    /// (CONTRACTS-3.md 5.11). `nil`: it retries nothing.
    public var retry: ChatRetry?
    /// Part 30. The author of each prompt that Chief or Bastion wrote, by
    /// `prompt_id`, from its stored `prompt` events. The message of a prompt
    /// comes with its turn, after them: its row takes its author from here.
    var promptAuthors: [String: PromptAuthor] = [:]
    /// The last stored event that was applied.
    public var lastSeq: UInt64 = 0
    /// The oldest stored event that `entries` holds: `before_seq` of the
    /// next `read_events`. With no event held, the one that comes next.
    public var oldestSeq: UInt64 = 1

    public init() {}

    public var sessionState: BNSessionState { chat.state }
    /// True while `read_events` has older events to give.
    public var hasOlder: Bool { oldestSeq > 1 }
}

public enum ChatStore {
    /// `resume_reset` of the stream: everything is replaced by what the
    /// reset holds (the record, the queue, the approvals that wait), and the
    /// events after `reset.seq` follow. Only a prompt that this client is
    /// still sending stays, at the end of the queue.
    public static func reset(_ state: inout ChatState, _ reset: BNSessionReset) {
        let sending = state.queue.filter { $0.state == .sending }
        state = ChatState()
        state.chat = reset.chat
        state.lastSeq = reset.seq
        state.oldestSeq = reset.seq + 1
        // Part 30. A prompt of the queue of a reset says no author: its first line does. Only the queue reads it so,
        // never the row of a message, which its `prompt` events name.
        state.queue = reset.queue.map {
            ChatQueuedPrompt(id: $0.promptID, blocks: $0.blocks, cut: $0.cut, state: .accepted, author: PromptAuthor(firstLineOf: $0.blocks))
        }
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
    /// - `turn_completed` drops every item that is known only from transient
    ///   events, and adds the row of the turn with its status and its usage.
    /// - `prompt`: `ACCEPTED` puts the prompt in the queue, `DELIVERED` and
    ///   `CANCELLED` take it out. Part 30: an `author` that is not the
    ///   owner's is kept for the prompt (`ChatQueuedPrompt.author`), and is
    ///   the `author` of the row of its message, whichever comes first.
    /// - `approval_requested` adds a waiting approval. `approval_resolved`
    ///   removes it, whatever the outcome. `session_exited` removes all.
    /// - Card A38. `item_delta` of the channel `OUTPUT` (the output of a tool
    ///   call while it runs, CONTRACTS-5.md section 22): see
    ///   `output(_:_:to:)`.
    /// - `nested_run` is kept in `nestedRuns`, unless one of the same nested
    ///   chat is held already.
    /// - Card A1201. `start_steps`, transient: it is the start that runs
    ///   (`startSteps`, with its `ts_ms`), unless the stored event of that
    ///   start came already. Stored: the row `start-<start_id>` (in place
    ///   of one with that ID), and the start that runs with that ID is no
    ///   more. A stored `session_exited` ends the start that runs too.
    /// - Card A1901. A stored `api_retry` is a try of `retry`. An item event
    ///   (also a transient one), `turn_completed` and `session_exited` end
    ///   it (`RetryLine.ends`).
    /// - `raw`, `session_started` and `turn_started` add nothing. A transient
    ///   event that is not `item_started`, `item_delta` or `start_steps`
    ///   changes nothing, but for the end of `retry`.
    ///
    /// So the state is the same for a client that saw the transient events
    /// and for one that did not, at each end of a turn.
    public static func apply(_ state: inout ChatState, _ event: BNAgentEvent) {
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
    public static func prepend(_ state: inout ChatState, _ page: [BNAgentEvent]) -> Bool {
        guard let first = page.first, let last = page.last, first.seq >= 1, last.seq + 1 == state.oldestSeq,
            zip(page, page.dropFirst()).allSatisfy({ $1.seq == $0.seq + 1 })
        else { return false }
        var older = ChatState()
        older.lastSeq = first.seq - 1
        for event in page { apply(&older, event) }

        // A row that both parts hold keeps the place of the older part.
        var entries = older.entries
        let places = Dictionary(entries.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        for entry in state.entries {
            if let place = places[entry.id] {
                entries[place] = joined(entries[place], entry)
            } else {
                entries.append(entry)
            }
        }
        state.entries = entries
        state.toolTurn = state.toolTurn ?? older.toolTurn
        // Part 30. A prompt whose `prompt` event is in the page and whose
        // message was held already: the row learns its author now. The held
        // author of a prompt wins, as the newer event does in `apply`.
        state.promptAuthors.merge(older.promptAuthors) { held, _ in held }
        for index in state.entries.indices where state.entries[index].author == .owner {
            guard let promptID = promptID(ofMessage: state.entries[index].id), let author = state.promptAuthors[promptID] else { continue }
            state.entries[index].author = author
        }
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
    public static func sending(_ state: inout ChatState, promptID: String, blocks: [BNPromptBlock]) {
        guard !state.queue.contains(where: { $0.id == promptID }) else { return }
        state.queue.append(ChatQueuedPrompt(id: promptID, blocks: blocks, cut: false, state: .sending))
    }

    /// The answer of `send_prompt`. Only a prompt that is still `sending`
    /// changes: the events of the stream may have said more already.
    public static func sent(_ state: inout ChatState, _ status: BNPromptStatus) {
        guard let index = state.queue.firstIndex(where: { $0.id == status.promptID && $0.state == .sending }) else { return }
        if status.state == .accepted {
            state.queue[index].state = .accepted
        } else {
            state.queue.remove(at: index)
        }
    }

    /// Card A318. The answer of `steer_prompt`: a prompt that is no longer
    /// `ACCEPTED` leaves the queue; an `ACCEPTED` one stays, as the host
    /// still holds it there (CONTRACTS-3.md 18.4 rule 2).
    public static func steered(_ state: inout ChatState, _ status: BNPromptStatus) {
        guard status.state != .accepted else { return }
        state.queue.removeAll { $0.id == status.promptID && $0.state == .accepted }
    }

    /// `send_prompt` failed: the prompt leaves the queue. The caller still
    /// has the text and shows the error.
    public static func sendFailed(_ state: inout ChatState, promptID: String) {
        state.queue.removeAll { $0.id == promptID && $0.state == .sending }
    }

    /// `chat_upserted` of the `host` stream for this chat: the new record.
    /// `state` stays the one of the events of the chat, which are in order.
    public static func upsert(_ state: inout ChatState, _ chat: BNChat) {
        guard chat.chatID == state.chat.chatID else { return }
        let held = state.chat.state
        state.chat = chat
        state.chat.state = held
    }

    // MARK: - Private

    private static func fold(_ state: inout ChatState, _ event: BNAgentEvent) {
        let stored = event.seq > 0
        if RetryLine.ends(event.body) { state.retry = nil }
        switch event.body {
        case .itemStarted(let started)?:
            put(&state, started.item, event)
        case .itemDelta(let delta)? where delta.channel == .output:
            output(&state, delta, to: event.itemID)
        case .itemDelta(let delta)?:
            append(&state, delta, to: event.itemID)
        case .itemUpdated(let updated)? where stored:
            put(&state, updated.item, event)
        case .itemCompleted(let completed)? where stored:
            put(&state, completed.item, event)
        case .sessionState(let changed)? where stored:
            state.chat.state = changed.state
            if [.starting, .idle, .exited, .limitWait].contains(changed.state) { state.toolTurn = .closed }
        case .prompt(let prompt)? where stored:
            // Part 30. An event that names no author changes none: only the
            // first event of a prompt has to say who wrote it.
            let said = PromptAuthor(prompt.author)
            if said != .owner {
                state.promptAuthors[prompt.promptID] = said
                if let row = index(state, Self.messageID(ofPrompt: prompt.promptID)) { state.entries[row].author = said }
            }
            let author = state.promptAuthors[prompt.promptID] ?? .owner
            let index = state.queue.firstIndex { $0.id == prompt.promptID }
            switch (prompt.state, index) {
            case (.accepted, let index?):
                state.queue[index] = ChatQueuedPrompt(id: prompt.promptID, blocks: prompt.blocks, cut: prompt.cut, state: .accepted, author: author)
            case (.accepted, nil):
                state.queue.append(ChatQueuedPrompt(id: prompt.promptID, blocks: prompt.blocks, cut: prompt.cut, state: .accepted, author: author))
            case (.delivered, let index?), (.cancelled, let index?):
                state.queue.remove(at: index)
            default:
                break
            }
            // A cancelled prompt gets no message.
            if prompt.state == .cancelled { state.promptAuthors[prompt.promptID] = nil }
        // Also for a waiting approval of a reset, which is such an event.
        case .approvalRequested(let request)?:
            var approval = ChatApproval(itemID: event.itemID, request: request)
            let conflicts = state.approvals.indices.filter { index in
                let old = state.approvals[index]
                if old.announcedSeq == event.seq, old.itemID == approval.itemID, old.request == request { return false }
                return old.id == approval.id || old.itemID == event.itemID
            }
            for index in conflicts {
                state.approvals[index].commandTurn = nil
                state.approvals[index].announcedSeq = nil
            }
            if stored, conflicts.isEmpty, !event.turnID.isEmpty, !event.itemID.isEmpty, !request.requestID.isEmpty,
                request.server.isEmpty, !request.inputCut, request.toolName == "Bash" || request.toolName == "shell"
            {
                if event.seq > state.lastSeq {
                    approval.announcedSeq = event.seq
                } else {
                    approval.commandTurn = event.turnID
                }
            }
            if let row = index(state, event.itemID) { state.entries[row].commandApproval = nil }
            if let index = state.approvals.firstIndex(where: { $0.id == approval.id }) {
                state.approvals[index] = approval
            } else {
                state.approvals.append(approval)
            }
        case .approvalResolved(let resolved)? where stored:
            if let approval = state.approvals.first(where: { $0.id == resolved.requestID }),
                approval.commandTurn == event.turnID, event.itemID.isEmpty || event.itemID == approval.itemID,
                let row = index(state, approval.itemID), state.entries[row].turnID == event.turnID,
                !state.entries[row].isStreaming, case .item(let item) = state.entries[row].body,
                item.kind == .toolCall, item.toolKind == .execute, item.name == approval.request.toolName,
                !item.inputCut, !item.inputJson.isEmpty, item.inputJson.utf8.elementsEqual(approval.request.inputJson.utf8)
            {
                state.entries[row].commandApproval = ChatCommandApproval(outcome: resolved.outcome, by: resolved.by)
            }
            state.approvals.removeAll { $0.id == resolved.requestID }
        case .turnStarted? where stored:
            state.toolTurn = .open(event.turnID, event.tsMs)
            for index in state.approvals.indices { state.approvals[index].commandTurn = nil }
        case .sessionExited? where stored:
            state.toolTurn = .closed
            state.approvals.removeAll()
            state.startSteps = nil
            state.startStepsTsMs = 0
        case .startSteps(let steps)? where stored:
            let entry = ChatEntry(id: "start-\(steps.startID)", turnID: event.turnID, tsMs: event.tsMs, body: .start(steps))
            if let index = index(state, entry.id) {
                state.entries[index].body = entry.body
            } else {
                state.entries.append(entry)
            }
            // Both fields go, so a client that saw the transient events and one that did not hold the same state.
            if state.startSteps?.startID == steps.startID {
                state.startSteps = nil
                state.startStepsTsMs = 0
            }
        case .startSteps(let steps)?:
            // A transient event can come after the stored one of its start.
            guard index(state, "start-\(steps.startID)") == nil else { break }
            state.startSteps = steps
            state.startStepsTsMs = event.tsMs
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
            state.toolTurn = .closed
            for index in state.approvals.indices { state.approvals[index].commandTurn = nil }
            // The agent can leave a block that it started (CONTRACTS-3.md 5.5).
            state.entries.removeAll { $0.isStreaming }
            turn(&state, event) { $0.completed = completed }
        case .nestedRun? where stored:
            keepNestedRun(&state, event)
        case .apiRetry(let retry)? where stored:
            let attempt = ChatRetry.Try(retry: retry, tsMs: event.tsMs)
            if state.retry == nil { state.retry = ChatRetry(attempt) } else { state.retry?.add(attempt) }
        default:
            break
        }
    }

    /// Keeps a `nested_run` event, unless one of the same nested chat is held.
    private static func keepNestedRun(_ state: inout ChatState, _ event: BNAgentEvent) {
        guard case .nestedRun(let run)? = event.body else { return }
        let held = state.nestedRuns.contains { if case .nestedRun(let other)? = $0.body { other.chatID == run.chatID } else { false } }
        if !held { state.nestedRuns.append(event) }
    }

    /// The place of a row. The rows that change are the newest ones.
    private static func index(_ state: ChatState, _ id: String) -> Int? {
        state.entries.lastIndex { $0.id == id }
    }

    /// `item_started`, `item_updated` or `item_completed`.
    private static func put(_ state: inout ChatState, _ item: BNItem, _ event: BNAgentEvent) {
        var entry = ChatEntry(id: item.itemID, turnID: event.turnID, tsMs: event.tsMs, body: .item(item))
        entry.isStreaming = event.seq == 0
        entry.toolTimes = ToolTimes(item: item, event: event)
        if item.kind == .userMessage, let promptID = Self.promptID(ofMessage: item.itemID) {
            entry.author = state.promptAuthors[promptID] ?? .owner
        }
        guard let index = index(state, entry.id) else {
            state.entries.append(entry)
            return
        }
        let old = state.entries[index]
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
            if sameCommand(old, entry) { entry.commandApproval = old.commandApproval }
            if item.kind == .toolCall { entry.toolTimes = old.timing(through: entry) }
            entry.turnID = old.turnID
            entry.tsMs = old.tsMs
            state.entries[index] = entry
        }
    }

    /// The ID of the message of a prompt: `prompt-<prompt_id>`
    /// (CONTRACTS-3.md 5.5).
    private static func messageID(ofPrompt promptID: String) -> String {
        "prompt-" + promptID
    }

    /// The `prompt_id` of a message. `nil` for an ID of another form.
    private static func promptID(ofMessage itemID: String) -> String? {
        itemID.hasPrefix("prompt-") ? String(itemID.dropFirst("prompt-".count)) : nil
    }

    private static func isCompleted(_ event: BNAgentEvent) -> Bool {
        if case .itemCompleted? = event.body { return true }
        return false
    }

    /// Card A38. An `item_delta` of the channel `OUTPUT`, stored or
    /// transient (Codex sends it transient: CONTRACTS-5.md 4.2).
    ///
    /// 1. It is for the row with the ID `itemID` when that row holds an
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
    static func output(_ state: inout ChatState, _ delta: BNItemDelta, to itemID: String) {
        guard let index = index(state, itemID), case .item(var item) = state.entries[index].body, item.kind == .toolCall else { return }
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
        state.entries[index].body = .item(BNItem())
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

    private static func append(_ state: inout ChatState, _ delta: BNItemDelta, to itemID: String) {
        guard let index = index(state, itemID), state.entries[index].isStreaming, case .item(var item) = state.entries[index].body else { return }
        // The row lets go of the item, so that the text grows in place and
        // is not copied for each delta.
        state.entries[index].body = .item(BNItem())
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
    private static func turn(_ state: inout ChatState, _ event: BNAgentEvent, _ change: (inout ChatTurn) -> Void) {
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

    private static func sameCommand(_ old: ChatEntry, _ new: ChatEntry) -> Bool {
        guard old.commandApproval != nil, old.turnID == new.turnID, case .item(let before) = old.body, case .item(let after) = new.body,
            after.kind == .toolCall, after.toolKind == .execute, before.name == after.name, !after.inputCut
        else { return false }
        return after.inputJson.isEmpty || after.inputJson.utf8.elementsEqual(before.inputJson.utf8)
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
        entry.commandApproval = newer.commandApproval ?? (sameCommand(older, newer) ? older.commandApproval : nil)
        entry.held = newer.held
        switch (older.body, newer.body) {
        case (.item(let held), .item(var item)):
            if item.kind == .toolCall { entry.toolTimes = older.timing(through: newer) }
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

    private static func put(_ windows: inout [BNLimitWindow], _ window: BNLimitWindow) {
        if let index = windows.firstIndex(where: { $0.id == window.id }) {
            windows[index] = window
        } else {
            windows.append(window)
            windows.sort { $0.id < $1.id }
        }
    }
}

/// One chat for a view: the state, and the calls that change it from this
/// side. The app passes what the connection tells to `receive`: each
/// event of `chatEvents`, and each message of the `host` stream.
@MainActor
@Observable
public final class ChatModel {
    public let chatID: String
    public private(set) var state = ChatState()
    /// True while a `read_events` is on its way.
    public private(set) var isLoadingOlder = false
    @ObservationIgnored private let connection: Connection
    @ObservationIgnored private var approvalsCurrent = false
    @ObservationIgnored private var transcriptCurrent = false

    /// The app also calls `watchChat` of the connection, and `unwatchChat`
    /// when the view goes.
    public init(chatID: String, connection: Connection) {
        self.chatID = chatID
        self.connection = connection
    }

    /// A matching reset on this connection established the identity of the displayed transcript.
    public func holdsCurrentTranscript(on link: Connection) -> Bool {
        connection === link && transcriptCurrent
    }

    /// A pane and a background watch can hand this model back and forth.
    /// Neither transfer proves the origin of an old pending question.
    public func holdsCurrentApproval(on link: Connection) -> Bool {
        connection === link && approvalsCurrent && !state.approvals.isEmpty
    }

    /// Takes an event of the stream of this chat. One of another chat
    /// changes nothing.
    public func receive(_ event: ChatEvent) {
        switch event {
        case .reset(let id, let reset) where id == chatID:
            approvalsCurrent = id.utf8.elementsEqual(chatID.utf8) && reset.chat.chatID.utf8.elementsEqual(chatID.utf8)
            transcriptCurrent = approvalsCurrent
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
    public func receive(_ message: BNHostMessage) {
        switch message.body {
        case .hostEvent(let host)?:
            if case .chatUpserted(let chat)? = host.event { upsert(chat) }
        case .resumeReset(let reset)?:
            guard case .host(let host)? = reset.state, let chat = host.snapshot.chats.first(where: { $0.chatID == chatID }) else { return }
            upsert(chat)
        default:
            break
        }
    }

    private func upsert(_ chat: BNChat) {
        let previous = state.chat
        guard chat.chatID == previous.chatID else { return }
        // An upsert replaces the record without clearing a question from the
        // previous session. Only a fresh session reset can certify it again.
        if transcriptCurrent || (approvalsCurrent && !state.approvals.isEmpty) {
            let same = previous.createdMs == chat.createdMs && previous.chatID.utf8.elementsEqual(chat.chatID.utf8)
                && previous.workspaceID.utf8.elementsEqual(chat.workspaceID.utf8)
                && previous.nativeSessionID.utf8.elementsEqual(chat.nativeSessionID.utf8)
                && previous.parentChatID.utf8.elementsEqual(chat.parentChatID.utf8)
                && previous.agent.utf8.elementsEqual(chat.agent.utf8)
            if !same {
                transcriptCurrent = false
                if !state.approvals.isEmpty { approvalsCurrent = false }
            }
        }
        ChatStore.upsert(&state, chat)
    }

    /// Sends a prompt. It is in the queue at once, as `sending`. An error
    /// takes it out again and is thrown: the caller keeps the text.
    /// Card A1201: the caller may give the `prompt_id` (it times the prompt).
    /// Card A318: `steer`, as `Connection.sendPrompt` takes it.
    public func send(_ blocks: [BNPromptBlock], promptID: String = BastionID.make(), steer: Bool = false) async throws {
        try await send(blocks, promptID: promptID, steer: steer, generation: nil)
    }

    /// Only the composer's explicit Send can use an approved Data chip.
    public func sendWithDataAttachment(
        _ blocks: [BNPromptBlock], promptID: String, steer: Bool, on link: Connection, generation: Int
    ) async throws {
        guard link === connection else { throw ConnectionError.stopped }
        try await send(blocks, promptID: promptID, steer: steer, generation: generation)
    }

    private func send(_ blocks: [BNPromptBlock], promptID: String, steer: Bool, generation: Int?) async throws {
        ChatStore.sending(&state, promptID: promptID, blocks: blocks)
        do {
            let status: BNPromptStatus
            if let generation {
                var request = BNSendPrompt()
                request.chatID = chatID
                request.promptID = promptID
                request.blocks = blocks
                request.steer = steer
                status = try await connection.sendReviewPrompt(request, generation: generation)
                guard status.state == .accepted || status.state == .delivered else {
                    throw CommandError(code: .internal, message: "The host did not confirm delivery.")
                }
            } else {
                status = try await connection.sendPrompt(blocks, to: chatID, promptID: promptID, steer: steer)
            }
            ChatStore.sent(&state, status)
        } catch {
            ChatStore.sendFailed(&state, promptID: promptID)
            throw error
        }
    }

    /// Card A318. Gives a prompt of the queue to the turn that runs
    /// (`steer_prompt`), and folds the answer (`ChatStore.steered`). An
    /// error is thrown, and the prompt stays where it is.
    public func steer(promptID: String) async throws {
        ChatStore.steered(&state, try await connection.steerPrompt(promptID, in: chatID))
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

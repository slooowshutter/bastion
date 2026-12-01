import Foundation

// Sample chats for the tests and the screenshots of the chat views (cards
// A18 to A22). They hold no secret and no path of a real machine.

public enum ChatSamples {
    /// The chat of `design/reference/v15-chat.png`, "Tie-break rule", as
    /// the reducer gives it for its events (`ChatStore.reset`, then
    /// `ChatStore.apply` for each).
    ///
    /// Turn `t1`: checkpoint 1 before the prompt; the message
    /// `prompt-p1` of the owner at 2:14 PM; the reasoning `r1`; the tool
    /// calls `tool-1` (Read), `tool-2` (Grep), `tool-3` (Edit), `tool-4`
    /// (Bash), all completed; the text `text-1` (one paragraph and three
    /// bullets); the tool call `tool-5` (Bash, "Run the scoring tests",
    /// completed); the end of the turn at 2:15 PM after 48 seconds, with
    /// the model `claude-opus-5-5`; checkpoint 2.
    ///
    /// Turn `t2`: checkpoint 3; the message `prompt-p2` at 2:21 PM; the
    /// text `text-2`; the tool call `tool-6` (Bash, `npm run dev -- --port
    /// 3000`), which waits for the approval `req-1`. The state of the chat
    /// is `requiresAction`.
    ///
    /// The times are those of 12 Nov 2026 in UTC.
    public static func reference() -> ChatState {
        var state = ChatState()
        var reset = BNSessionReset()
        reset.chat = chat
        ChatStore.reset(&state, reset)
        for event in referenceEvents() { ChatStore.apply(&state, event) }
        return state
    }

    /// The reference chat a moment later: the owner allowed the command,
    /// it completed, and the text `text-3` streams. The state is `running`.
    public static func streaming() -> ChatState {
        var state = reference()
        var log = Log(seq: state.lastSeq, tsMs: secondPrompt + 20_000, turn: "t2")

        var resolved = BNApprovalResolved()
        resolved.requestID = "req-1"
        resolved.outcome = .allowOnce
        resolved.by = .user
        log.stored(.approvalResolved(resolved))
        var server = tool("tool-6", "Bash", .execute, title: "the dev server", status: .running)
        log.stored(.itemUpdated(updated(server)), item: server.itemID)
        log.stored(.sessionState(sessionState(.running)))
        server.status = .completed
        server.output = "> web@0.1.0 dev\n> next dev --port 3000\n\nready on http://localhost:3000"
        log.stored(.itemCompleted(completed(server)), item: server.itemID)

        var text = BNItem()
        text.itemID = "text-3"
        text.kind = .assistantText
        text.model = model
        var started = BNItemStarted()
        started.item = text
        log.transient(.itemStarted(started), item: text.itemID)
        var delta = BNItemDelta()
        delta.channel = .text
        delta.text = "The dev server is up. Open `http://home-mac:3000/fights/12` and look at the two rows at 9,000"
        log.transient(.itemDelta(delta), item: text.itemID)

        for event in log.events { ChatStore.apply(&state, event) }
        return state
    }

    /// A long chat for speed tests: `messages` messages, by turns one of
    /// the owner and one answer of the agent, the owner first. An answer
    /// is a text with markdown of every kind (paragraphs, bullets, a
    /// numbered list, headings, a quote, a rule, a table, code blocks),
    /// each third answer has a group of three tool calls before it, and
    /// each answer ends its turn. The state is `idle`.
    ///
    /// The entries are made directly, not through the reducer, which looks
    /// through all rows for each new item.
    public static func long(messages: Int) -> ChatState {
        var state = ChatState()
        state.chat = chat
        state.chat.title = "Long chat"
        state.chat.state = .idle
        var seq: UInt64 = 0
        var tsMs = firstPrompt
        func add(_ id: String, turn: String, _ body: ChatEntry.Body) {
            seq += 1
            tsMs += 5_000
            state.entries.append(ChatEntry(id: id, turnID: turn, tsMs: tsMs, body: body))
        }
        for index in 0..<max(messages, 0) {
            let turn = "long-t\(index / 2)"
            if index.isMultiple(of: 2) {
                var checkpoint = BNCheckpointEvent()
                checkpoint.n = UInt32(index / 2 + 1)
                checkpoint.kind = .beforePrompt
                add("checkpoint-\(seq + 1)", turn: turn, .checkpoint(checkpoint))
                add("prompt-long-\(index)", turn: turn, .item(user("long-\(index)", longPrompts[(index / 2) % longPrompts.count])))
                continue
            }
            let answer = index / 2
            if answer.isMultiple(of: 3) {
                let calls = [
                    tool("long-\(index)-a", "Read", .read, title: "score-fight.ts", input: #"{"file_path":"web/lib/scoring/score-fight.ts"}"#, output: "export function competitionRank() {}"),
                    tool("long-\(index)-b", "Grep", .search, input: #"{"pattern":"tiedWith"}"#, output: "web/lib/scoring/score-fight.ts:22"),
                    tool("long-\(index)-c", "Bash", .execute, title: "Run the scoring tests", input: #"{"command":"npm test -- lib/scoring","description":"Run the scoring tests"}"#, output: "14 passed"),
                ]
                for call in calls { add(call.itemID, turn: turn, .item(call)) }
            }
            var text = BNItem()
            text.itemID = "long-\(index)-text"
            text.kind = .assistantText
            text.model = model
            text.text = longAnswers[answer % longAnswers.count]
            add(text.itemID, turn: turn, .item(text))
            var ended = ChatTurn()
            var completed = BNTurnCompleted()
            completed.status = .completed
            completed.durationMs = UInt64(20_000 + answer % 50 * 1_000)
            ended.completed = completed
            add("turn-\(turn)", turn: turn, .turn(ended))
        }
        state.lastSeq = seq
        state.chat.lastSeq = seq
        return state
    }

    // MARK: - Private

    /// 12 Nov 2026, 2:14:12 PM in UTC.
    private static let firstPrompt: UInt64 = 1_794_492_852_000
    /// 12 Nov 2026, 2:21:05 PM in UTC.
    private static let secondPrompt: UInt64 = 1_794_493_265_000
    private static let model = "claude-opus-5-5"

    private static var chat: BNChat {
        var chat = BNChat()
        chat.chatID = "chat-tie-rule"
        chat.workspaceID = "ws-standings"
        chat.agent = "claude"
        chat.account = "a"
        chat.title = "Tie-break rule"
        chat.model = "opus"
        chat.effort = "xhigh"
        chat.state = .idle
        chat.createdMs = firstPrompt
        chat.activeMs = secondPrompt
        return chat
    }

    /// Numbers the stored events of a list and gives each its time.
    private struct Log {
        var seq: UInt64
        var tsMs: UInt64
        var turn: String
        var events: [BNAgentEvent] = []

        init(seq: UInt64, tsMs: UInt64, turn: String) {
            self.seq = seq
            self.tsMs = tsMs
            self.turn = turn
        }

        mutating func stored(_ body: BNAgentEvent.OneOf_Body, item: String = "") {
            seq += 1
            var event = make(body, item: item)
            event.seq = seq
            event.rawRef.segment = 1
            events.append(event)
        }

        mutating func transient(_ body: BNAgentEvent.OneOf_Body, item: String) {
            events.append(make(body, item: item))
        }

        private func make(_ body: BNAgentEvent.OneOf_Body, item: String) -> BNAgentEvent {
            var event = BNAgentEvent()
            event.tsMs = tsMs
            event.turnID = turn
            event.itemID = item
            event.body = body
            return event
        }

        /// A tool call as the host sends it: first as it runs, with its
        /// input, then with its result and no input (CONTRACTS-3.md 5.10 rule 1).
        mutating func call(_ item: BNItem, output: String, after ms: UInt64) {
            var running = item
            running.status = .running
            stored(.itemCompleted(ChatSamples.completed(running)), item: item.itemID)
            tsMs += ms
            var done = item
            done.inputJson = ""
            done.status = .completed
            done.output = output
            stored(.itemCompleted(ChatSamples.completed(done)), item: item.itemID)
        }

        /// The events that open a turn (CONTRACTS-3.md 6.4).
        mutating func open(turn id: String, checkpoint n: UInt32, prompt: String, text: String) {
            var checkpoint = BNCheckpointEvent()
            checkpoint.n = n
            checkpoint.kind = .beforePrompt
            stored(.checkpoint(checkpoint))
            turn = id
            var started = BNTurnStarted()
            started.promptID = prompt
            stored(.turnStarted(started))
            var delivered = BNPromptEvent()
            delivered.promptID = prompt
            delivered.state = .delivered
            stored(.prompt(delivered))
            let message = ChatSamples.user(prompt, text)
            stored(.itemCompleted(ChatSamples.completed(message)), item: message.itemID)
            stored(.sessionState(ChatSamples.sessionState(.running)))
        }
    }

    private static func referenceEvents() -> [BNAgentEvent] {
        var log = Log(seq: 0, tsMs: firstPrompt, turn: "")
        log.open(
            turn: "t1", checkpoint: 1, prompt: "p1",
            text: "Two people with 9,000 steps both show #1 but the next person shows #2. It should be 1, 1, 3. And when two people tie, sort them the same way every time.")

        log.tsMs += 6_000
        var reasoning = BNItem()
        reasoning.itemID = "r1"
        reasoning.kind = .reasoning
        reasoning.text = "The rank counts members with a total greater or equal. That puts a tie at the wrong place."
        log.stored(.itemCompleted(completed(reasoning)), item: reasoning.itemID)

        log.call(
            tool("tool-1", "Read", .read, title: "score-fight.ts", input: #"{"file_path":"web/lib/scoring/score-fight.ts"}"#),
            output: "export function competitionRank(totals: number[], mine: number): number {\n    return totals.filter((total) => total >= mine).length;\n}", after: 1_000)
        log.call(
            tool("tool-2", "Grep", .search, input: #"{"pattern":"competitionRank","path":"web"}"#),
            output: "web/lib/scoring/score-fight.ts:15\nweb/lib/scoring/score-fight.test.ts:5\nweb/app/api/v1/fights/[id]/standings/route.ts:19", after: 1_000)
        log.call(
            tool("tool-3", "Edit", .edit, title: "score-fight.ts", input: #"{"file_path":"web/lib/scoring/score-fight.ts","old_string":"total >= mine","new_string":"total > mine"}"#),
            output: "The file web/lib/scoring/score-fight.ts has been updated.", after: 2_000)
        log.call(
            tool("tool-4", "Bash", .execute, title: "Check the types", input: #"{"command":"npx tsc --noEmit","description":"Check the types"}"#),
            output: "", after: 9_000)

        var text = BNItem()
        text.itemID = "text-1"
        text.kind = .assistantText
        text.model = model
        text.text = """
            Fixed. `competitionRank` in `score-fight.ts:15` now counts only the people above you, then adds one. Two people at 9,000 are both #1, and the next person is #3.

            - Ties now sort by user id, so the order never jumps between refreshes.
            - Each row has a new `tiedWith` count. The standings route sends it as `tied` in `route.ts:19`.
            - 2 new tests in `score-fight.test.ts:5`.
            """
        log.tsMs += 20_000
        log.stored(.itemCompleted(completed(text)), item: text.itemID)

        log.call(
            tool("tool-5", "Bash", .execute, title: "Run the scoring tests", input: #"{"command":"npm test -- lib/scoring","description":"Run the scoring tests"}"#),
            output: "> web@0.1.0 test\n> vitest run lib/scoring\n\n Test Files  2 passed (2)\n      Tests  14 passed (14)\n   Duration  3.1s", after: 3_100)

        // The end of the turn, 48 seconds after its prompt.
        log.tsMs = firstPrompt + 48_000
        var usage = BNUsageUpdated()
        var amounts = BNModelUsage()
        amounts.model = model
        amounts.inputNew = 1_840
        amounts.output = 912
        amounts.contextWindow = 200_000
        usage.turn = [amounts]
        log.stored(.usageUpdated(usage))
        var ended = BNTurnCompleted()
        ended.status = .completed
        ended.durationMs = 48_000
        ended.numTurns = 7
        log.stored(.turnCompleted(ended))
        log.stored(.sessionState(sessionState(.idle)))
        var saved = BNCheckpointEvent()
        saved.n = 2
        saved.kind = .turnEnd
        log.stored(.checkpoint(saved))

        log.tsMs = secondPrompt
        log.open(turn: "t2", checkpoint: 3, prompt: "p2", text: "Nice. Start the dev server so I can check the fight page on my laptop.")
        log.tsMs += 4_000
        var plan = BNItem()
        plan.itemID = "text-2"
        plan.kind = .assistantText
        plan.model = model
        plan.text = "I want to start the web app on Home Mac. You can open it at `http://home-mac:3000` from this laptop or your phone."
        log.stored(.itemCompleted(completed(plan)), item: plan.itemID)

        let input = #"{"command":"npm run dev -- --port 3000","description":"the dev server"}"#
        var server = tool("tool-6", "Bash", .execute, title: "the dev server", input: input, status: .running)
        log.stored(.itemCompleted(completed(server)), item: server.itemID)
        var request = BNApprovalRequested()
        request.requestID = "req-1"
        request.toolName = "Bash"
        request.title = "Bash"
        request.inputJson = input
        log.stored(.approvalRequested(request), item: server.itemID)
        server.inputJson = ""
        server.status = .awaitingApproval
        log.stored(.itemUpdated(updated(server)), item: server.itemID)
        log.stored(.sessionState(sessionState(.requiresAction)))
        return log.events
    }

    private static func user(_ promptID: String, _ text: String) -> BNItem {
        var block = BNPromptBlock()
        block.text = text
        var item = BNItem()
        item.itemID = "prompt-\(promptID)"
        item.kind = .userMessage
        item.blocks = [block]
        return item
    }

    private static func tool(_ id: String, _ name: String, _ kind: BNToolKind, title: String = "", input: String = "", output: String = "", status: BNToolStatus = .completed) -> BNItem {
        var item = BNItem()
        item.itemID = id
        item.kind = .toolCall
        item.name = name
        item.toolKind = kind
        item.title = title
        item.inputJson = input
        item.output = output
        item.status = status
        return item
    }

    private static func completed(_ item: BNItem) -> BNItemCompleted {
        var body = BNItemCompleted()
        body.item = item
        return body
    }

    private static func updated(_ item: BNItem) -> BNItemUpdated {
        var body = BNItemUpdated()
        body.item = item
        return body
    }

    private static func sessionState(_ state: BNSessionState) -> BNSessionStateChanged {
        var body = BNSessionStateChanged()
        body.state = state
        return body
    }

    private static let longPrompts = [
        "Why does the standings page show two people at #1 and then #2?",
        "Add a test for a tie of three people, and run the tests of the scoring folder.",
        "Explain how the rank is computed now, with the code. Keep it short.",
        "Compare the old rule and the new one in a table.",
    ]

    private static let longAnswers = [
        """
        The rank counted everyone with a total **greater or equal**, so a tie pushed the next person up by one. `competitionRank` now counts only the people *above* you and adds one.

        - Two people at 9,000 are both #1.
        - The next person is #3, not #2.
          - A tie of three gives 1, 1, 1, 4.
        - Ties sort by user id, so the order is the same on every load.
        """,
        """
        ## The rule

        The whole rule is one function in `web/lib/scoring/score-fight.ts`:

        ```ts
        export function competitionRank(totals: number[], mine: number): number {
            // Only the people above count. A tie shares its place.
            return totals.filter((total) => total > mine).length + 1;
        }
        ```

        The standings route calls it one time for each member. See [the notes on ranking](https://en.wikipedia.org/wiki/Ranking) for the name of this rule.
        """,
        """
        Here is the difference for four totals:

        | Total | Old rank | New rank |
        |---|---|---|
        | 9,400 | 1 | 1 |
        | 9,000 | 3 | 2 |
        | 9,000 | 3 | 2 |
        | 7,200 | 4 | 4 |

        The old rule was ~~dense~~ wrong in both directions.
        """,
        """
        ### What I did

        1. Wrote a test for a tie of three people.
        2. Ran the tests of the scoring folder.
        3. Fixed the one that failed.

        > A tie shares its place, and the place after a tie skips.
        > That is the rule of the product notes.

        ---

        All 15 tests pass now. Run them with:

        ```
        npm test -- lib/scoring
        ```
        """,
    ]
}

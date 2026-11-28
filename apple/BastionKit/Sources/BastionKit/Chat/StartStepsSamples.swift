import Foundation

// Card A1201. Sample starts of a chat for the tests and the pictures of the
// steps (CONTRACTS-12.md 8.10): one chat in each state, made by the reducer
// from the events that the host sends (`ChatStore.reset`, then
// `ChatStore.apply` for each). The servers and hooks are those of the
// host of 76.1 of docs/TODO.md. No secret, no path of a real machine.

public enum StartStepsSamples {
    /// The states of the pictures, by the word of `BastionApp --fixture --start-steps`.
    public static let names = ["prepare", "collapsed", "expanded", "finished", "cause", "auth-error"]

    /// The chat "Tie-break rule" in the state of `name`, one of `names`.
    /// `nil`: no such state. Each starts with an exchange that ended before
    /// (a question, its answer), after which Claude's process ended: the
    /// next prompt starts it again.
    ///
    /// - "prepare": the next prompt waits in the queue and the engine
    ///   prepares the workspace (0.4 s): the chat is still `exited`.
    /// - "collapsed" and "expanded": the message was delivered after
    ///   startup hooks of 32.1 s (stripe 31.4 s), and the MCP servers
    ///   connect for 12 s: 2 connected, 34 need a sign-in, 9 failed, 7
    ///   connect still. (The view opens the steps.)
    /// - "finished": that start ended after 52 s, the startup hooks the
    ///   slowest (32 s); the answer and the end of the turn.
    /// - "cause": a start of 38 s whose slowest step is the MCP servers
    ///   (31 s, 50 did not connect, 7 of them after the timeout of 30 s);
    ///   the answer and the end of the turn.
    /// - "auth-error": the first reply failed with three retries of a 401,
    ///   the notice of CONTRACTS-12.md 7 with the action `login`, and the
    ///   turn failed.
    public static func state(_ name: String) -> ChatState? {
        switch name {
        case "prepare": prepare()
        case "collapsed", "expanded": connecting()
        case "finished": finished()
        case "cause": slowServers()
        case "auth-error": authError()
        default: nil
        }
    }

    /// The ID of the start of each sample.
    public static let startID = "6f1c2a9e-4b7d-4e21-9a3f-0c58d2e7b419"
    /// 12 Nov 2026, 2:22:00 PM in UTC: the start begins.
    public static let startedMs: UInt64 = 1_794_493_320_000

    /// The prompt waits, and the engine prepares the workspace.
    public static func prepare() -> ChatState {
        var log = Log()
        log.accept()
        var steps = base()
        steps.steps = [step("prepare", .running, offset: 0)] + pending(["spawn", "hooks", "checkpoint", "mcp", "first_reply"])
        log.tsMs = startedMs + 380
        log.transient(.startSteps(steps))
        return log.state
    }

    /// The MCP servers connect, 12.3 s after their step began.
    public static func connecting() -> ChatState {
        var log = Log()
        log.accept()
        log.tsMs = startedMs + slowHooksEnd
        log.deliver()
        var steps = base()
        var mcp = step("mcp", .running, offset: slowHooksEnd)
        mcp.children =
            connected.enumerated().map { child($0.element, "connected", ms: [420, 1_830][$0.offset]) }
            + needsAuth.map { child($0, "needs_auth") }
            + failed.prefix(9).map { child($0, "failed", ms: 3) }
            + failed.dropFirst(9).map { child($0, "pending") }
        steps.steps = early(slowHooks: true) + [mcp, step("first_reply", .pending, offset: 0)]
        log.tsMs = startedMs + slowHooksEnd + 12_300
        log.transient(.startSteps(steps))
        return log.state
    }

    /// The start of `connecting` ended after 52 s, its startup hooks the
    /// slowest; the answer came.
    public static func finished() -> ChatState {
        var log = Log()
        log.accept()
        log.tsMs = startedMs + slowHooksEnd
        log.deliver()
        var steps = base()
        var mcp = step("mcp", .done, offset: slowHooksEnd, ms: 17_020)
        // The 7 that still connected at 12 s were refused at last.
        mcp.children = servers(lateFailure: 16_880, code: "ECONNREFUSED")
        steps.steps = early(slowHooks: true) + [mcp, step("first_reply", .done, offset: slowHooksEnd + 17_020, ms: 2_350)]
        finish(&steps, total: 52_000)
        log.tsMs = startedMs + 52_000
        log.stored(.startSteps(steps))
        log.answer(after: 9_000, worked: 61_400)
        return log.state
    }

    /// A start of 38 s whose MCP servers were the slowest: 50 did not
    /// connect; the answer came.
    public static func slowServers() -> ChatState {
        var log = Log()
        log.accept()
        log.tsMs = startedMs + quickHooksEnd
        log.deliver()
        var steps = base()
        var mcp = step("mcp", .done, offset: quickHooksEnd, ms: 30_900)
        mcp.children = servers(lateFailure: 30_012, code: "ETIMEDOUT")
        steps.steps = early(slowHooks: false) + [mcp, step("first_reply", .done, offset: quickHooksEnd + 30_900, ms: 2_900)]
        finish(&steps, total: 38_230)
        log.tsMs = startedMs + 38_230
        log.stored(.startSteps(steps))
        log.answer(after: 9_000, worked: 47_200)
        return log.state
    }

    /// The login of the account expired: the first reply failed.
    public static func authError() -> ChatState {
        var log = Log()
        log.accept()
        log.tsMs = startedMs + quickHooksEnd
        log.deliver()
        var steps = base()
        var mcp = step("mcp", .done, offset: quickHooksEnd, ms: 1_240)
        mcp.children = servers(lateFailure: 1_180, code: "ECONNREFUSED")
        var reply = step("first_reply", .failed, offset: quickHooksEnd + 1_240, ms: 9_410)
        reply.children = (1...3).map { attempt in
            var retry = child("Retry \(attempt) of 10", "retry")
            retry.detail = "401 authentication_failed"
            return retry
        }
        steps.steps = early(slowHooks: false) + [mcp, reply]
        finish(&steps, total: 15_080)
        log.tsMs = startedMs + 15_080
        log.stored(.startSteps(steps))

        var notice = BNNotice()
        notice.level = .error
        notice.text = "Claude is not logged in on Home Mac for account a. Log in again."
        notice.action = "login"
        log.stored(.notice(notice))
        var ended = BNTurnCompleted()
        ended.status = .failed
        ended.errorCategory = "agent"
        ended.errorMessage = "Failed to authenticate: OAuth session expired and could not be refreshed"
        ended.durationMs = 15_400
        log.stored(.turnCompleted(ended))
        log.stored(.sessionState(sessionState(.idle)))
        return log.state
    }

    // MARK: - Private

    private static let model = "claude-opus-5-5"
    private static let promptID = "p1"
    private static let prompt = "Add a tie-break rule to the standings: two people with the same steps share a rank, and the next one skips."
    private static let reply =
        "Done. Two people with the same steps now share a rank, and the next person skips one: 1, 1, 3. The standings route sends `tiedWith` for each row."

    /// The end of the checkpoint, where the MCP servers begin: after hooks
    /// of 32.1 s, or of 3.4 s.
    private static let slowHooksEnd: UInt64 = 32_630
    private static let quickHooksEnd: UInt64 = 4_430

    /// The servers of `system/init` on the host of 76.1: 2 connected, 34
    /// that need a sign-in, 16 that failed.
    private static let connected = ["bastion", "claude.ai Linear"]
    private static let needsAuth = [
        "claude.ai Airtable", "claude.ai Asana", "claude.ai Atlassian", "claude.ai Box", "claude.ai Canva", "claude.ai ClickUp", "claude.ai Cloudflare",
        "claude.ai Figma", "claude.ai Gmail", "claude.ai Google Calendar", "claude.ai Google Drive", "claude.ai HubSpot", "claude.ai Intercom",
        "claude.ai Jam", "claude.ai Monday", "claude.ai Notion", "claude.ai PayPal", "claude.ai Plaid", "claude.ai Sentry", "claude.ai Square",
        "claude.ai Stripe", "claude.ai Vercel", "claude.ai Webflow", "claude.ai Zapier", "plugin:brand-voice:notion", "plugin:customer-support:intercom",
        "plugin:data:bigquery", "plugin:design:figma", "plugin:marketing:slack", "plugin:product-management:linear", "plugin:product-management:notion",
        "plugin:productivity:notion", "plugin:sales:hubspot", "plugin:sales:slack",
    ]
    /// The first 9 fail at once (no address in Claude Code), the last 7 later.
    private static let failed = [
        "plugin:brand-voice:google-drive", "plugin:cowork-plugin-management:gmail", "plugin:customer-support:gmail", "plugin:data:gmail",
        "plugin:data:google-drive", "plugin:design:google-drive", "plugin:marketing:gmail", "plugin:marketing:google-drive",
        "plugin:product-management:gmail", "plugin:marketing:google-calendar", "plugin:productivity:gmail", "plugin:productivity:google-calendar",
        "plugin:productivity:google-drive", "plugin:sales:gmail", "plugin:sales:google-calendar", "plugin:sales:google-drive",
    ]

    /// Every server at the end of the step, as `system/init` gives them:
    /// the last 7 failed after `lateFailure` ms with `code`.
    private static func servers(lateFailure: UInt64, code: String) -> [BNStartStepChild] {
        connected.enumerated().map { child($0.element, "connected", ms: [420, 1_830][$0.offset]) }
            + needsAuth.map { child($0, "needs_auth") }
            + failed.prefix(9).map { child($0, "failed", ms: 3) }
            + failed.dropFirst(9).map { name in
                var server = child(name, "failed", ms: lateFailure)
                server.detail = code
                return server
            }
    }

    /// The first four steps: the engine's work, Claude's start with its
    /// version, its startup hooks (four fast ones, and stripe, slow or
    /// not), and the checkpoint.
    private static func early(slowHooks: Bool) -> [BNStartStep] {
        let hooksMs: UInt64 = slowHooks ? 32_100 : 3_400
        var hooks = step("hooks", .done, offset: 430, ms: hooksMs)
        hooks.children = [
            child("stripe", "ok", ms: slowHooks ? 31_400 : 3_120), child("codex", "ok", ms: 180), child("security-guidance", "ok", ms: 150),
            child("caveman", "ok", ms: 90), child("ponytail", "ok", ms: 60),
        ]
        var spawn = step("spawn", .done, offset: 120, ms: 310)
        spawn.detail = "2.1.322"
        let checkpoint = step("checkpoint", .done, offset: 430 + hooksMs, ms: slowHooks ? 100 : 600)
        return [step("prepare", .done, offset: 0, ms: 120), spawn, hooks, checkpoint]
    }

    private static func base() -> BNStartSteps {
        var steps = BNStartSteps()
        steps.startID = startID
        steps.startedMs = startedMs
        return steps
    }

    private static func finish(_ steps: inout BNStartSteps, total: UInt64) {
        steps.done = true
        steps.totalMs = total
        steps.mcpConnected = UInt32(connected.count)
        steps.mcpNeedsAuth = UInt32(needsAuth.count)
        steps.mcpFailed = UInt32(failed.count)
    }

    private static func step(_ id: String, _ state: BNStartStepState, offset: UInt64, ms: UInt64? = nil) -> BNStartStep {
        var step = BNStartStep()
        step.id = id
        step.state = state
        step.offsetMs = offset
        if let ms { step.durationMs = ms }
        return step
    }

    private static func pending(_ ids: [String]) -> [BNStartStep] {
        ids.map { step($0, .pending, offset: 0) }
    }

    private static func child(_ name: String, _ status: String, ms: UInt64? = nil) -> BNStartStepChild {
        var child = BNStartStepChild()
        child.name = name
        child.status = status
        if let ms { child.durationMs = ms }
        return child
    }

    private static func completed(_ item: BNItem) -> BNItemCompleted {
        var body = BNItemCompleted()
        body.item = item
        return body
    }

    private static func sessionState(_ state: BNSessionState) -> BNSessionStateChanged {
        var body = BNSessionStateChanged()
        body.state = state
        return body
    }

    /// The events of the sample, applied as they are made.
    private struct Log {
        var state = ChatState()
        var seq: UInt64 = 0
        var tsMs = StartStepsSamples.startedMs
        var turn = ""

        /// The chat "Tie-break rule" with the exchange before: a question
        /// at 2:15 PM, its answer, and Claude's process that ended after idle.
        init() {
            var reset = BNSessionReset()
            reset.chat.chatID = "chat-tie-rule"
            reset.chat.workspaceID = "ws-standings"
            reset.chat.agent = "claude"
            reset.chat.account = "a"
            reset.chat.title = "Tie-break rule"
            reset.chat.model = "opus"
            reset.chat.effort = "xhigh"
            reset.chat.state = .exited
            reset.chat.createdMs = StartStepsSamples.startedMs - 480_000
            reset.chat.activeMs = StartStepsSamples.startedMs
            ChatStore.reset(&state, reset)

            tsMs = StartStepsSamples.startedMs - 420_000
            let question = "Why do two people with the same steps get different ranks in the standings?"
            accept(id: "p0", text: question)
            deliver(id: "p0", text: question, turn: "t0")
            let why = "The rank counts every member whose total is greater than or equal to yours, so a tie pushes both people down a place."
            answer(why + " Counting only the people above you, then adding one, gives 1, 1, 3.", after: 14_000, worked: 21_400)
            tsMs += 300_000
            stored(.sessionExited(BNSessionExited()))
            stored(.sessionState(StartStepsSamples.sessionState(.exited)))
            tsMs = StartStepsSamples.startedMs
            turn = ""
        }

        mutating func stored(_ body: BNAgentEvent.OneOf_Body, item: String = "") {
            seq += 1
            var event = make(body, item: item)
            event.seq = seq
            ChatStore.apply(&state, event)
        }

        mutating func transient(_ body: BNAgentEvent.OneOf_Body) {
            ChatStore.apply(&state, make(body, item: ""))
        }

        private func make(_ body: BNAgentEvent.OneOf_Body, item: String) -> BNAgentEvent {
            var event = BNAgentEvent()
            event.tsMs = tsMs
            event.turnID = turn
            event.itemID = item
            event.body = body
            return event
        }

        /// A prompt is accepted: it waits in the queue.
        mutating func accept(id: String = StartStepsSamples.promptID, text: String = StartStepsSamples.prompt) {
            var accepted = BNPromptEvent()
            accepted.promptID = id
            accepted.state = .accepted
            var block = BNPromptBlock()
            block.text = text
            accepted.blocks = [block]
            stored(.prompt(accepted))
        }

        /// A prompt goes to the agent (CONTRACTS-3.md 6.4): the end of the checkpoint step.
        mutating func deliver(id: String = StartStepsSamples.promptID, text: String = StartStepsSamples.prompt, turn: String = "t1") {
            self.turn = turn
            var started = BNTurnStarted()
            started.promptID = id
            stored(.turnStarted(started))
            var delivered = BNPromptEvent()
            delivered.promptID = id
            delivered.state = .delivered
            stored(.prompt(delivered))
            var block = BNPromptBlock()
            block.text = text
            var message = BNItem()
            message.itemID = "prompt-\(id)"
            message.kind = .userMessage
            message.blocks = [block]
            stored(.itemCompleted(StartStepsSamples.completed(message)), item: message.itemID)
            stored(.sessionState(StartStepsSamples.sessionState(.running)))
        }

        /// The answer of the turn that runs, `after` ms from now, and the
        /// end of that turn, which took `worked` ms.
        mutating func answer(_ text: String = StartStepsSamples.reply, after: UInt64, worked: UInt64) {
            var item = BNItem()
            item.itemID = "msg-\(turn)/0"
            item.kind = .assistantText
            item.model = StartStepsSamples.model
            item.text = text
            tsMs += after
            stored(.itemCompleted(StartStepsSamples.completed(item)), item: item.itemID)
            var ended = BNTurnCompleted()
            ended.status = .completed
            ended.durationMs = worked
            stored(.turnCompleted(ended))
            stored(.sessionState(StartStepsSamples.sessionState(.idle)))
        }
    }
}

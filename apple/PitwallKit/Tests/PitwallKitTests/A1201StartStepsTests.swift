import Foundation
import Testing

@testable import PitwallKit

// Tests of card A1201 (CONTRACTS-12.md 8.11): the steps of the start of a
// chat as values, from the events of a scripted start.

private let utc = TimeZone(identifier: "UTC") ?? .gmt
private let posix = Locale(identifier: "en_US_POSIX")
private let started: UInt64 = 1_794_493_320_000

private func step(_ id: String, _ state: PWStartStepState, offset: UInt64 = 0, ms: UInt64? = nil, detail: String = "", children: [PWStartStepChild] = []) -> PWStartStep {
    var step = PWStartStep()
    step.id = id
    step.state = state
    step.offsetMs = offset
    if let ms { step.durationMs = ms }
    step.detail = detail
    step.children = children
    return step
}

private func child(_ name: String, _ status: String, ms: UInt64? = nil, detail: String = "") -> PWStartStepChild {
    var child = PWStartStepChild()
    child.name = name
    child.status = status
    if let ms { child.durationMs = ms }
    child.detail = detail
    return child
}

private func steps(_ list: [PWStartStep], done: Bool = false, total: UInt64? = nil, id: String = "s-1") -> PWStartSteps {
    var steps = PWStartSteps()
    steps.startID = id
    steps.startedMs = started
    steps.steps = list
    steps.done = done
    if let total { steps.totalMs = total }
    return steps
}

/// The six steps with `prepare` to `upTo` (excluded) done in 0.1 s each, `upTo` running, the rest pending.
private func running(_ upTo: String, at offset: UInt64 = 500) -> [PWStartStep] {
    let ids = ["prepare", "spawn", "hooks", "checkpoint", "mcp", "first_reply"]
    let index = ids.firstIndex(of: upTo) ?? 0
    return ids.enumerated().map { place, id in
        if place < index { return step(id, .done, offset: UInt64(place) * 100, ms: 100) }
        if place == index { return step(id, .running, offset: offset) }
        return step(id, .pending)
    }
}

private func event(_ body: PWAgentEvent.OneOf_Body, seq: UInt64 = 0, ts: UInt64 = 0) -> PWAgentEvent {
    var event = PWAgentEvent()
    event.seq = seq
    event.tsMs = ts
    event.body = body
    return event
}

private func chat(_ session: PWSessionState) -> ChatState {
    var state = ChatState()
    var reset = PWSessionReset()
    reset.chat.chatID = "c1"
    reset.chat.agent = "claude"
    reset.chat.state = session
    ChatStore.reset(&state, reset)
    return state
}

private func workingRows(_ state: ChatState) -> [WorkingRow] {
    ChatRows.make(state, timeZone: utc, locale: posix).compactMap { if case .working(let row) = $0 { row } else { nil } }
}

// MARK: - The label and the time of the step that runs

@Test func a1201_theLabelAndTimeOfTheCurrentStep() throws {
    let labels = ["prepare", "spawn", "hooks", "checkpoint", "mcp", "first_reply"].map { StartSteps.row(steps(running($0)), eventTsMs: 0).title }
    #expect(labels == ["Preparing workspace", "Start Claude", "Startup hooks", "Checkpoint", "Connecting MCP servers", "First reply"])

    // The MCP servers run for 12.3 s when the host sends the event.
    let row = StartSteps.row(steps(running("mcp", at: 4_430)), eventTsMs: started + 4_430 + 12_300)
    #expect(row.current == "mcp" && !row.done && !row.failed)
    let mcp = try #require(row.currentStep)
    #expect(mcp.mark == .running && mcp.label == "MCP servers" && mcp.time.isEmpty)
    #expect(mcp.clock == StartClock(sinceMs: started + 4_430, atEventMs: 12_300))
    #expect(StartSteps.time(mcp.clock?.atEventMs ?? 0) == "12 s")
    // An event with no time counts from the step's start on the clock of the view.
    #expect(StartSteps.row(steps(running("mcp")), eventTsMs: 0).currentStep?.clock?.atEventMs == nil)
    // An event older than the step's start counts from 0.
    #expect(StartSteps.row(steps(running("mcp", at: 9_000)), eventTsMs: started + 1).currentStep?.clock?.atEventMs == 0)

    // One decimal under 10 s, whole seconds above, each rounded.
    let times = [0, 49, 120, 3_120, 9_940, 9_949, 9_950, 12_300, 12_500, 31_400, 83_400].map { StartSteps.time($0) }
    #expect(times == ["0.0 s", "0.0 s", "0.1 s", "3.1 s", "9.9 s", "9.9 s", "10 s", "12 s", "13 s", "31 s", "83 s"])

    // The marks of the six steps, and the version of Claude.
    var list = running("hooks")
    list[1].detail = "2.1.330"
    let lines = StartSteps.row(steps(list), eventTsMs: 0).steps
    #expect(lines.map(\.mark) == [.done, .done, .running, .pending, .pending, .pending])
    #expect(lines.map(\.label) == ["Prepare workspace", "Start Claude", "Startup hooks", "Checkpoint", "MCP servers", "First reply"])
    #expect(lines[1].detail == "2.1.330" && lines[0].time == "0.1 s" && lines[3].time.isEmpty)
}

@Test func a1201_noBlankChatFromThePrepareStepAndTheRowOfOtherAgents() {
    // The first transient event: the chat is still `exited`, the row says what the engine does.
    var state = chat(.exited)
    ChatStore.apply(&state, event(.startSteps(steps(running("prepare", at: 0))), ts: started + 380))
    let rows = workingRows(state)
    #expect(rows.map(\.text) == ["Preparing workspace"] && rows.first?.id == "working")
    #expect(rows.first?.start?.currentStep?.clock?.atEventMs == 380)
    #expect(state.lastSeq == 0, "a transient event moves no position")

    // A chat with no steps (Codex, ACP, an engine of an older part) keeps its row.
    #expect(workingRows(chat(.starting)) == [WorkingRow(id: "working", gapAbove: .none, text: "Starting \(AgentKinds.claude.name)")])
    #expect(workingRows(chat(.running)).map(\.text) == ["Working"])
    #expect(workingRows(chat(.exited)).isEmpty)
}

// MARK: - The hooks

@Test func a1201_theHooksUnderOneSecondFoldIntoOneRow() {
    let hooks = [
        child("codex", "ok", ms: 180), child("stripe", "ok", ms: 31_400), child("security-guidance", "ok", ms: 150), child("caveman", "ok", ms: 90),
        child("ponytail", "ok", ms: 60),
    ]
    let lines = StartSteps.hookLines(hooks)
    #expect(lines.map(\.name) == ["stripe", "codex · security-guidance · caveman · ponytail"])
    #expect(lines.map(\.time) == ["31 s", "0.2 s"], "the fold has the largest of its times")

    // A failed hook is never folded, the slowest come first, a hook with no time is on its own line.
    let mixed = StartSteps.hookLines([
        child("a", "ok", ms: 1_200), child("b", "failed", ms: 40), child("c", "ok", ms: 4_000), child("d", "ok", ms: 999), child("e", "ok"),
    ])
    #expect(mixed.map(\.name) == ["c", "a", "b", "e", "d"])
    #expect(mixed.map(\.detail) == ["", "", "failed", "", ""])
    #expect(mixed.map(\.time) == ["4.0 s", "1.2 s", "0.0 s", "", "1.0 s"], "one fast hook alone is its own line")

    // The step shows the hooks that went well of all.
    var list = running("checkpoint")
    list[2] = step("hooks", .done, offset: 200, ms: 31_700, children: hooks + [child("broken", "failed", ms: 20)])
    let line = StartSteps.row(steps(list), eventTsMs: 0).steps[2]
    #expect(line.detail == "5/6" && line.children.map(\.name) == ["stripe", "broken", "codex · security-guidance · caveman · ponytail"])
    #expect(StartSteps.row(steps(running("checkpoint")), eventTsMs: 0).steps[2].detail.isEmpty, "no hook: no count")
}

// MARK: - The servers

@Test func a1201_theServersAreGroupedByStatusInTheirOrder() {
    let servers = [
        child("linear", "connected", ms: 1_830), child("notion", "needs_auth"), child("zeta", "disabled"), child("gmail", "failed", ms: 3),
        child("drive", "failed", ms: 30_012, detail: "ETIMEDOUT"), child("sentry", "pending"), child("asana", "needs_auth"), child("alpha", "connected", ms: 420),
        child("beta", "other-status"),
    ]
    let groups = StartSteps.serverGroups(servers)
    #expect(groups.map(\.id) == ["failed", "needs_auth", "pending", "connected", "disabled", "other-status"])
    #expect(groups.map(\.title) == ["Failed", "Need sign-in", "Connecting", "Connected", "Disabled", "Other-status"])
    #expect(groups.map(\.closedAtFirst) == [true, true, false, false, false, false])
    #expect(groups[0].servers.map(\.name) == ["drive", "gmail"] && groups[0].servers.map(\.detail) == ["ETIMEDOUT", ""])
    #expect(groups[0].servers.map(\.time) == ["30 s", "0.0 s"])
    #expect(groups[1].servers.map(\.name) == ["asana", "notion"] && groups[1].servers.allSatisfy(\.time.isEmpty))
    #expect(groups[3].servers.map(\.name) == ["alpha", "linear"])

    // The step `mcp` carries them; no other step has groups.
    var list = running("mcp")
    list[4].children = servers
    let row = StartSteps.row(steps(list), eventTsMs: 0)
    #expect(row.steps[4].groups == groups && row.steps.filter { !$0.groups.isEmpty }.count == 1)
}

@Test func a1201_theCountsLine() {
    // From `system/init`.
    var done = steps(running("first_reply"))
    done.mcpConnected = 2
    done.mcpNeedsAuth = 34
    done.mcpFailed = 16
    #expect(StartSteps.counts(done) == "2 connected · 34 need sign-in · 16 failed")
    done.mcpNeedsAuth = 1
    done.mcpFailed = 0
    done.mcpOther = 3
    #expect(StartSteps.counts(done) == "2 connected · 1 needs sign-in · 3 other")

    // Before it came: the statuses of the servers of the debug file.
    var list = running("mcp")
    list[4].children = [child("a", "connected"), child("b", "pending"), child("c", "pending"), child("d", "failed"), child("e", "needs_auth"), child("f", "needs_auth")]
    let live = steps(list)
    #expect(StartSteps.counts(live) == "1 connected · 2 need sign-in · 1 failed · 2 connecting")
    #expect(StartSteps.row(live, eventTsMs: 0).steps[4].detail == "1 connected · 2 need sign-in · 1 failed · 2 connecting")
    #expect(StartSteps.counts(steps(running("mcp"))).isEmpty)
}

// MARK: - The cause

@Test func a1201_theCauseLineAndItsButton() {
    func finished(mcp: UInt64, hooks: UInt64, hookChildren: [PWStartStepChild] = [], needsAuth: UInt32 = 34, failed: UInt32 = 16) -> PWStartSteps {
        var list = [
            step("prepare", .done, offset: 0, ms: 100), step("spawn", .done, offset: 100, ms: 300),
            step("hooks", .done, offset: 400, ms: hooks, children: hookChildren), step("checkpoint", .done, offset: 400 + hooks, ms: 700),
        ]
        list.append(step("mcp", .done, offset: 1_100 + hooks, ms: mcp))
        list.append(step("first_reply", .done, offset: 1_100 + hooks + mcp, ms: 2_000))
        var result = steps(list, done: true, total: 3_100 + hooks + mcp)
        result.mcpConnected = 2
        result.mcpNeedsAuth = needsAuth
        result.mcpFailed = failed
        return result
    }

    let slowServers = StartSteps.row(finished(mcp: 24_800, hooks: 3_000), eventTsMs: 0)
    #expect(slowServers.cause == StartCause(text: "50 MCP servers did not connect (34 need sign-in, 16 failed)", opensServers: true))
    #expect(StartSteps.row(finished(mcp: 24_800, hooks: 3_000, needsAuth: 1, failed: 0), eventTsMs: 0).cause?.text == "1 MCP server did not connect (1 needs sign-in)")
    #expect(StartSteps.row(finished(mcp: 24_800, hooks: 3_000, needsAuth: 0, failed: 16), eventTsMs: 0).cause?.text == "16 MCP servers did not connect (16 failed)")
    #expect(StartSteps.row(finished(mcp: 24_800, hooks: 3_000, needsAuth: 0, failed: 0), eventTsMs: 0).cause == nil, "every server connected")

    let hooks = [child("stripe", "ok", ms: 31_400), child("codex", "ok", ms: 200)]
    let slowHooks = StartSteps.row(finished(mcp: 2_000, hooks: 32_100, hookChildren: hooks), eventTsMs: 0)
    #expect(slowHooks.cause == StartCause(text: "The startup hook stripe took 31 s", opensServers: false))
    #expect(StartSteps.row(finished(mcp: 2_000, hooks: 32_100), eventTsMs: 0).cause == nil, "no hook named")

    // At most START_CAUSE_AFTER: no cause.
    #expect(StartSteps.row(finished(mcp: 6_000, hooks: 900), eventTsMs: 0).cause == nil)
    #expect(StartSteps.row(finished(mcp: 7_000, hooks: 0), eventTsMs: 0).cause != nil, "10.0 s is not above 10 s, 10.1 s is")
}

// MARK: - The folded line

@Test func a1201_theFoldedLineComesFromTheStoredEvent() throws {
    var state = chat(.exited)
    var live = steps(running("mcp", at: 4_430))
    ChatStore.apply(&state, event(.startSteps(live), ts: started + 9_000))
    #expect(state.startSteps == live && state.startStepsTsMs == started + 9_000)

    // The start ends: the stored event, the start that ran is no more.
    let final = try #require(StartStepsSamples.slowServers().entries.compactMap { if case .start(let steps) = $0.body { steps } else { nil } }.first)
    var stored = final
    stored.startID = "s-1"
    ChatStore.apply(&state, event(.startSteps(stored), seq: 1, ts: started + 38_230))
    #expect(state.startSteps == nil && state.entries.map(\.id) == ["start-s-1"])
    let row = try #require(workingRows(state).first)
    #expect(row.id == "start-s-1" && row.text == "Started in 38 s · slowest: MCP servers 31 s")
    #expect(row.start?.done == true && row.start?.titleAccent == "31 s" && row.start?.current == nil)
    #expect(row.start?.steps.map(\.time) == ["0.1 s", "0.3 s", "3.4 s", "0.6 s", "31 s", "2.9 s"])
    #expect(row.start?.steps.map(\.timeAccent) == [false, false, false, false, true, false])
    #expect(workingRows(state).count == 1, "no working row: the chat is not running")

    // A transient event of that start that comes late changes nothing.
    live.startID = "s-1"
    ChatStore.apply(&state, event(.startSteps(live), ts: started + 39_000))
    #expect(state.startSteps == nil)

    // A chat read again later: the same line from the same stored event.
    var again = chat(.idle)
    again.oldestSeq = 2
    #expect(ChatStore.prepend(&again, [event(.startSteps(stored), seq: 1, ts: started + 38_230)]))
    #expect(workingRows(again) == workingRows(state))

    // A start that failed: "Start failed · <step>".
    var failed = stored
    failed.steps[5].state = .failed
    var broken = chat(.idle)
    ChatStore.apply(&broken, event(.startSteps(failed), seq: 1))
    #expect(workingRows(broken).map(\.text) == ["Start failed · First reply"] && workingRows(broken).first?.start?.failed == true)

    // Under START_SLOWEST_ACCENT_AFTER the slowest time takes no accent.
    var quick = stored
    quick.totalMs = 1_900
    for index in quick.steps.indices { quick.steps[index].durationMs = 300 }
    quick.steps[2].durationMs = 2_000
    let quickRow = StartSteps.row(quick, eventTsMs: 0)
    #expect(quickRow.title == "Started in 1.9 s · slowest: startup hooks 2.0 s" && quickRow.titleAccent.isEmpty)
    #expect(quickRow.steps.allSatisfy { !$0.timeAccent } && quickRow.cause == nil)
}

@Test func a1201_aStoppedChatEndsTheStartThatRuns() {
    var state = chat(.running)
    ChatStore.apply(&state, event(.startSteps(steps(running("hooks"))), ts: started + 1_000))
    #expect(workingRows(state).first?.text == "Startup hooks")
    ChatStore.apply(&state, event(.sessionExited(PWSessionExited()), seq: 1))
    #expect(state.startSteps == nil)
    // A reset of the stream holds no start: the next transient event brings it back.
    ChatStore.apply(&state, event(.startSteps(steps(running("hooks"))), ts: started + 1_000))
    ChatStore.reset(&state, PWSessionReset())
    #expect(state.startSteps == nil)
}

// MARK: - Times of a bad host

/// Every time of `steps` set to `value`: the start, each step's offset and
/// duration, each child's duration, the total.
private func everyTime(_ steps: inout PWStartSteps, _ value: UInt64) {
    steps.startedMs = value
    steps.totalMs = value
    for index in steps.steps.indices {
        steps.steps[index].offsetMs = value
        steps.steps[index].durationMs = value
        for child in steps.steps[index].children.indices { steps.steps[index].children[child].durationMs = value }
    }
}

@Test func a1201_timesAtTheEndOfUInt64NeverStopTheApp() throws {
    // Swift traps on an overflow: a stored event with such times would stop the app at each opening of its chat.
    #expect(StartSteps.time(.max) == "> 99 h" && StartSteps.time(.max - 1) == "> 99 h")
    #expect(StartSteps.time(99 * 3_600_000) == "356400 s" && StartSteps.time(99 * 3_600_000 + 1) == "> 99 h")

    for huge in [UInt64.max, UInt64.max - 1] {
        let hooks = [child("stripe", "ok", ms: huge), child("codex", "ok", ms: huge), child("broken", "failed", ms: huge)]
        let servers = [child("a", "failed", ms: huge), child("b", "connected", ms: huge), child("c", "pending", ms: huge)]
        var list = running("mcp")
        list[2].children = hooks
        list[4].children = servers
        list[5].children = [child("Retry 1 of 10", "retry", ms: huge)]
        var live = steps(list)
        everyTime(&live, huge)
        live.clearTotalMs()
        live.mcpConnected = .max
        live.mcpNeedsAuth = .max
        live.mcpFailed = .max
        live.mcpOther = .max

        // The start that runs, on an event at the end of time.
        var state = chat(.exited)
        ChatStore.apply(&state, event(.startSteps(live), ts: huge))
        let runs = try #require(workingRows(state).first?.start)
        #expect(runs.title == "Connecting MCP servers" && runs.currentStep?.clock?.sinceMs == .max, "the sum stops at the end")
        #expect(runs.clock?.atEventMs == 0 && runs.steps[2].time == "> 99 h")
        #expect(StartSteps.row(live, eventTsMs: 0).currentStep?.clock?.atEventMs == nil)

        // The stored event, with no total (from offset + duration) and with one: the folded line.
        var ended = live
        ended.done = true
        ended.steps[4].state = .done
        // The MCP servers the slowest: the cause counts the servers of `system/init`.
        for index in ended.steps.indices where index != 4 { ended.steps[index].durationMs = huge - 1 }
        ChatStore.apply(&state, event(.startSteps(ended), seq: 1, ts: huge))
        let line = try #require(workingRows(state).first)
        #expect(line.text == "Started in > 99 h · slowest: MCP servers > 99 h" && line.start?.titleAccent == "> 99 h")
        #expect(line.start?.cause?.opensServers == true)
        #expect(line.start?.cause?.text == "8589934590 MCP servers did not connect (4294967295 need sign-in, 4294967295 failed)")
        ended.totalMs = huge
        #expect(StartSteps.row(ended, eventTsMs: huge).title == line.text)
        #expect(!ChatRows.make(state, timeZone: utc, locale: posix).isEmpty)
    }
}

// MARK: - The samples of the pictures

@Test func a1201_theSamplesOfThePictures() throws {
    #expect(StartStepsSamples.names.allSatisfy { StartStepsSamples.state($0) != nil } && StartStepsSamples.state("other") == nil)
    #expect(StartStepsSamples.names == ["prepare", "collapsed", "expanded", "finished", "cause", "auth-error"])

    // Each chat holds the exchange before, then Claude starts again.
    let prepareState = try #require(StartStepsSamples.state("prepare"))
    let prepareRows = ChatRows.make(prepareState, timeZone: utc, locale: posix)
    #expect(prepareRows.map(\.id).first == "prompt-p0" && prepareRows.map(\.id).last == "working")
    let prepare = try #require(workingRows(prepareState).first)
    #expect(prepare.text == "Preparing workspace")
    #expect(StartStepsSamples.prepare().queue.map(\.id) == ["p1"] && StartStepsSamples.prepare().sessionState == .exited)

    // The owner's picture of 76.3: hooks of 32 s, the MCP servers connect for 12 s.
    let connecting = try #require(workingRows(StartStepsSamples.connecting()).first?.start)
    #expect(connecting.title == "Connecting MCP servers" && connecting.currentStep?.clock?.atEventMs == 12_300)
    #expect(connecting.clock?.atEventMs == 32_630 + 12_300, "the whole start counts from started_ms")
    #expect(connecting.steps[4].detail == "2 connected · 34 need sign-in · 9 failed · 7 connecting")
    #expect(connecting.steps[2].children.map(\.name) == ["stripe", "codex · security-guidance · caveman · ponytail"])
    #expect(connecting.steps[2].children.map(\.time) == ["31 s", "0.2 s"] && connecting.steps[2].timeAccent)

    let finished = try #require(workingRows(StartStepsSamples.finished()).first)
    #expect(finished.text == "Started in 52 s · slowest: startup hooks 32 s" && finished.start?.titleAccent == "32 s")
    #expect(finished.start?.cause == StartCause(text: "The startup hook stripe took 31 s", opensServers: false))
    #expect(finished.start?.clock == nil)

    let cause = try #require(workingRows(StartStepsSamples.slowServers()).first)
    #expect(cause.text == "Started in 38 s · slowest: MCP servers 31 s")
    #expect(cause.start?.cause == StartCause(text: "50 MCP servers did not connect (34 need sign-in, 16 failed)", opensServers: true))

    let auth = StartStepsSamples.authError()
    let rows = ChatRows.make(auth, timeZone: utc, locale: posix)
    let notice = try #require(rows.compactMap { if case .notice(let row) = $0 { row } else { nil } }.first)
    #expect(notice.level == .error && notice.action == "login" && notice.text == "Claude is not logged in on Home Mac for account a. Log in again.")
    #expect(NoticeActions.buttons(action: notice.action, subject: notice.subject, text: notice.text, context: NoticeContext()) == [NoticeButton(title: "Log in…", action: .logIn)])
    let line = try #require(workingRows(auth).first)
    #expect(line.text == "Start failed · First reply")
    #expect(line.start?.steps[5].children.map(\.name) == ["Retry 1 of 10", "Retry 2 of 10", "Retry 3 of 10"])
    #expect(line.start?.steps[5].children.allSatisfy { $0.detail == "401 authentication_failed" } == true)
    // A failed start shows its red alone: no time in the accent.
    #expect(line.start?.steps.allSatisfy { !$0.timeAccent } == true && line.start?.titleAccent.isEmpty == true)
    // The order of the transcript: the message, the folded line, the notice, the failed turn.
    #expect(Array(rows.map(\.id).suffix(4)) == ["prompt-p1", "start-\(StartStepsSamples.startID)", notice.id, "turn-t1"])
}

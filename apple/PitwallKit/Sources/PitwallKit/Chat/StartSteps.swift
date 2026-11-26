import Foundation

// Card A1201. The steps of the start of a chat as a view draws them: plain
// values made from a `StartSteps` of the host (CONTRACTS-12.md sections 2
// and 8). No AppKit here, and no color or font: the view gives each mark
// its color (the accent for the step that runs, red for a failed step,
// the theme's secondary and tertiary text for the rest).

/// What a step shows in front of its label.
public enum StartStepMark: Equatable, Sendable {
    /// ✓
    case done
    /// A spinner, in the accent color.
    case running
    /// ✕, in red.
    case failed
    /// ○
    case pending
}

/// Where the time of a step that runs counts from.
public struct StartClock: Equatable, Sendable {
    /// The start of the step on the host's clock, in milliseconds since 1970:
    /// `started_ms` + `offset_ms`.
    public var sinceMs: UInt64
    /// The time of the step when the host sent the event (`ts_ms` of the
    /// event − `sinceMs`). `nil` when the event had no time: the view then
    /// counts from `sinceMs` on its own clock.
    public var atEventMs: UInt64?

    public init(sinceMs: UInt64, atEventMs: UInt64?) {
        self.sinceMs = sinceMs
        self.atEventMs = atEventMs
    }
}

/// A line under a step: a hook, a folded group of fast hooks, a server, a retry.
public struct StartChildLine: Equatable, Sendable, Identifiable {
    /// Unique among the lines of its step.
    public var id: String
    public var name: String
    /// A failed server: its code ("ENOENT"). A retry: "401
    /// authentication_failed". A failed hook: "failed". Else empty.
    public var detail: String
    /// `StartSteps.time` of its duration. Empty: none.
    public var time: String

    public init(id: String, name: String, detail: String = "", time: String = "") {
        self.id = id
        self.name = name
        self.detail = detail
        self.time = time
    }
}

/// The servers of one status, under the step `mcp`.
public struct StartServerGroup: Equatable, Sendable, Identifiable {
    /// The status of its servers: "failed", "needs_auth", "pending",
    /// "connected" or another status of `system/init`.
    public var id: String
    /// "Failed", "Need sign-in", "Connecting", "Connected", or the status
    /// with its first letter in upper case.
    public var title: String
    public var servers: [StartChildLine]
    /// The groups `failed` and `needs_auth` are closed until the owner opens them.
    public var closedAtFirst: Bool

    public init(id: String, title: String, servers: [StartChildLine], closedAtFirst: Bool) {
        self.id = id
        self.title = title
        self.servers = servers
        self.closedAtFirst = closedAtFirst
    }
}

/// One of the six steps.
public struct StartStepLine: Equatable, Sendable, Identifiable {
    /// "prepare", "spawn", "hooks", "checkpoint", "mcp" or "first_reply".
    public var id: String
    public var mark: StartStepMark
    /// `StartSteps.label`: "Start Claude".
    public var label: String
    /// After the label, quieter: the version of `spawn` ("2.1.330"), the
    /// hooks that went well of all ("5/5"), the counts of `mcp`
    /// (`StartSteps.counts`). Else empty.
    public var detail: String
    /// `StartSteps.time` of the duration of a step that is done or failed.
    /// Empty for a step that runs (the view counts it, from `clock`) and a
    /// step that waits.
    public var time: String
    /// Set for the step that runs.
    public var clock: StartClock?
    /// The time of the slowest step, when it is above
    /// `START_SLOWEST_ACCENT_AFTER`: the view draws it in the accent color.
    public var timeAccent: Bool
    /// The hooks (fast ones folded, `StartSteps.hookLines`), the retries of
    /// `first_reply`. The servers of `mcp` are in `groups`.
    public var children: [StartChildLine]
    public var groups: [StartServerGroup]

    public init(
        id: String, mark: StartStepMark, label: String, detail: String = "", time: String = "", clock: StartClock? = nil, timeAccent: Bool = false,
        children: [StartChildLine] = [], groups: [StartServerGroup] = []
    ) {
        self.id = id
        self.mark = mark
        self.label = label
        self.detail = detail
        self.time = time
        self.clock = clock
        self.timeAccent = timeAccent
        self.children = children
        self.groups = groups
    }
}

/// Why a start was slow, and what the owner can do (CONTRACTS-12.md 8.6).
public struct StartCause: Equatable, Sendable {
    /// "50 MCP servers did not connect (34 need sign-in, 16 failed)", or
    /// "The startup hook stripe took 31 s".
    public var text: String
    /// The line has the button "MCP servers…": Settings at the Agents page,
    /// for the host of the chat.
    public var opensServers: Bool

    public init(text: String, opensServers: Bool) {
        self.text = text
        self.opensServers = opensServers
    }
}

/// The start of a chat, for its row (`WorkingRow.start`).
public struct StartRow: Equatable, Sendable {
    public var startID: String
    /// The start ended: the row is the folded line that stays in the transcript.
    public var done: Bool
    /// A step failed (also the step that ran when the owner stopped the chat).
    public var failed: Bool
    /// The step that runs, or the step that failed, or the first that waits,
    /// while the start runs. `nil` once it is `done`.
    public var current: String?
    /// The line of the row. While the start runs: the label of `current`
    /// (`StartSteps.runningLabel`). Done: "Started in 52 s · slowest:
    /// startup hooks 32 s", or "Start failed · <label>".
    public var title: String
    /// The end of `title` that the view draws in the accent color: the time
    /// of the slowest step past `START_SLOWEST_ACCENT_AFTER`. Empty: none.
    public var titleAccent: String
    /// The six steps, in their order.
    public var steps: [StartStepLine]
    /// Set for a start that is done, longer than `START_CAUSE_AFTER`, whose
    /// cause is known.
    public var cause: StartCause?
    /// While the start runs: the time of the whole start, from `started_ms`
    /// (the head of the open steps, "Starting Claude Code · 46 s"). `nil` once
    /// it is `done`.
    public var clock: StartClock?
    /// The head of the open steps while the start runs: the text of the
    /// working row of a start with no steps, "Starting <agent>" with the
    /// name of the host's registry (`ChatRows.make` sets it). Empty: the
    /// head shows `title`.
    public var head = ""

    public init(
        startID: String, done: Bool, failed: Bool, current: String?, title: String, titleAccent: String, steps: [StartStepLine], cause: StartCause?,
        clock: StartClock? = nil
    ) {
        self.startID = startID
        self.done = done
        self.failed = failed
        self.current = current
        self.title = title
        self.titleAccent = titleAccent
        self.steps = steps
        self.cause = cause
        self.clock = clock
    }

    /// The step of `current`.
    public var currentStep: StartStepLine? {
        current.flatMap { id in steps.first { $0.id == id } }
    }

    /// The key of `ChatListView.expanded` for what is open in this start:
    /// `start-<start_id>`, and after a "#" the part ("start-<id>#mcp.failed").
    public var key: String { "start-\(startID)" }
}

public enum StartSteps {
    /// The row of a start.
    ///
    /// - `eventTsMs`: `ts_ms` of the event that brought `steps`, for the
    ///   clock of the step that runs. 0: not known.
    ///
    /// Each step of `steps.steps`, in order, gives one `StartStepLine`:
    /// - `mark`: `DONE` `.done`, `RUNNING` `.running`, `FAILED` `.failed`,
    ///   any other state `.pending`.
    /// - `label`: `label(id)`.
    /// - `detail`: `spawn` its `detail` (the version); `hooks` with
    ///   children "<ok>/<all>" (the hooks whose status is "ok" of all its
    ///   hooks); `mcp` `counts(steps)`. Else empty.
    /// - `time`: of a step that is done or failed with a duration. `clock`:
    ///   of the step that runs.
    /// - `timeAccent`: the step whose duration is the largest (the first
    ///   of equals), when it is above `START_SLOWEST_ACCENT_AFTER`, in a
    ///   start where no step failed (a failed start shows its red alone).
    /// - `children`: `hooks` `hookLines`; `first_reply` one line for each
    ///   retry, its name and its detail. `groups`: `mcp` `serverGroups`.
    ///
    /// While the start runs, `clock` counts from `started_ms`, as the clock
    /// of a step counts from its start.
    ///
    /// Every text of the host goes through `ChatRows.mark`.
    public static func row(_ steps: PWStartSteps, eventTsMs: UInt64) -> StartRow {
        let slowest = slowestIndex(steps.steps)
        let anyFailed = steps.steps.contains { $0.state == .failed }
        var lines: [StartStepLine] = []
        for (index, step) in steps.steps.enumerated() {
            var line = StartStepLine(id: step.id, mark: mark(step.state), label: label(step.id))
            switch step.id {
            case "spawn": line.detail = ChatRows.mark(step.detail)
            case "hooks" where !step.children.isEmpty:
                line.detail = "\(step.children.count { $0.status == "ok" })/\(step.children.count)"
                line.children = hookLines(step.children)
            case "mcp":
                line.detail = counts(steps)
                line.groups = serverGroups(step.children)
            case "first_reply":
                line.children = step.children.enumerated().map { index, child in
                    StartChildLine(id: "retry-\(index)", name: ChatRows.mark(child.name), detail: ChatRows.mark(child.detail), time: child.hasDurationMs ? time(child.durationMs) : "")
                }
            default: break
            }
            if (step.state == .done || step.state == .failed) && step.hasDurationMs { line.time = time(step.durationMs) }
            if step.state == .running { line.clock = clock(since: sum(steps.startedMs, step.offsetMs), eventTsMs: eventTsMs) }
            line.timeAccent = !anyFailed && index == slowest && step.durationMs > accentAfterMs
            lines.append(line)
        }

        let failed = lines.first { $0.mark == .failed }
        var row = StartRow(startID: steps.startID, done: steps.done, failed: failed != nil, current: nil, title: "", titleAccent: "", steps: lines, cause: nil)
        guard steps.done else {
            let current = lines.first { $0.mark == .running } ?? failed ?? lines.first { $0.mark == .pending } ?? lines.last
            row.current = current?.id
            row.title = current.map { runningLabel($0.id) } ?? ""
            row.clock = clock(since: steps.startedMs, eventTsMs: eventTsMs)
            return row
        }
        if let failed {
            row.title = "Start failed · \(failed.label)"
            return row
        }
        let total = steps.hasTotalMs ? steps.totalMs : steps.steps.map { sum($0.offsetMs, $0.durationMs) }.max() ?? 0
        row.title = "Started in \(time(total))"
        if let slowest {
            let step = lines[slowest]
            row.title += " · slowest: \(inline(step.label)) \(step.time)"
            if step.timeAccent { row.titleAccent = step.time }
        }
        if total > causeAfterMs { row.cause = cause(steps, slowest: slowest.map { steps.steps[$0] }) }
        return row
    }

    /// The label of a step (CONTRACTS-12.md 2.2, "Shown as"): `prepare`
    /// "Prepare workspace", `spawn` "Start Claude", `hooks` "Startup
    /// hooks", `checkpoint` "Checkpoint", `mcp` "MCP servers", `first_reply`
    /// "First reply". Another ID (of a newer engine): the ID itself.
    public static func label(_ id: String) -> String {
        switch id {
        case "prepare": "Prepare workspace"
        case "spawn": "Start Claude"
        case "hooks": "Startup hooks"
        case "checkpoint": "Checkpoint"
        case "mcp": "MCP servers"
        case "first_reply": "First reply"
        default: ChatRows.mark(id)
        }
    }

    /// The label of a step while it runs, in the line of a start that
    /// runs: `prepare` "Preparing workspace" (8.7), `mcp` "Connecting MCP
    /// servers" (8.1), every other step its `label`.
    public static func runningLabel(_ id: String) -> String {
        switch id {
        case "prepare": "Preparing workspace"
        case "mcp": "Connecting MCP servers"
        default: label(id)
        }
    }

    /// A time as the steps show it: one decimal under 10 s ("0.1 s", "9.9
    /// s"), whole seconds above ("12 s", "83 s"), each rounded to the nearest.
    /// Above `longestShownMs` (no start takes 99 hours: a bad value of the
    /// host): "> 99 h".
    public static func time(_ ms: UInt64) -> String {
        guard ms <= longestShownMs else { return "> \(longestShownMs / 3_600_000) h" }
        let tenths = (ms + 50) / 100
        if tenths < 100 { return "\(tenths / 10).\(tenths % 10) s" }
        return "\((ms + 500) / 1000) s"
    }

    /// The counts of `mcp`, joined with " · ", each only when above 0:
    /// "<n> connected", "<n> need sign-in" ("1 needs sign-in"), "<n>
    /// failed", "<n> other". From the counts of `system/init`; before it
    /// came (all four are 0), from the statuses of the servers of the
    /// debug file, with "<n> connecting" for `pending`. Empty: nothing known.
    public static func counts(_ steps: PWStartSteps) -> String {
        let tally = serverTally(steps)
        var parts: [String] = []
        if tally.connected > 0 { parts.append("\(tally.connected) connected") }
        if tally.needsAuth > 0 { parts.append("\(tally.needsAuth) \(tally.needsAuth == 1 ? "needs" : "need") sign-in") }
        if tally.failed > 0 { parts.append("\(tally.failed) failed") }
        if tally.pending > 0 { parts.append("\(tally.pending) connecting") }
        if tally.other > 0 { parts.append("\(tally.other) other") }
        return parts.joined(separator: " · ")
    }

    /// The lines of the hooks (CONTRACTS-12.md 8.2): each hook that took 1 s
    /// or more, or failed, or has no time, on its own line, the slowest
    /// first ("failed" as its detail when it failed). The hooks that went
    /// well under 1 s are one last line: their names joined with " · ", in
    /// their order, with the largest of their times. A single such hook is
    /// a line of its own.
    public static func hookLines(_ children: [PWStartStepChild]) -> [StartChildLine] {
        func isFast(_ child: PWStartStepChild) -> Bool { child.status == "ok" && child.hasDurationMs && child.durationMs < fastHookMs }
        let slow = children.enumerated().filter { !isFast($0.element) }
            .sorted { ($1.element.durationMs, $0.offset) < ($0.element.durationMs, $1.offset) }
            .map { $0.element }
        let fast = children.filter(isFast)
        var lines = slow.enumerated().map { index, child in
            StartChildLine(
                id: "hook-\(index)", name: ChatRows.mark(child.name), detail: child.status == "failed" ? "failed" : "",
                time: child.hasDurationMs ? time(child.durationMs) : "")
        }
        if fast.count == 1, let child = fast.first {
            lines.append(StartChildLine(id: "hook-\(lines.count)", name: ChatRows.mark(child.name), time: time(child.durationMs)))
        } else if fast.count > 1 {
            let largest = fast.map(\.durationMs).max() ?? 0
            lines.append(StartChildLine(id: "hooks-fast", name: fast.map { ChatRows.mark($0.name) }.joined(separator: " · "), time: time(largest)))
        }
        return lines
    }

    /// The name of a server as the row shows it, and where it comes from,
    /// as the Agents page groups them: Claude names a server of a plugin
    /// `plugin:<plugin>:<server>` (`<server>`, from the plugin) and a
    /// connector of claude.ai `claude.ai <name>` (`<name>`, from
    /// "claude.ai"); Bastion's own server `pitwall` is "Bastion". Any other
    /// name is itself, from nowhere ("").
    static func serverName(_ name: String) -> (name: String, from: String) {
        if name == "pitwall" { return ("Bastion", "") }
        let connector = "claude.ai "
        if name.hasPrefix(connector), name.count > connector.count { return (String(name.dropFirst(connector.count)), "claude.ai") }
        let parts = name.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "plugin", !parts[1].isEmpty, !parts[2].isEmpty else { return (name, "") }
        return (String(parts[2]), String(parts[1]))
    }

    /// The servers of `mcp` grouped by status, the groups in this order:
    /// `failed`, `needs_auth`, `pending`, `connected`, then every other
    /// status by its name; in a group, the servers by the name shown
    /// (`serverName`), whatever its case. A server is a line with that
    /// name, where it comes from and the code of a failed server as its
    /// quiet detail ("sales · ENOENT"), and its time. The groups `failed`
    /// and `needs_auth` are closed at first.
    public static func serverGroups(_ children: [PWStartStepChild]) -> [StartServerGroup] {
        let known = ["failed", "needs_auth", "pending", "connected"]
        let statuses = Set(children.map(\.status))
        let order = known.filter(statuses.contains) + statuses.subtracting(known).sorted()
        return order.map { status in
            let servers = children.filter { $0.status == status }.map { child -> (String, StartChildLine) in
                let (name, from) = serverName(child.name)
                let detail = [from, child.detail].filter { !$0.isEmpty }.joined(separator: " · ")
                return (name.lowercased(), StartChildLine(
                    id: "server-\(child.name)", name: ChatRows.mark(name), detail: ChatRows.mark(detail),
                    time: child.hasDurationMs ? time(child.durationMs) : ""))
            }.sorted { ($0.0, $0.1.id) < ($1.0, $1.1.id) }.map(\.1)
            return StartServerGroup(id: status, title: groupTitle(status), servers: servers, closedAtFirst: status == "failed" || status == "needs_auth")
        }
    }

    /// The cause of a start that is done and took more than
    /// `START_CAUSE_AFTER` (CONTRACTS-12.md 8.6), by its slowest step:
    /// - `mcp`, with servers that need a sign-in or failed (by the counts
    ///   of `counts`): "<n> MCP servers did not connect (<a> need sign-in,
    ///   <f> failed)", with only the parts above 0 in the parentheses, "1
    ///   MCP server" and "1 needs sign-in" for one; the button "MCP servers…".
    /// - `hooks`, with a hook that has a time: "The startup hook <name>
    ///   took <time>", for the slowest hook.
    /// - Else `nil`.
    public static func cause(_ steps: PWStartSteps, slowest: PWStartStep?) -> StartCause? {
        switch slowest?.id {
        case "mcp":
            let tally = serverTally(steps)
            let missing = tally.needsAuth + tally.failed
            guard missing > 0 else { return nil }
            var parts: [String] = []
            if tally.needsAuth > 0 { parts.append("\(tally.needsAuth) \(tally.needsAuth == 1 ? "needs" : "need") sign-in") }
            if tally.failed > 0 { parts.append("\(tally.failed) failed") }
            let servers = missing == 1 ? "MCP server" : "MCP servers"
            return StartCause(text: "\(missing) \(servers) did not connect (\(parts.joined(separator: ", ")))", opensServers: true)
        case "hooks":
            let timed = slowest?.children.filter(\.hasDurationMs) ?? []
            guard let hook = timed.max(by: { $0.durationMs < $1.durationMs }) else { return nil }
            return StartCause(text: "The startup hook \(ChatRows.mark(hook.name)) took \(time(hook.durationMs))", opensServers: false)
        default:
            return nil
        }
    }

    // MARK: - Private

    /// CONTRACTS-12.md 8.2: "the hooks under 1 s are folded".
    private static let fastHookMs: UInt64 = 1_000
    private static let accentAfterMs = UInt64(Limits.startSlowestAccentAfter * 1_000)
    private static let causeAfterMs = UInt64(Limits.startCauseAfter * 1_000)
    /// The longest time that `time` writes out: 99 hours. Every time comes
    /// from the host; a larger one is a bad value, never a real start.
    private static let longestShownMs: UInt64 = 99 * 3_600_000

    /// `a + b`, at most `UInt64.max`: a time of the host near the end of
    /// `UInt64` must not stop the app (Swift traps on an overflow).
    private static func sum(_ a: UInt64, _ b: UInt64) -> UInt64 {
        let (value, overflow) = a.addingReportingOverflow(b)
        return overflow ? .max : value
    }

    /// A clock from `since` on the host's clock, at `eventTsMs` when the
    /// event has a time (an event older than `since` counts from 0).
    private static func clock(since: UInt64, eventTsMs: UInt64) -> StartClock {
        StartClock(sinceMs: since, atEventMs: eventTsMs > 0 ? eventTsMs - min(eventTsMs, since) : nil)
    }

    private static func mark(_ state: PWStartStepState) -> StartStepMark {
        switch state {
        case .done: .done
        case .running: .running
        case .failed: .failed
        default: .pending
        }
    }

    /// The step with the largest duration, the first of equals. `nil`: no step has one.
    private static func slowestIndex(_ steps: [PWStartStep]) -> Int? {
        var best: Int?
        for (index, step) in steps.enumerated() where (step.state == .done || step.state == .failed) && step.hasDurationMs {
            if best.map({ step.durationMs > steps[$0].durationMs }) ?? true { best = index }
        }
        return best
    }

    /// A label inside a sentence: its first letter in lower case, unless its
    /// first word is a name in capitals ("MCP servers").
    private static func inline(_ label: String) -> String {
        let first = label.prefix { $0 != " " }
        if first.count > 1, first.allSatisfy(\.isUppercase) { return label }
        return label.prefix(1).lowercased() + label.dropFirst()
    }

    private static func groupTitle(_ status: String) -> String {
        switch status {
        case "failed": "Failed"
        case "needs_auth": "Need sign-in"
        case "pending": "Connecting"
        case "connected": "Connected"
        default: ChatRows.mark(status.prefix(1).uppercased() + status.dropFirst())
        }
    }

    private struct Tally {
        var connected = 0
        var needsAuth = 0
        var failed = 0
        var pending = 0
        var other = 0
    }

    /// The counts of `system/init` when it came, else the statuses of the
    /// servers of `mcp`.
    private static func serverTally(_ steps: PWStartSteps) -> Tally {
        var tally = Tally()
        if steps.mcpConnected > 0 || steps.mcpNeedsAuth > 0 || steps.mcpFailed > 0 || steps.mcpOther > 0 {
            tally.connected = Int(steps.mcpConnected)
            tally.needsAuth = Int(steps.mcpNeedsAuth)
            tally.failed = Int(steps.mcpFailed)
            tally.other = Int(steps.mcpOther)
            return tally
        }
        for child in steps.steps.first(where: { $0.id == "mcp" })?.children ?? [] {
            switch child.status {
            case "connected": tally.connected += 1
            case "needs_auth": tally.needsAuth += 1
            case "failed": tally.failed += 1
            case "pending": tally.pending += 1
            default: tally.other += 1
            }
        }
        return tally
    }
}

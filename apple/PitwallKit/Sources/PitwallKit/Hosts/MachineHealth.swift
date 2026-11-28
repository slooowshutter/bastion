import Foundation

// Card A1903 (CONTRACTS-8.md 19.6). The health of a machine and its restart,
// as the Mac app and the iPhone app both say them: the uptime, the one line
// that sums the health up, why a restart is refused, and where a restart
// stands, from the ask to "charlot is back, all good". Pure values: each app
// feeds `MachineRestartTrack` with what its connection sees, and draws the
// phase it gives.

/// The words of the health of a machine, the same on the Mac and the iPhone.
public enum MachineHealthWords {
    /// "Up 130 days", "Up 1 day", "Up 5 hours", "Up 12 minutes", "Up 1 minute"; nil when the boot time is not known.
    public static func uptime(_ health: PWMachineHealth) -> String? {
        guard health.bootMs > 0, health.nowMs >= health.bootMs else { return nil }
        return uptime(seconds: TimeInterval(health.nowMs - health.bootMs) / 1000)
    }

    public static func uptime(seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        let hours = minutes / 60
        let days = hours / 24
        if days >= 1 { return "Up \(count(days, "day"))" }
        if hours >= 1 { return "Up \(count(hours, "hour"))" }
        return "Up \(count(max(minutes, 1), "minute"))"
    }

    /// "1 day", "3 days".
    public static func count(_ value: Int, _ unit: String) -> String {
        value == 1 ? "1 \(unit)" : "\(value) \(unit)s"
    }

    /// A time that runs, for people: "45 s", "1 min 20 s", "12 min", "1 h 5 min".
    public static func elapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let (hours, minutes, rest) = (total / 3600, total % 3600 / 60, total % 60)
        if hours > 0 { return minutes > 0 ? "\(hours) h \(minutes) min" : "\(hours) h" }
        if minutes >= 10 { return "\(minutes) min" }
        if minutes > 0 { return rest > 0 ? "\(minutes) min \(rest) s" : "\(minutes) min" }
        return "\(rest) s"
    }

    /// Whole gigabytes, as the engine counts them: "212 GB".
    public static func gigabytes(_ bytes: UInt64) -> String {
        "\(bytes / 1_000_000_000) GB"
    }

    /// The facts at the top of a machine's health: "Up 130 days · 212 GB free · Memory 61% free".
    public static func facts(_ health: PWMachineHealth) -> String {
        var parts: [String] = []
        if let uptime = uptime(health) { parts.append(uptime) }
        if health.diskTotalBytes > 0 { parts.append("\(gigabytes(health.diskFreeBytes)) free") }
        if health.hasMemoryFreePercent { parts.append("Memory \(health.memoryFreePercent)% free") }
        return parts.joined(separator: " · ")
    }

    /// The facts a small place shows: "Up 130 days · 212 GB free".
    public static func shortFacts(_ health: PWMachineHealth) -> String {
        var parts: [String] = []
        if let uptime = uptime(health) { parts.append(uptime) }
        if health.diskTotalBytes > 0 { parts.append("\(gigabytes(health.diskFreeBytes)) free") }
        return parts.joined(separator: " · ")
    }

    /// The one line a small place shows: the first (worst) line of the health, or "No problem found".
    public static func line(_ health: PWMachineHealth) -> (level: PWHealthLevel, text: String, fix: String) {
        guard let worst = health.lines.first else { return (.ok, "No problem found", "") }
        return (worst.level, worst.text, worst.fix)
    }

    /// Why "Restart this Mac" is refused, then the fix; nil when it is offered.
    public static func refusal(_ health: PWMachineHealth) -> String? {
        guard !health.restartRefused.isEmpty else { return nil }
        return health.restartFix.isEmpty ? health.restartRefused : "\(health.restartRefused) \(health.restartFix)"
    }

    /// The choices of "Keep awake", in their order.
    public static let keepAwakeChoices: [(value: PWKeepAwake, label: String)] = [
        (.off, "Off"), (.whileWorkRuns, "While work runs"), (.always, "Always"),
    ]

    /// The setting as the engine holds it: unspecified is the default.
    public static func keepAwake(_ health: PWMachineHealth) -> PWKeepAwake {
        health.keepAwake == .unspecified ? .whileWorkRuns : health.keepAwake
    }

    /// The line under "Keep awake" (docs/TODO.md section 2, note 51).
    public static let keepAwakeNote =
        "Your screen still turns off and locks as usual. Only sleep is stopped, so your phone can reach this Mac while it is locked."

    /// What each choice does, for its row.
    public static func keepAwakeAbout(_ value: PWKeepAwake, held: Bool) -> String {
        let now = held ? " Held awake now." : ""
        switch value {
        case .off: return "The Mac sleeps when macOS decides." + now
        case .always: return "Awake all the time. On battery this empties it." + now
        default: return "Awake while a chat runs a turn or a terminal runs a command." + now
        }
    }

    /// What stops when a Mac restarts (docs/TODO.md 79.4, point 1).
    public static func restartQuestion(_ name: String) -> String {
        "Restart \(name)? Terminals end: they live through a restart of the engine, not of the Mac. "
            + "The apps of \(name) quit, and one with a document that is not saved can stop the restart."
    }

    /// "When idle" and "Now", said in full.
    public static let whenIdle = "Restart when idle"
    public static let now = "Restart now"
    public static var whenIdleAbout: String {
        "Running turns end first, for up to \(count(Int(Limits.machineTurnWait / 60), "minute"))."
    }
    public static let nowAbout = "Running turns stop with the Mac."
}

/// One check after a restart (docs/TODO.md 79.4, point 4).
public struct MachineCheckLine: Equatable, Sendable, Identifiable {
    public enum Mark: Equatable, Sendable {
        case ok, problem
        /// Nothing to say yet: no chat started since the restart.
        case neutral
    }

    public var id: String
    public var title: String
    public var detail: String
    public var mark: Mark

    public init(id: String, title: String, detail: String, mark: Mark) {
        self.id = id
        self.title = title
        self.detail = detail
        self.mark = mark
    }
}

/// Where a restart stands, as the apps show it (CONTRACTS-8.md 19.6).
public enum MachineRestartPhase: Equatable, Sendable {
    case none
    /// Waits for the turns that run.
    case waiting(turns: Int)
    /// macOS was asked, or is asked now ("Restart now"); the engine still answers.
    case asked
    /// The engine went away at `since`.
    case away(since: Date)
    /// No answer `RESTART_BACK_WAIT` after it went away.
    case notBack(since: Date)
    /// Its engine answers again: the checks, and the line over them.
    case back(headline: String, allGood: Bool, checks: [MachineCheckLine])
    /// The restart failed, or did not happen: the engine's words.
    case failed(String)

    /// The phase shows in place of the health and the restart button.
    public var isActive: Bool { self != .none }

    /// The title of the phase: "Restarting charlot", "charlot is back, all good".
    public func title(_ name: String) -> String {
        switch self {
        case .none: ""
        case .waiting, .asked, .away: "Restarting \(name)"
        case .notBack: "\(name) has not come back"
        case .back(let headline, _, _): headline
        case .failed: "\(name) did not restart"
        }
    }

    /// The line under the title at `now`.
    public func detail(at now: Date) -> String {
        switch self {
        case .none, .back: return ""
        case .waiting(let turns):
            switch turns {
            // The engine answers the ask before it counted the turns.
            case 0: return "Waiting for the turns that run to end."
            case 1: return "Waiting for the turn that runs to end."
            default: return "Waiting for \(turns) turns that run to end."
            }
        case .asked: return "macOS is quitting the apps."
        case .away(let since):
            return "Gone for \(MachineHealthWords.elapsed(now.timeIntervalSince(since))). The checks run when it answers again."
        case .notBack(let since):
            return "Gone for \(MachineHealthWords.elapsed(now.timeIntervalSince(since))). It may wait at the login window, "
                + "or have no power. Look at it in person, or with Screen Sharing."
        case .failed(let text): return text
        }
    }
}

/// One machine's restart as an app follows it: what its engine answered, when the connection went away and came
/// back, and the health read after. The app feeds it; `phase(name:at:)` says what to show.
public struct MachineRestartTrack: Equatable, Sendable {
    /// The engine's last word on the restart, before it went away.
    public private(set) var restart = PWMachineRestart()
    public private(set) var leftAt: Date?
    public private(set) var backAt: Date?
    public private(set) var backHealth: PWMachineHealth?
    /// The ask whose report the owner closed: the engine keeps a failed restart until the next ask.
    private var closedAskedMs: UInt64 = 0

    public init() {}

    /// A restart is on its way: waiting for turns, or asked of macOS.
    public var isUnderway: Bool { restart.state == .waiting || restart.state == .sent }

    /// An answer of the engine: of `restart_machine`, of `cancel_restart`, or the `restart` of a health.
    public mutating func took(_ answer: PWMachineRestart) {
        if leftAt != nil, answer.state != .waiting { return }
        if closedAskedMs > 0, answer.askedMs == closedAskedMs, answer.state != .waiting, answer.state != .sent { return }
        if answer.state == .waiting {
            // A new ask after one that came back starts again.
            leftAt = nil
            backAt = nil
            backHealth = nil
        }
        restart = answer
    }

    /// The connection is ready, or not, at `now`. It goes away while a restart is under way: the Mac restarts.
    public mutating func connection(ready: Bool, at now: Date) {
        if !ready, isUnderway, leftAt == nil { leftAt = now }
    }

    /// A health read at `now`: after the engine went away, the health of its return; else its restart's state.
    public mutating func took(health: PWMachineHealth, at now: Date) {
        // The same engine still holds the ask (a restarted one holds none): the Mac did not restart, only the
        // connection went away, as when the phone sleeps while turns end. The ask is followed again.
        if leftAt != nil, backHealth == nil, restart.askedMs > 0, health.restart.askedMs == restart.askedMs {
            leftAt = nil
        }
        // It restarted while nobody looked (the app was busy elsewhere): it went away about when macOS was asked.
        if leftAt == nil, isUnderway, restart.askedMs > 0, health.bootMs > restart.askedMs {
            let asked = restart.sentMs > 0 ? restart.sentMs : restart.askedMs
            leftAt = Date(timeIntervalSince1970: TimeInterval(asked) / 1000)
        }
        if leftAt != nil {
            if backHealth == nil {
                backHealth = health
                backAt = now
            }
        } else {
            took(health.restart)
        }
    }

    /// The owner closed the report, or a cancelled or failed restart.
    public mutating func dismiss() {
        let closed = restart.askedMs
        self = MachineRestartTrack()
        closedAskedMs = closed
    }

    public func phase(name: String, at now: Date) -> MachineRestartPhase {
        if let backHealth, let backAt, let leftAt {
            let checks = Self.checks(health: backHealth, askedMs: restart.askedMs, away: backAt.timeIntervalSince(leftAt))
            let problems = checks.filter { $0.mark == .problem }.count
            let headline =
                problems == 0
                ? "\(name) is back, all good"
                : "\(name) is back: \(problems == 1 ? "1 thing" : "\(problems) things") to look at"
            return .back(headline: headline, allGood: problems == 0, checks: checks)
        }
        if let leftAt {
            return now.timeIntervalSince(leftAt) >= Limits.restartBackWait ? .notBack(since: leftAt) : .away(since: leftAt)
        }
        switch restart.state {
        // "Now" waits for no turn: macOS is asked at once.
        case .waiting: return restart.now ? .asked : .waiting(turns: Int(restart.turns))
        case .sent: return .asked
        case .failed: return .failed(restart.text)
        default: return .none
        }
    }

    /// The checks of a Mac that came back (docs/TODO.md 79.4, point 4): the engine runs, it restarted, the agents'
    /// accounts, the agent's start time, the health line.
    public static func checks(health: PWMachineHealth, askedMs: UInt64, away: TimeInterval) -> [MachineCheckLine] {
        var checks = [
            MachineCheckLine(
                id: "engine", title: "Engine runs",
                detail: "It answered \(MachineHealthWords.elapsed(away)) after it went away, so this Mac logged in by itself.", mark: .ok)
        ]
        if health.bootMs == 0 {
            checks.append(MachineCheckLine(id: "restarted", title: "Restarted", detail: "Not known: the engine did not say.", mark: .neutral))
        } else if askedMs > 0, health.bootMs < askedMs {
            checks.append(
                MachineCheckLine(
                    id: "restarted", title: "Restarted", detail: "It did not restart: only the connection was lost. Try again.", mark: .problem))
        } else {
            checks.append(
                MachineCheckLine(id: "restarted", title: "Restarted", detail: MachineHealthWords.uptime(health) ?? "Yes.", mark: .ok))
        }
        let accounts = health.accounts
        if accounts.isEmpty {
            checks.append(
                MachineCheckLine(
                    id: "accounts", title: "Agent accounts",
                    detail: "No chat started since the restart. The next start of each account checks it.", mark: .neutral))
        } else {
            let failed = accounts.filter { $0.outcome != "ok" }
            let detail =
                failed.isEmpty
                ? "\(names(accounts)) started fine."
                : failed.map { "\(agentName($0.agent)) \($0.account): the start \($0.outcome == "stopped" ? "was stopped" : "failed")." }
                    .joined(separator: " ")
            checks.append(MachineCheckLine(id: "accounts", title: "Agent accounts", detail: detail, mark: failed.isEmpty ? .ok : .problem))
        }
        if let slow = health.lines.first(where: { $0.kind == "agent_start" }) {
            checks.append(MachineCheckLine(id: "start", title: "Agent start", detail: "\(slow.text) \(slow.fix)", mark: .problem))
        } else if let newest = accounts.filter({ $0.outcome == "ok" }).max(by: { $0.startedMs < $1.startedMs }) {
            let seconds = Int((Double(newest.totalMs) / 1000).rounded())
            checks.append(
                MachineCheckLine(id: "start", title: "Agent start", detail: "\(agentName(newest.agent)) starts in \(seconds) s.", mark: .ok))
        } else {
            checks.append(MachineCheckLine(id: "start", title: "Agent start", detail: "Not measured yet.", mark: .neutral))
        }
        let others = health.lines.filter { $0.kind != "agent_start" }
        if let first = others.first {
            let more = others.count > 1 ? " And \(others.count - 1) more." : ""
            checks.append(
                MachineCheckLine(
                    id: "health", title: "Health", detail: [first.text, first.fix].filter { !$0.isEmpty }.joined(separator: " ") + more,
                    mark: .problem))
        } else {
            checks.append(MachineCheckLine(id: "health", title: "Health", detail: "No problem found.", mark: .ok))
        }
        return checks
    }

    /// "Claude a and b", "Claude a and Codex a".
    static func names(_ accounts: [PWAccountStart]) -> String {
        var order: [String] = []
        var byAgent: [String: [String]] = [:]
        for start in accounts {
            if byAgent[start.agent] == nil { order.append(start.agent) }
            byAgent[start.agent, default: []].append(start.account)
        }
        let groups = order.map { agent in "\(agentName(agent)) \(list(byAgent[agent] ?? []))" }
        return list(groups)
    }

    static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: ""
        case 1: items[0]
        default: items.dropLast().joined(separator: ", ") + " and " + (items.last ?? "")
        }
    }

    static func agentName(_ agent: String) -> String {
        switch agent {
        case "claude": "Claude"
        case "codex": "Codex"
        case "opencode": "OpenCode"
        default: agent
        }
    }
}

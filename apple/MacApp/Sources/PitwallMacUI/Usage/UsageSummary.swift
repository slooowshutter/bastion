import Foundation
import PitwallKit

// Card A928. The top of the Usage page, as the web's `UsageSection`
// (v11-palette.tsx 1387): the line that says how the week goes, each Claude
// account with its three meters ("5-hour window", "This week", "Fable this
// week"), and the week's tokens by workspace. The numbers are the newest
// limit samples (`limit_history`) and a `usage_query` by workspace, which
// `UsageController` asks when the page shows. This file only reads them.

/// A Claude account of the app: its name (`AgentAccount.name`, the name the limit samples carry), the
/// organization that holds it, and its plan where the app knows it ("" when it does not).
public struct UsageAccount: Equatable, Sendable {
    public var name: String
    public var organization: String
    public var plan: String

    public init(name: String, organization: String = "", plan: String = "") {
        self.name = name
        self.organization = organization
        self.plan = plan
    }
}

/// One meter of an account: the web's `UsageRow`. `percent` nil: no reading yet.
struct UsageMeter: Equatable, Sendable {
    var label: String
    var detail: String
    var percent: Int?

    /// The text at the right of the bar: "21% used", or "Not known".
    var valueText: String { percent.map { "\($0)% used" } ?? "Not known" }
}

/// An account under its heading, with its meters.
struct UsageAccountSection: Equatable, Sendable {
    var account: UsageAccount
    /// "Claude account b".
    var title: String
    var meters: [UsageMeter]
}

/// A workspace's share of the week's tokens, by its ID.
struct UsageWorkspaceShare: Equatable, Sendable {
    var workspaceID: String
    var title: String
    var share: Int
}

/// What the top of the page reads: the limit samples of the last 7 days, the tokens of those days by
/// workspace (`UsageRowValue.keys` is the workspace's ID), and the names of the IDs.
public struct UsageSummary: Equatable, Sendable {
    public var points: [LimitPoint] = []
    public var workspaces: [UsageRowValue] = []
    public var names: [String: String] = [:]
    /// Card A928b. Why the summary has nothing: "No host is connected.", or what the host refused. The line of
    /// the week says it in place of the week.
    public var error = ""

    public init(points: [LimitPoint] = [], workspaces: [UsageRowValue] = [], names: [String: String] = [:], error: String = "") {
        self.points = points
        self.workspaces = workspaces
        self.names = names
        self.error = error
    }

    /// The span that the summary asks for: the week, as the weekly window.
    static let span: UInt64 = 7 * 86_400_000

    /// The standard windows of an account's meters, in the web's order. Another weekly window of a sample
    /// ("weekly_opus") comes after these.
    static let session = "session"
    static let week = "weekly_all"
    static let fable = "weekly_fable"

    /// The samples of Claude: of the kind "claude", or of no kind (a host of an older part).
    private var claude: [LimitPoint] {
        points.filter { ($0.kind.isEmpty || $0.kind == "claude") && $0.usedPercent != nil }
    }

    /// The accounts the page shows: `known` (the app's, in its organizations' order) and then each other
    /// account that a Claude sample names, by name. Each name once.
    func accounts(_ known: [UsageAccount]) -> [UsageAccount] {
        var accounts: [UsageAccount] = []
        for account in known where !accounts.contains(where: { $0.name == account.name }) { accounts.append(account) }
        for name in Set(claude.map(\.account)).sorted() where !accounts.contains(where: { $0.name == name }) {
            accounts.append(UsageAccount(name: name))
        }
        return accounts
    }

    /// The newest sample of `account` in `window`.
    private func newest(_ account: String, _ window: String) -> LimitPoint? {
        claude.filter { $0.account == account && $0.window == window }.max { $0.tsMs < $1.tsMs }
    }

    /// Each account with its meters: "5-hour window" and "This week" with their reset, "Fable this week"
    /// ("Counts toward the week too"), then any other weekly window of its samples. A window whose reset has
    /// passed has not started again: 0 and "Not started". With no sample: "No reading yet", and no percent.
    func sections(accounts known: [UsageAccount], now: Date, timeZone: TimeZone) -> [UsageAccountSection] {
        let nowMs = UInt64(max(0, now.timeIntervalSince1970 * 1000))
        return accounts(known).map { account in
            let others = Set(claude.filter { $0.account == account.name && $0.window.hasPrefix("weekly_") }.map(\.window))
                .subtracting([Self.week, Self.fable]).sorted()
            let windows = [Self.session, Self.week, Self.fable] + others
            let meters = windows.map { window -> UsageMeter in
                let label = Self.label(of: window)
                let fixed = window == Self.session || window == Self.week ? nil : "Counts toward the week too"
                guard let sample = newest(account.name, window), let used = sample.usedPercent else {
                    return UsageMeter(label: label, detail: fixed ?? "No reading yet", percent: nil)
                }
                if sample.resetsAtMs > 0, sample.resetsAtMs <= nowMs {
                    return UsageMeter(label: label, detail: fixed ?? "Not started", percent: 0)
                }
                let percent = Int(min(100, max(0, used)).rounded())
                let detail = fixed ?? (sample.resetsAtMs > 0 ? Self.resetText(sample.resetsAtMs, window: window, now: now, timeZone: timeZone) : "Reset not known")
                return UsageMeter(label: label, detail: detail, percent: percent)
            }
            return UsageAccountSection(account: account, title: Self.title(of: account.name), meters: meters)
        }
    }

    /// The line over the accounts: how the week goes. The account that would pass its weekly limit before
    /// its reset at the pace of the week so far, else the busiest account, which is on track. An `error` is
    /// said in its place.
    func weekLine(accounts known: [UsageAccount], now: Date, timeZone: TimeZone) -> String {
        guard error.isEmpty else { return error }
        let nowMs = UInt64(max(0, now.timeIntervalSince1970 * 1000))
        let weeks = accounts(known).compactMap { account -> (name: String, used: Double, pace: Double, reset: UInt64)? in
            guard let sample = newest(account.name, Self.week), let used = sample.usedPercent, sample.resetsAtMs > nowMs else { return nil }
            // The share of the week gone: 7 days end at the reset.
            let left = Double(sample.resetsAtMs - nowMs) / Double(Self.span)
            let gone = min(1, max(0.05, 1 - left))
            return (account.name, used, used / gone, sample.resetsAtMs)
        }
        guard let busiest = weeks.max(by: { $0.used < $1.used }), let fastest = weeks.max(by: { $0.pace < $1.pace }) else {
            return "No weekly limit is known yet: it comes with the next turn of a Claude chat."
        }
        if busiest.used >= 100 {
            let day = Self.dayText(busiest.reset, now: now, timeZone: timeZone)
            return "\(ChatAccounts.label(busiest.name)) is at its weekly limit until \(day) reset."
        }
        if fastest.pace >= 100 {
            let day = Self.dayText(fastest.reset, now: now, timeZone: timeZone)
            return "\(ChatAccounts.label(fastest.name)) is ahead of its week: at this pace it reaches its limit before \(day) reset."
        }
        let day = Self.dayText(busiest.reset, now: now, timeZone: timeZone)
        return "On track. \(ChatAccounts.label(busiest.name)) should reach \(day) reset with room to spare."
    }

    /// The workspaces of the week, the most tokens first, each with its share of the tokens in whole
    /// percents; at most five. A workspace the app no longer knows is "Deleted workspace". The engine gives
    /// each turn its chat's workspace (a chat is in one), and "unknown" for a row whose chat is gone: no ID,
    /// or that one, is "Unknown workspace".
    var workspaceShares: [UsageWorkspaceShare] {
        let tokens = workspaces.compactMap { row -> (id: String, tokens: UInt64)? in
            guard let id = row.keys.first, let count = row.tokens, count > 0 else { return nil }
            return (id, count)
        }
        let total = Double(tokens.reduce(0) { $0 + $1.tokens })
        guard total > 0 else { return [] }
        return tokens.sorted { $0.tokens > $1.tokens }.prefix(5).map {
            let title = $0.id.isEmpty || $0.id == "unknown" ? "Unknown workspace" : names[$0.id] ?? "Deleted workspace"
            return UsageWorkspaceShare(workspaceID: $0.id, title: title, share: Int((Double($0.tokens) / total * 100).rounded()))
        }
    }

    // MARK: Words

    /// "Claude account b"; a name that already says Claude stays as it is.
    static func title(of name: String) -> String {
        name.lowercased().contains("claude") ? name : "Claude account \(name)"
    }

    /// "5-hour window", "This week", "Fable this week"; "Opus this week" for "weekly_opus".
    static func label(of window: String) -> String {
        switch window {
        case session: return "5-hour window"
        case week: return "This week"
        default:
            let name = window.hasPrefix("weekly_") ? String(window.dropFirst("weekly_".count)) : window
            return "\(name.prefix(1).uppercased())\(name.dropFirst()) this week"
        }
    }

    /// When a window starts again, as the web says it: "Resets at 4:10 AM" for the 5-hour window within a day,
    /// "Resets Friday 9:00 AM" within a week, "Resets 2 Dec 9:00 AM" after.
    static func resetText(_ ms: UInt64, window: String, now: Date, timeZone: TimeZone) -> String {
        let date = Date(timeIntervalSince1970: Double(ms) / 1000)
        let ahead = date.timeIntervalSince(now)
        let format = window == session && ahead < 86_400 ? "'at' h:mm a" : ahead < 7 * 86_400 ? "EEEE h:mm a" : "d MMM h:mm a"
        return "Resets \(formatted(date, format, timeZone))"
    }

    /// "today’s", "tomorrow’s", or the weekday's ("Friday’s").
    static func dayText(_ ms: UInt64, now: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let date = Date(timeIntervalSince1970: Double(ms) / 1000)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case ...0: return "today’s"
        case 1: return "tomorrow’s"
        default: return "\(formatted(date, "EEEE", timeZone))’s"
        }
    }

    private static func formatted(_ date: Date, _ format: String, _ timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}

/// The usage that the page shows with no app (a picture with `--fixture`, a test): the web's three accounts
/// and five workspaces at one in the morning of Wednesday 18 November 2026, and a week of tokens and limits.
enum UsageFixture {
    static let timeZone = TimeZone(secondsFromGMT: 0) ?? .current
    /// Wednesday 18 Nov 2026, 1:00 AM UTC.
    static let now = Date(timeIntervalSince1970: 1_794_963_600)
    private static let hour: UInt64 = 3_600_000
    private static var nowMs: UInt64 { UInt64(now.timeIntervalSince1970 * 1000) }

    static let accounts = [
        UsageAccount(name: "b", organization: "Personal", plan: "Max 20x"),
        UsageAccount(name: "a", organization: "Work", plan: "Max 20x"),
        UsageAccount(name: "c", organization: "Spare", plan: "Pro"),
    ]

    /// Each account's newest samples (the web's numbers), and the 5-hour window of b over the last day.
    static var points: [LimitPoint] {
        func sample(_ ago: UInt64, _ account: String, _ window: String, _ used: Double, resets: UInt64) -> LimitPoint {
            LimitPoint(tsMs: nowMs - ago * hour / 4, account: account, window: window, usedPercent: used, resetsAtMs: resets, kind: "claude")
        }
        let at = nowMs
        var points = [
            // b: resets at 4:10 AM and on Friday at 9:00 AM.
            sample(1, "b", "session", 21, resets: at + 3 * hour + hour / 6),
            sample(1, "b", "weekly_all", 38, resets: at + 56 * hour),
            sample(1, "b", "weekly_fable", 12, resets: at + 56 * hour),
            // a: at 5:40 AM, and on Thursday at 6:00 PM.
            sample(2, "a", "session", 4, resets: at + 4 * hour + 2 * hour / 3),
            sample(2, "a", "weekly_all", 17, resets: at + 41 * hour),
            sample(2, "a", "weekly_fable", 3, resets: at + 41 * hour),
            // c: its window ended; the week resets on Monday at 11:00 AM.
            sample(30, "c", "session", 0, resets: at - hour),
            sample(30, "c", "weekly_all", 6, resets: at + 130 * hour),
            sample(30, "c", "weekly_fable", 0, resets: at + 130 * hour),
        ]
        // The rise of b's week over the last days, and its last three 5-hour windows and the one that runs.
        for step in 1...24 {
            let ts = nowMs - UInt64(step) * 6 * hour
            let week = max(2, 38 - Double(step) * 1.5)
            points.append(LimitPoint(tsMs: ts, account: "b", window: "weekly_all", usedPercent: week, resetsAtMs: at + 56 * hour, kind: "claude"))
        }
        let current = at + 3 * hour + hour / 6
        for window in 1...3 {
            let reset = current - UInt64(window) * 5 * hour
            for step in 1...4 {
                let used = Double(step) * Double(6 + 5 * window)
                points.append(LimitPoint(tsMs: reset - 5 * hour + UInt64(step) * hour, account: "b", window: "session", usedPercent: used, resetsAtMs: reset, kind: "claude"))
            }
        }
        points.append(LimitPoint(tsMs: at - hour, account: "b", window: "session", usedPercent: 12, resetsAtMs: current, kind: "claude"))
        return points.sorted { $0.tsMs < $1.tsMs }
    }

    static let names: [String: String] = [
        "w1": "Conductor IDE rebuild", "w2": "Strava TOS workaround", "w3": "Voice agent call architecture", "w4": "F1 realtime dashboard",
        "w5": "Standings tie-break",
    ]

    static var summary: UsageSummary {
        let workspaces = zip(["w1", "w2", "w3", "w4", "w5"], [41, 22, 16, 12, 9]).map { id, share -> UsageRowValue in
            var row = UsageRowValue(keys: [id])
            row.inputNew = UInt64(share) * 12_000
            row.cacheRead = UInt64(share) * 380_000
            row.output = UInt64(share) * 8_000
            return row
        }
        return UsageSummary(points: points, workspaces: workspaces, names: names)
    }

    /// The ledger over the last 7 days for each view and pick: its rows as a host gives them, and the limits.
    static func ledger(_ view: UsageView = .tokens, split: UsageSplit = .bucket, grain: UsageGrain = .day) -> UsageSheetModel {
        var model = UsageSheetModel()
        model.view = view
        model.split = split
        model.grain = grain
        model.toMs = nowMs
        model.fromMs = nowMs - UsageRange.week.milliseconds
        model.names = names.merging(chats) { first, _ in first }.merging(["o1": "Personal", "o2": "Work"]) { first, _ in first }
        model.points = points
        switch view {
        case .tokens: model.rows = tokenRows(split: split, grain: grain)
        case .limits: break
        case .hours: model.rows = hourRows
        case .turns:
            model.rows = turnRows
            model.points += turnPoints
        case .tools: model.rows = toolRows
        }
        return model
    }

    static let ledger = ledger()

    private static let chats = ["c1": "Tie-break rule", "c2": "The Usage page", "c3": "Fix the flaky gate", "c4": "Standings by points"]

    private static func row(_ keys: [String], _ load: UInt64) -> UsageRowValue {
        var row = UsageRowValue(keys: keys)
        row.inputNew = load * 9_000
        row.cacheRead = load * 160_000
        row.cacheWrite = load * 22_000
        row.output = load * 14_000
        row.reasoning = load * 5_000
        return row
    }

    /// Each day (or each hour of the last day), cut by the split: a second key of the split's kind.
    private static func tokenRows(split: UsageSplit, grain: UsageGrain) -> [UsageRowValue] {
        let times =
            grain == .day
            ? ["2026-11-11", "2026-11-12", "2026-11-13", "2026-11-14", "2026-11-15", "2026-11-16", "2026-11-17"]
            : (9...20).map { "2026-11-17 \($0)" }
        let load: [UInt64] = grain == .day ? [6, 9, 3, 2, 11, 14, 8] : [2, 4, 6, 5, 3, 1, 4, 7, 8, 6, 3, 2]
        let series: [String]
        switch split {
        case .bucket: return zip(times, load).map { row([$0], $1) }
        case .agent: series = ["claude", "codex"]
        case .account: series = ["b", "a"]
        case .model: series = ["claude-fable-5", "gpt-5.5-codex"]
        case .organization: series = ["o1", "o2"]
        case .workspace: series = ["w1", "w2", "w3"]
        }
        return zip(times, load).flatMap { time, load in
            series.enumerated().map { index, key in row([time, key], max(1, load * UInt64(series.count - index) / UInt64(series.count))) }
        }
    }

    /// The working hours of the week, Monday to Friday, quieter at the weekend.
    private static var hourRows: [UsageRowValue] {
        (1...7).flatMap { weekday in
            (0..<24).compactMap { hour -> UsageRowValue? in
                let work = (9...19).contains(hour) ? 10 - abs(14 - hour) : (hour >= 21 || hour < 1 ? 2 : 0)
                let load = weekday >= 6 ? work / 3 : work
                guard load > 0 else { return nil }
                return row(["\(weekday)", String(format: "%02d", hour)], UInt64(load))
            }
        }
    }

    /// Eight turns of four chats, the newest last, and the change of b's limits over two of them.
    private static var turnRows: [UsageRowValue] {
        (0..<8).map { index in
            let chat = "c\(index % 4 + 1)"
            var turn = row(["\(chat)/t\(index)"], UInt64(index % 3 + 1))
            turn.tsMs = nowMs - UInt64(8 - index) * hour * 3
            turn.chatID = chat
            turn.turnID = "t\(index)"
            turn.costUsd = Double(index % 3 + 1) * 0.31
            turn.durationMs = UInt64(index % 3 + 1) * 41_000
            turn.sharedTurns = index == 5 ? 1 : 0
            return turn
        }
    }

    /// What three of the turns took of b's limits.
    private static var turnPoints: [LimitPoint] {
        [(2, 9.0, 14.0), (5, 31.0, 35.0), (7, 15.0, 21.0)].flatMap { index, start, end -> [LimitPoint] in
            let ts = nowMs - UInt64(8 - index) * hour * 3
            return [
                LimitPoint(tsMs: ts - 60_000, account: "b", window: "session", usedPercent: start, trigger: "turn_start", chatID: "c\(index % 4 + 1)", turnID: "t\(index)", kind: "claude"),
                LimitPoint(tsMs: ts, account: "b", window: "session", usedPercent: end, trigger: "turn_end", chatID: "c\(index % 4 + 1)", turnID: "t\(index)", kind: "claude"),
            ]
        }
    }

    private static var toolRows: [UsageRowValue] {
        [("Bash", "builtin", 214, 6, 1_840_000, 2_400_000), ("Edit", "builtin", 162, 1, 95_000, 410_000), ("Read", "builtin", 388, 0, 61_000, 9_800_000),
         ("search", "hub:linear", 12, 0, 18_000, 120_000), ("Grep", "builtin", 97, 2, 23_000, 1_300_000)].map { tool, source, calls, failures, ms, bytes in
            var row = UsageRowValue(keys: [tool, source])
            row.calls = UInt64(calls)
            row.failures = UInt64(failures)
            row.durationMs = UInt64(ms)
            row.outputBytes = UInt64(bytes)
            return row
        }
    }
}

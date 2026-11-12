import Foundation

// Card A32a. The numbers of the usage sheet: which query each of its five
// views asks, and how the rows and the limit samples become bars, lines, a
// grid and table rows. Pure: the sheet (card A32b) draws what these
// functions give. CONTRACTS-6.md section 10, ARCHITECTURE.md section 21.

/// A key of `usage_query` (`UsageKey` of the schema).
public enum UsageKeyName: String, Equatable, Sendable, CaseIterable {
    case day, dayHour, hour, weekday, agent, account, model, organization, workspace, chat, turn, tool, source
}

/// One row of a `usage_report` (`UsageRow` of the schema). A token bucket
/// that the agent did not report (`reported` 0) is `nil`, never 0.
public struct UsageRowValue: Equatable, Sendable {
    /// One value for each key of the query, in its order.
    public var keys: [String]
    public var turns: UInt64 = 0
    public var inputNew: UInt64?
    public var cacheRead: UInt64?
    public var cacheWrite: UInt64?
    public var output: UInt64?
    public var reasoning: UInt64?
    public var costUsd: Double = 0
    public var durationMs: UInt64 = 0
    public var calls: UInt64 = 0
    public var failures: UInt64 = 0
    public var outputBytes: UInt64 = 0
    public var sharedTurns: UInt64 = 0
    /// For a row of one turn: its end, its chat and its turn.
    public var tsMs: UInt64 = 0
    public var chatID = ""
    public var turnID = ""

    public init(keys: [String]) {
        self.keys = keys
    }

    /// The five buckets in the order input, cache read, cache write,
    /// output, reasoning.
    public var buckets: [UInt64?] { [inputNew, cacheRead, cacheWrite, output, reasoning] }

    /// The sum of the buckets that are reported. `nil` when none is.
    public var tokens: UInt64? {
        notBuilt("A32a")
    }
}

/// One limit sample (`LimitSample` of the schema).
public struct LimitPoint: Equatable, Sendable {
    public var tsMs: UInt64
    public var account: String
    /// `standard_window`: "session", "weekly_all", "weekly_<x>", or the native name.
    public var window: String
    /// `nil`: not known.
    public var usedPercent: Double?
    /// 0: not known.
    public var resetsAtMs: UInt64
    /// "turn_start", "turn_end", "event" or "idle".
    public var trigger: String
    public var chatID: String
    public var turnID: String

    public init(tsMs: UInt64, account: String, window: String, usedPercent: Double?, resetsAtMs: UInt64 = 0, trigger: String = "event", chatID: String = "", turnID: String = "") {
        self.tsMs = tsMs
        self.account = account
        self.window = window
        self.usedPercent = usedPercent
        self.resetsAtMs = resetsAtMs
        self.trigger = trigger
        self.chatID = chatID
        self.turnID = turnID
    }
}

/// The five views of the sheet, in the order of their tabs.
public enum UsageView: String, Equatable, Sendable, CaseIterable {
    case tokens, limits, hours, turns, tools

    /// "Tokens", "Limits", "Hours", "Turns", "Tools".
    public var title: String {
        switch self {
        case .tokens: "Tokens"
        case .limits: "Limits"
        case .hours: "Hours"
        case .turns: "Turns"
        case .tools: "Tools"
        }
    }
}

/// How the bars of the view "Tokens" are cut.
public enum UsageSplit: String, Equatable, Sendable, CaseIterable {
    case bucket, agent, account, model, organization, workspace

    /// "Bucket", "Agent", "Account", "Model", "Organization", "Workspace".
    public var title: String {
        switch self {
        case .bucket: "Bucket"
        case .agent: "Agent"
        case .account: "Account"
        case .model: "Model"
        case .organization: "Organization"
        case .workspace: "Workspace"
        }
    }
}

/// The step of the time axis of the view "Tokens".
public enum UsageGrain: String, Equatable, Sendable, CaseIterable {
    case day, hour

    /// "By day" and "By hour".
    public var title: String {
        switch self {
        case .day: "By day"
        case .hour: "By hour"
        }
    }
}

/// One piece of a stacked bar.
public struct UsageBar: Equatable, Sendable {
    /// The place on the time axis: the first key of the row ("2026-11-12"
    /// or "2026-11-12 14").
    public var x: String
    /// The name of the piece in the legend.
    public var series: String
    public var value: UInt64

    public init(x: String, series: String, value: UInt64) {
        self.x = x
        self.series = series
        self.value = value
    }
}

/// One line of the view "Limits": one window of one account.
public struct LimitLine: Equatable, Sendable, Identifiable {
    public struct Dot: Equatable, Sendable {
        public var tsMs: UInt64
        public var percent: Double

        public init(tsMs: UInt64, percent: Double) {
            self.tsMs = tsMs
            self.percent = percent
        }
    }

    public var account: String
    public var window: String
    /// Oldest first.
    public var dots: [Dot]
    /// The times of the reset marks, oldest first.
    public var resets: [UInt64]

    /// "<account>/<window>".
    public var id: String { "\(account)/\(window)" }

    public init(account: String, window: String, dots: [Dot], resets: [UInt64]) {
        self.account = account
        self.window = window
        self.dots = dots
        self.resets = resets
    }
}

/// The grid of the view "Hours": 7 rows (Monday first) of 24 hours.
public struct UsageGrid: Equatable, Sendable {
    /// `cells[weekday][hour]`: `weekday` 0 is Monday, `hour` 0 to 23.
    public var cells: [[Double]]

    public init(cells: [[Double]]) {
        self.cells = cells
    }

    /// The largest cell. 0 for a grid of zeros.
    public var max: Double { cells.joined().max() ?? 0 }
}

/// One row of the view "Turns".
public struct UsageTurnRow: Equatable, Sendable, Identifiable {
    /// "<chat_id>/<turn_id>".
    public var id: String
    public var tsMs: UInt64
    public var chatID: String
    /// `UsageBoard.tokensText` of the tokens of the row.
    public var tokens: String
    /// `UsageBoard.costText`.
    public var cost: String
    /// `ChatRows.duration`.
    public var duration: String
    /// The change of each limit over the turn, for example
    /// ["Session +3%", "Week, all models +1%"].
    public var changes: [String]
    /// Another chat ran a turn on the same account in that time: the
    /// changes are not of this turn alone. The row then says "shared".
    public var shared: Bool

    public init(id: String, tsMs: UInt64, chatID: String, tokens: String, cost: String, duration: String, changes: [String], shared: Bool) {
        self.id = id
        self.tsMs = tsMs
        self.chatID = chatID
        self.tokens = tokens
        self.cost = cost
        self.duration = duration
        self.changes = changes
        self.shared = shared
    }
}

/// One row of the view "Tools".
public struct UsageToolRow: Equatable, Sendable, Identifiable {
    public var tool: String
    /// "builtin" or "hub:<server>".
    public var source: String
    public var calls: UInt64
    public var failures: UInt64
    /// `ChatRows.duration` of the total time.
    public var duration: String
    /// `ByteCountFormatter` with `.file` of the output size.
    public var output: String

    /// "<tool>/<source>".
    public var id: String { "\(tool)/\(source)" }

    public init(tool: String, source: String, calls: UInt64, failures: UInt64, duration: String, output: String) {
        self.tool = tool
        self.source = source
        self.calls = calls
        self.failures = failures
        self.duration = duration
        self.output = output
    }
}

public enum UsageBoard {
    /// The names of the five buckets in the legend, in the order of
    /// `UsageRowValue.buckets`.
    public static let bucketNames = ["Input", "Cache read", "Cache write", "Output", "Reasoning"]

    /// The keys of the `usage_query` of a view (`group_by`, in order):
    /// - `.tokens`: `.day` for the grain `.day` and `.dayHour` for
    ///   `.hour`; then, for a split other than `.bucket`, the key of the
    ///   same name (`.agent`, `.account`, `.model`, `.organization`,
    ///   `.workspace`).
    /// - `.limits`: empty. The view asks `limit_history` only.
    /// - `.hours`: `.weekday`, `.hour`.
    /// - `.turns`: `.turn`.
    /// - `.tools`: `.tool`, `.source`.
    public static func groupBy(view: UsageView, split: UsageSplit, grain: UsageGrain) -> [UsageKeyName] {
        notBuilt("A32a")
    }

    /// True for the views that also ask `limit_history`: `.limits`,
    /// `.hours` and `.turns`.
    public static func needsLimits(_ view: UsageView) -> Bool {
        notBuilt("A32a")
    }

    /// The pieces of the bars of the view "Tokens", in the order of the
    /// rows. `x` is the first key of a row. A row with no key is left out.
    /// - `.bucket`: for each row, one piece for each bucket that is
    ///   reported and above 0, in the order of `bucketNames`, with that
    ///   name as its series.
    /// - Any other split: one piece for each row whose `tokens` is above
    ///   0. Its series is the second key of the row, or the name that
    ///   `names` has for it (the app knows the names of the IDs of
    ///   organizations and workspaces). A row with no second key has the
    ///   series "unknown".
    public static func bars(rows: [UsageRowValue], split: UsageSplit, names: [String: String]) -> [UsageBar] {
        notBuilt("A32a")
    }

    /// The words for a standard window: "session" is "Session",
    /// "weekly_all" is "Week, all models", "weekly_<x>" is "Week, <x>",
    /// any other name is itself.
    public static func windowTitle(_ window: String) -> String {
        notBuilt("A32a")
    }

    /// The lines of the view "Limits": one for each pair of account and
    /// window that has a sample, sorted by the account and then by the
    /// window (as `String` compares).
    /// - `dots`: the samples of the pair with a known percent, oldest
    ///   first (by `tsMs`; samples of the same time keep their order).
    /// - `resets`: each `resetsAtMs` of the pair that is above 0 and
    ///   inside `fromMs ..< toMs`, each value once, ascending. A sample
    ///   with no percent counts here too.
    public static func limitLines(points: [LimitPoint], fromMs: UInt64, toMs: UInt64) -> [LimitLine] {
        notBuilt("A32a")
    }

    /// The grid of tokens, from the rows of the query of `.hours`: the
    /// keys of a row are the weekday ("1" Monday to "7") and the hour
    /// ("00" to "23"), and its cell is its `tokens` (0 when none is
    /// reported). A row with other keys is left out. Every other cell is 0.
    public static func tokenGrid(rows: [UsageRowValue]) -> UsageGrid {
        notBuilt("A32a")
    }

    /// The grid of the rise of one limit (one account, one window). The
    /// samples of the pair with a known percent are taken oldest first.
    /// Each sample after the first adds its percent minus the percent of
    /// the sample before it to the cell of its own time, when that is
    /// above 0 (a fall is a reset, and adds nothing). The weekday and the
    /// hour of a sample are those of `tsMs` shifted by
    /// `utcOffsetMinutes`, in the Gregorian calendar.
    public static func riseGrid(points: [LimitPoint], account: String, window: String, utcOffsetMinutes: Int) -> UsageGrid {
        notBuilt("A32a")
    }

    /// The rows of the view "Turns", the newest turn first (by `tsMs`;
    /// rows of the same time keep their order), from the rows of the
    /// query of `.turns`.
    /// - `id` is the key of the row, `tokens`, `cost` and `duration` the
    ///   texts of this type, `shared` is true when `sharedTurns` is above 0.
    /// - `changes`: for each pair of account and window, sorted as in
    ///   `limitLines`, that has among `points` a sample with the trigger
    ///   "turn_start" and one with "turn_end" for the chat and the turn of
    ///   the row, both with a known percent: "<windowTitle> <change>%",
    ///   where the change is the end minus the start, rounded to a whole
    ///   number, always with its sign ("+3", "+0", "-2"). With more than
    ///   one such sample of a trigger, the first start and the last end count.
    public static func turnRows(rows: [UsageRowValue], points: [LimitPoint]) -> [UsageTurnRow] {
        notBuilt("A32a")
    }

    /// The rows of the view "Tools", in the order of the rows of the query
    /// of `.tools` (keys: the tool, the source). A row with fewer than two
    /// keys is left out.
    public static func toolRows(rows: [UsageRowValue]) -> [UsageToolRow] {
        notBuilt("A32a")
    }

    /// A count of tokens: `DiffCount.compact` ("812", "4.1k", "1.3M"), and
    /// "not reported" for `nil` (ARCHITECTURE.md section 21, rule 2).
    public static func tokensText(_ tokens: UInt64?) -> String {
        notBuilt("A32a")
    }

    /// A cost in dollars with two digits after the point: "$0.28",
    /// "$12.00", "$0.00".
    public static func costText(_ usd: Double) -> String {
        notBuilt("A32a")
    }
}

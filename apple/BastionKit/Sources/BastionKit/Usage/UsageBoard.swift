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
    private enum Prices: Equatable, Sendable { case legacy, complete, partial, missing, invalid }
    private var prices: Prices = .legacy
    private(set) var workspaceModelSummary: String?

    /// A zero amount is meaningful only if the host counted the contributing prices.
    public var reportedCost: Double? {
        guard costUsd.isFinite, costUsd >= 0 else { return nil }
        switch prices {
        case .legacy: return costUsd > 0 ? costUsd : nil
        case .complete, .partial: return costUsd
        case .missing, .invalid: return nil
        }
    }

    var pricesIncomplete: Bool { prices == .partial || reportedCost == nil }

    /// Prices and token buckets count contributing model rows, which can outnumber distinct turns.
    static func validatedPriceCoverage(in report: BNUsageReport) -> [BNUsagePriceCoverage]? {
        let coverage = report.priceCoverage
        guard report.dayCoverage.isEmpty, !coverage.isEmpty, report.rows.count == coverage.count else { return nil }
        var seen = Set<String>()
        let valid = zip(report.rows, coverage).allSatisfy { row, price in
            let cost = row.costReportedUsd
            return row.keys.count == 1 && row.keys[0].utf8.elementsEqual(price.key.utf8) && seen.insert(price.key).inserted
                && row.turns > 0 && row.sharedTurns <= row.turns && row.calls == 0 && row.failures == 0 && row.outputBytes == 0
                && row.tsMs == 0 && row.chatID.isEmpty && row.turnID.isEmpty
                && price.rows >= row.turns && price.reported <= price.rows
                && cost.isFinite && cost >= 0 && (price.reported > 0 || cost == 0)
        }
        return valid ? coverage : nil
    }

    /// Keep a bad coverage record from attributing another group's prices to this row.
    public static func pricedRows(in report: BNUsageReport) -> [Self] {
        var rows = report.rows.map(Self.init)
        if report.priceCoverage.isEmpty && report.dayCoverage.isEmpty { return rows }
        guard let coverage = validatedPriceCoverage(in: report) else {
            for index in rows.indices { rows[index].prices = .invalid }
            return rows
        }
        for index in rows.indices {
            let price = coverage[index]
            rows[index].prices = price.reported == 0 ? .missing : price.reported == price.rows ? .complete : .partial
        }
        if let summaries = modelSummaries(in: report) {
            for index in rows.indices { rows[index].workspaceModelSummary = summaries[index] }
        }
        return rows
    }

    static func displayableModel(_ name: String) -> Bool {
        name.utf8.count <= Limits.titleMaxBytes && name.lowercased() != "unknown"
            && name.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9_.+:-]*(\/[a-zA-Z0-9][a-zA-Z0-9_.+:-]*)*/) != nil
            && !ToolCallText.sensitive(name)
    }

    /// Each model contributes at most once to a turn. A turn can still
    /// contribute to several models, so compare their sum to the row count.
    private static func modelSummaries(in report: BNUsageReport) -> [String?]? {
        let models = report.workspaceModels
        guard !report.cut, !models.isEmpty, models.count <= Limits.usageRowsMax else { return nil }
        var result: [String?] = []
        var cursor = 0
        var previousID = ""
        for (row, price) in zip(report.rows, report.priceCoverage) {
            let id = price.key
            guard BastionID.isValid(id), previousID.utf8.lexicographicallyPrecedes(id.utf8) else { return nil }
            previousID = id
            var remaining = price.rows
            var previous: String?
            var best: UInt64 = 0
            var leader: String?
            var identified = true
            while cursor < models.count, models[cursor].workspaceID.utf8.elementsEqual(id.utf8) {
                let item = models[cursor]
                guard item.turns > 0, item.turns <= row.turns, item.turns <= remaining else { return nil }
                if let previous, !previous.utf8.lexicographicallyPrecedes(item.model.utf8) { return nil }
                previous = item.model
                remaining -= item.turns
                cursor += 1
                let name = item.model
                if !displayableModel(name) { identified = false }
                if item.turns > best {
                    leader = name
                    best = item.turns
                } else if item.turns == best {
                    leader = nil
                }
            }
            guard remaining == 0 else { return nil }
            let turns = row.turns == 1 ? "turn" : "turns"
            result.append(identified ? leader.map { "Most used · \($0) · \(best) of \(row.turns) \(turns)" } : nil)
        }
        return cursor == models.count ? result : nil
    }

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
    public var tokens: UInt64? { Self.sum(buckets) }

    /// Missing buckets stay unknown. A malformed total must never wrap around.
    public static func sum(_ values: [UInt64?]) -> UInt64? {
        var sum: UInt64?
        for case let value? in values {
            let (next, overflow) = (sum ?? 0).addingReportingOverflow(value)
            guard !overflow else { return nil }
            sum = next
        }
        return sum
    }
}

/// One limit sample (`LimitSample` of the schema).
public struct LimitPoint: Equatable, Sendable {
    public var tsMs: UInt64
    /// Card A42. The kind of the agent of the account (`LimitSample.agent`:
    /// "claude", "codex", CONTRACTS-5.md 12.1). Account "a" of Claude and
    /// account "a" of Codex are two accounts (13.1). Empty: a row of a host
    /// of an older part, known by its account alone.
    public var kind: String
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

    public init(
        tsMs: UInt64, account: String, window: String, usedPercent: Double?, resetsAtMs: UInt64 = 0, trigger: String = "event", chatID: String = "",
        turnID: String = "", kind: String = ""
    ) {
        self.tsMs = tsMs
        self.kind = kind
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

/// One line of the view "Limits": one window of one account of one kind.
public struct LimitLine: Equatable, Sendable, Identifiable {
    public struct Dot: Equatable, Sendable {
        public var tsMs: UInt64
        public var percent: Double

        public init(tsMs: UInt64, percent: Double) {
            self.tsMs = tsMs
            self.percent = percent
        }
    }

    /// Card A42. The kind of the account (`LimitPoint.kind`). Empty: a host
    /// of an older part.
    public var kind: String
    public var account: String
    public var window: String
    /// Oldest first.
    public var dots: [Dot]
    /// The times of the reset marks, oldest first.
    public var resets: [UInt64]

    /// "<account>/<window>"; with a kind, "<kind>" and U+001F before it
    /// (a kind is a word, and no name holds that character).
    /// `UsageBoard.limitKey(ofID:)` reads it back.
    public var id: String { kind.isEmpty ? "\(account)/\(window)" : "\(kind)\u{1F}\(account)/\(window)" }

    public init(account: String, window: String, dots: [Dot], resets: [UInt64], kind: String = "") {
        self.kind = kind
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

    /// One kind, one account and one window: the identity of a line of
    /// the limits (card A42: two kinds never share a line).
    private struct PairKey: Hashable {
        var kind: String
        var account: String
        var window: String

        init(_ point: LimitPoint) {
            kind = point.kind
            account = point.account
            window = point.window
        }

        /// By the account, then the kind, then the window.
        static func ordered(_ lhs: PairKey, _ rhs: PairKey) -> Bool {
            (lhs.account, lhs.kind, lhs.window) < (rhs.account, rhs.kind, rhs.window)
        }
    }

    /// Division that rounds towards minus infinity, so a shifted time
    /// before the epoch keeps its hour and its weekday.
    private static func floorDiv(_ value: Int64, _ divisor: Int64) -> Int64 {
        let quotient = value / divisor
        let remainder = value % divisor
        return remainder != 0 && (remainder < 0) != (divisor < 0) ? quotient - 1 : quotient
    }

    /// The oldest sample, the first in the array for equal times.
    private static func earliest(_ points: [LimitPoint]) -> LimitPoint? {
        points.enumerated().min { lhs, rhs in
            lhs.1.tsMs != rhs.1.tsMs ? lhs.1.tsMs < rhs.1.tsMs : lhs.0 < rhs.0
        }?.1
    }

    /// The newest sample, the last in the array for equal times.
    private static func latest(_ points: [LimitPoint]) -> LimitPoint? {
        points.enumerated().max { lhs, rhs in
            lhs.1.tsMs != rhs.1.tsMs ? lhs.1.tsMs < rhs.1.tsMs : lhs.0 < rhs.0
        }?.1
    }

    /// A change of a limit, rounded to a whole number, with its sign:
    /// "+3%", "+0%", "-88%".
    private static func signedPercent(_ value: Double) -> String {
        let whole = Int(value.rounded())
        return whole >= 0 ? "+\(whole)%" : "-\(abs(whole))%"
    }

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
        switch view {
        case .tokens:
            var keys: [UsageKeyName] = [grain == .day ? .day : .dayHour]
            if split != .bucket, let key = UsageKeyName(rawValue: split.rawValue) {
                keys.append(key)
            }
            return keys
        case .limits:
            return []
        case .hours:
            return [.weekday, .hour]
        case .turns:
            return [.turn]
        case .tools:
            return [.tool, .source]
        }
    }

    /// True for the views that also ask `limit_history`: `.limits`,
    /// `.hours` and `.turns`.
    public static func needsLimits(_ view: UsageView) -> Bool {
        switch view {
        case .limits, .hours, .turns: return true
        case .tokens, .tools: return false
        }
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
        var result: [UsageBar] = []
        for row in rows {
            guard let x = row.keys.first else { continue }
            if split == .bucket {
                for (index, bucket) in row.buckets.enumerated() {
                    if let value = bucket, value > 0 {
                        result.append(UsageBar(x: x, series: bucketNames[index], value: value))
                    }
                }
            } else {
                guard let tokens = row.tokens, tokens > 0 else { continue }
                let series: String
                if row.keys.count >= 2 {
                    let key = row.keys[1]
                    series = names[key] ?? key
                } else {
                    series = "unknown"
                }
                result.append(UsageBar(x: x, series: series, value: tokens))
            }
        }
        return result
    }

    /// The words for a standard window: "session" is "Session",
    /// "weekly_all" is "Week, all models", "weekly_<x>" is "Week, <x>",
    /// any other name is itself.
    public static func windowTitle(_ window: String) -> String {
        if window == "session" { return "Session" }
        if window == "weekly_all" { return "Week, all models" }
        if window.hasPrefix("weekly_") {
            let family = String(window.dropFirst("weekly_".count))
            if !family.isEmpty { return "Week, \(family)" }
        }
        return window
    }

    /// The lines of the view "Limits": one for each kind, account and
    /// window that has a sample, sorted by the account, then the kind, then
    /// the window (as `String` compares). With no kind on any sample (a
    /// host of an older part), one for each account and window, as before.
    /// - `dots`: the samples of the pair with a known percent, oldest
    ///   first (by `tsMs`; samples of the same time keep their order).
    /// - `resets`: each `resetsAtMs` of the pair that is above 0 and
    ///   inside `fromMs ..< toMs`, each value once, ascending. A sample
    ///   with no percent counts here too.
    public static func limitLines(points: [LimitPoint], fromMs: UInt64, toMs: UInt64) -> [LimitLine] {
        var grouped: [PairKey: [LimitPoint]] = [:]
        for point in points {
            grouped[PairKey(point), default: []].append(point)
        }
        return grouped.keys.sorted(by: PairKey.ordered).map { key in
            let samples = grouped[key] ?? []
            var withPercent: [(Int, LimitPoint)] = []
            for (index, sample) in samples.enumerated() where sample.usedPercent != nil {
                withPercent.append((index, sample))
            }
            withPercent.sort { lhs, rhs in
                lhs.1.tsMs != rhs.1.tsMs ? lhs.1.tsMs < rhs.1.tsMs : lhs.0 < rhs.0
            }
            let dots = withPercent.map { LimitLine.Dot(tsMs: $0.1.tsMs, percent: $0.1.usedPercent ?? 0) }
            var resetSet = Set<UInt64>()
            for sample in samples where sample.resetsAtMs > 0 && sample.resetsAtMs >= fromMs && sample.resetsAtMs < toMs {
                resetSet.insert(sample.resetsAtMs)
            }
            return LimitLine(account: key.account, window: key.window, dots: dots, resets: resetSet.sorted(), kind: key.kind)
        }
    }

    /// The grid of tokens, from the rows of the query of `.hours`: the
    /// keys of a row are the weekday ("1" Monday to "7") and the hour
    /// ("00" to "23"), and its cell is its `tokens` (0 when none is
    /// reported). A row with other keys is left out. Every other cell is 0.
    public static func tokenGrid(rows: [UsageRowValue]) -> UsageGrid {
        var cells = Array(repeating: Array(repeating: Double(0), count: 24), count: 7)
        for row in rows {
            guard row.keys.count >= 2 else { continue }
            guard let weekday = Int(row.keys[0]), (1...7).contains(weekday) else { continue }
            guard let hour = Int(row.keys[1]), (0...23).contains(hour) else { continue }
            cells[weekday - 1][hour] = Double(row.tokens ?? 0)
        }
        return UsageGrid(cells: cells)
    }

    /// The grid of the rise of one limit (one account, one window). The
    /// samples of the pair with a known percent are taken oldest first.
    /// Each sample after the first adds its percent minus the percent of
    /// the sample before it to the cell of its own time, when that is
    /// above 0 (a fall is a reset, and adds nothing). The weekday and the
    /// hour of a sample are those of `tsMs` shifted by
    /// `utcOffsetMinutes`, in the Gregorian calendar.
    public static func riseGrid(points: [LimitPoint], account: String, window: String, utcOffsetMinutes: Int) -> UsageGrid {
        riseGrid(points: points, kind: nil, account: account, window: window, utcOffsetMinutes: utcOffsetMinutes)
    }

    /// Card A42. `riseGrid` of the samples of one kind only (`nil`: of
    /// every kind, as above).
    public static func riseGrid(points: [LimitPoint], kind: String?, account: String, window: String, utcOffsetMinutes: Int) -> UsageGrid {
        var cells = Array(repeating: Array(repeating: Double(0), count: 24), count: 7)
        var ordered: [(Int, LimitPoint)] = []
        for (index, point) in points.enumerated()
            where point.account == account && point.window == window && point.usedPercent != nil && (kind.map { $0 == point.kind } ?? true) {
            ordered.append((index, point))
        }
        ordered.sort { lhs, rhs in
            lhs.1.tsMs != rhs.1.tsMs ? lhs.1.tsMs < rhs.1.tsMs : lhs.0 < rhs.0
        }
        guard var previousPercent = ordered.first?.1.usedPercent else { return UsageGrid(cells: cells) }
        for (_, point) in ordered.dropFirst() {
            guard let percent = point.usedPercent else { continue }
            let rise = percent - previousPercent
            previousPercent = percent
            guard rise > 0 else { continue }
            let shiftedMs = Int64(point.tsMs) + Int64(utcOffsetMinutes) * 60_000
            let minutes = floorDiv(shiftedMs, 60_000)
            let day = floorDiv(minutes, 1_440)
            let hour = Int(minutes - day * 1_440) / 60
            let weekday = Int(((day + 3) % 7 + 7) % 7)
            cells[weekday][hour] += rise
        }
        return UsageGrid(cells: cells)
    }

    /// The rows of the view "Turns", the newest turn first (by `tsMs`;
    /// rows of the same time keep their order), from the rows of the
    /// query of `.turns`.
    /// - `id` is the key of the row, `tokens`, `cost` and `duration` the
    ///   texts of this type, `shared` is true when `sharedTurns` is above 0.
    /// - `changes`: for each kind, account and window, sorted as in
    ///   `limitLines`, that has among `points` a sample with the trigger
    ///   "turn_start" and one with "turn_end" for the chat and the turn of
    ///   the row, both with a known percent: "<windowTitle> <change>%",
    ///   where the change is the end minus the start, rounded to a whole
    ///   number, always with its sign ("+3", "+0", "-2"). With more than
    ///   one such sample of a trigger, the first start and the last end count.
    public static func turnRows(rows: [UsageRowValue], points: [LimitPoint]) -> [UsageTurnRow] {
        var ordered: [(Int, UsageRowValue)] = []
        for (index, row) in rows.enumerated() { ordered.append((index, row)) }
        ordered.sort { lhs, rhs in
            lhs.1.tsMs != rhs.1.tsMs ? lhs.1.tsMs > rhs.1.tsMs : lhs.0 < rhs.0
        }
        return ordered.map { _, row in
            let id = row.keys.first ?? ""
            var starts: [PairKey: [LimitPoint]] = [:]
            var ends: [PairKey: [LimitPoint]] = [:]
            for point in points
                where point.chatID == row.chatID && point.turnID == row.turnID && point.usedPercent != nil {
                let key = PairKey(point)
                if point.trigger == "turn_start" {
                    starts[key, default: []].append(point)
                } else if point.trigger == "turn_end" {
                    ends[key, default: []].append(point)
                }
            }
            let keys = starts.keys.filter { ends[$0] != nil }.sorted(by: PairKey.ordered)
            var changes: [String] = []
            for key in keys {
                guard let start = earliest(starts[key] ?? []),
                      let end = latest(ends[key] ?? []),
                      let startPercent = start.usedPercent,
                      let endPercent = end.usedPercent
                else { continue }
                changes.append("\(windowTitle(key.window)) \(signedPercent(endPercent - startPercent))")
            }
            return UsageTurnRow(
                id: id, tsMs: row.tsMs, chatID: row.chatID,
                tokens: tokensText(row.tokens), cost: costText(row.costUsd),
                duration: ChatRows.duration(row.durationMs), changes: changes,
                shared: row.sharedTurns > 0)
        }
    }

    /// The rows of the view "Tools", in the order of the rows of the query
    /// of `.tools` (keys: the tool, the source). A row with fewer than two
    /// keys is left out.
    public static func toolRows(rows: [UsageRowValue]) -> [UsageToolRow] {
        var result: [UsageToolRow] = []
        for row in rows {
            guard row.keys.count >= 2 else { continue }
            result.append(
                UsageToolRow(
                    tool: row.keys[0], source: row.keys[1],
                    calls: row.calls, failures: row.failures,
                    duration: ChatRows.duration(row.durationMs),
                    output: ByteCountFormatter.string(fromByteCount: Int64(row.outputBytes), countStyle: .file)))
        }
        return result
    }

    /// Card A42. The kind, the account and the window of the `id` of a
    /// limit line (`LimitLine.id`). The account ends at the first "/" after
    /// the kind. `nil` for an `id` with no "/".
    public static func limitKey(ofID id: String) -> (kind: String, account: String, window: String)? {
        var rest = Substring(id)
        var kind = ""
        if let mark = rest.firstIndex(of: "\u{1F}") {
            kind = String(rest[rest.startIndex..<mark])
            rest = rest[rest.index(after: mark)...]
        }
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        return (kind, String(rest[rest.startIndex..<slash]), String(rest[rest.index(after: slash)...]))
    }

    /// Card A42. The name of the agent of each kind, for a line whose
    /// account name another kind shares: the `name` of the built-in entry
    /// of that kind ("Claude Code", "Codex", "OpenCode"), else of the first
    /// entry of that kind. The keys are the words of `LimitPoint.kind`.
    public static func kindNames(agents: [BNAgent]) -> [String: String] {
        var names: [String: String] = [:]
        for (kind, word) in [(BNAgentKind.claude, "claude"), (.codex, "codex"), (.acp, "acp")] {
            let entries = agents.filter { $0.kind == kind && !$0.name.isEmpty }
            if let entry = entries.first(where: \.builtIn) ?? entries.first { names[word] = entry.name }
        }
        return names
    }

    /// Card A42. The name of a limit line in the legend and the menus:
    /// "<account> · <windowTitle>"; and when another of `lines` has the
    /// same account and another kind, "<agent name> · <account> ·
    /// <windowTitle>", with the name of `kindNames` for its kind (the kind
    /// itself when it has none; nothing for no kind).
    public static func limitName(of line: LimitLine, among lines: [LimitLine], kindNames: [String: String]) -> String {
        let base = "\(line.account) · \(windowTitle(line.window))"
        let shared = lines.contains { $0.account == line.account && $0.kind != line.kind }
        guard shared, !line.kind.isEmpty else { return base }
        return "\(kindNames[line.kind] ?? line.kind) · \(base)"
    }

    /// A count of tokens: `DiffCount.compact` ("812", "4.1k", "1.3M"), and
    /// "not reported" for `nil` (ARCHITECTURE.md section 21, rule 2).
    public static func tokensText(_ tokens: UInt64?) -> String {
        guard let tokens else { return "not reported" }
        return DiffCount.compact(tokens)
    }

    /// A cost in dollars with two digits after the point: "$0.28",
    /// "$12.00", "$0.00".
    public static func costText(_ usd: Double) -> String {
        String(format: "$%.2f", usd)
    }
}

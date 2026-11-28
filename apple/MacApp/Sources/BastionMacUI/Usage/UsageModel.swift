import Foundation
import BastionKit

// Card A32b. What the five views of the usage ledger and of the limit
// history show (ARCHITECTURE.md section 21, "Dashboard"; CONTRACTS-6.md
// section 10). Card A928: they were a sheet; they are the Settings window's
// Usage page now (`UsageLedger`, `UsagePage.swift`), with the same model.

/// The span of time that the ledger asks for.
public enum UsageRange: String, Equatable, Sendable, CaseIterable {
    case day, week, month

    /// "24 hours", "7 days", "30 days".
    public var title: String {
        switch self {
        case .day: "24 hours"
        case .week: "7 days"
        case .month: "30 days"
        }
    }

    /// The length of the span, in milliseconds.
    public var milliseconds: UInt64 {
        switch self {
        case .day: 86_400_000
        case .week: 7 * 86_400_000
        case .month: 30 * 86_400_000
        }
    }
}

/// What the ledger of the Usage page shows. Its owner (card A35) asks the host for
/// `rows` and `points` (the keys: `UsageBoard.groupBy`; the limits:
/// `UsageBoard.needsLimits`) and gives a new model after each answer.
public struct UsageSheetModel: Equatable, Sendable {
    public var view: UsageView = .tokens
    public var split: UsageSplit = .bucket
    public var grain: UsageGrain = .day
    public var range: UsageRange = .week
    /// What the grid of the view "Hours" counts: "tokens", or the `id` of
    /// a limit line ("<account>/<window>", with its kind before it,
    /// `LimitLine.id`) for the rise of that limit.
    public var gridSource = "tokens"
    /// Card A42. The name of the agent of each kind of `LimitPoint.kind`
    /// (`UsageBoard.kindNames`), for the lines of two kinds that share an
    /// account name.
    public var kindNames: [String: String] = [:]
    /// The rows of the `usage_report` of this view.
    public var rows: [UsageRowValue] = []
    /// The samples of `limit_history`, for the views that need them.
    public var points: [LimitPoint] = []
    /// The names of the IDs that the rows hold: workspaces, organizations
    /// and chats.
    public var names: [String: String] = [:]
    /// The span of the query, and the offset of the time zone of the app.
    public var fromMs: UInt64 = 0
    public var toMs: UInt64 = 0
    public var utcOffsetMinutes = 0
    /// An answer is on its way.
    public var isLoading = false
    /// `UsageReport.cut` or `LimitSamples.cut`: not everything shows.
    public var cut = false
    /// Why the host refused. Empty: it did not.
    public var error = ""

    public init() {}

    /// The choices of the grid picker: "tokens" first, then the `id` of
    /// each line of `UsageBoard.limitLines(points:fromMs:toMs:)`, in order.
    public var gridSources: [String] {
        ["tokens"] + UsageBoard.limitLines(points: points, fromMs: fromMs, toMs: toMs).map(\.id)
    }

    /// The title of a grid source in its menu: "Tokens" for "tokens";
    /// for "<account>/<window>": "<account> · <UsageBoard.windowTitle(window)>".
    public static func gridSourceTitle(_ source: String) -> String {
        if source == "tokens" { return "Tokens" }
        guard let key = UsageBoard.limitKey(ofID: source) else { return source }
        return "\(key.account) · \(UsageBoard.windowTitle(key.window))"
    }

    /// Card A42. The title of a grid source in the menu of this model: the
    /// name of its line (`UsageBoard.limitName(of:among:kindNames:)`), so a
    /// line of a kind whose account name another kind shares has the name
    /// of its agent; else `gridSourceTitle`.
    public func title(ofGridSource source: String) -> String {
        let lines = UsageBoard.limitLines(points: points, fromMs: fromMs, toMs: toMs)
        guard let line = lines.first(where: { $0.id == source }) else { return Self.gridSourceTitle(source) }
        return UsageBoard.limitName(of: line, among: lines, kindNames: kindNames)
    }

    /// The time of a turn in its row: the format `d MMM h:mm a` ("9 Nov
    /// 1:00 AM") of a `DateFormatter` with the locale `en_US_POSIX` and
    /// the time zone that is `utcOffsetMinutes` east of UTC.
    public static func timeText(tsMs: UInt64, utcOffsetMinutes: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: utcOffsetMinutes * 60)
        formatter.dateFormat = "d MMM h:mm a"
        return formatter.string(from: Date(timeIntervalSince1970: Double(tsMs) / 1000))
    }
}

/// What the owner did in the ledger. The view changes nothing itself: its
/// owner asks the host again and gives a new model.
public enum UsageSheetAction: Equatable, Sendable {
    case selectView(UsageView)
    case selectSplit(UsageSplit)
    case selectGrain(UsageGrain)
    case selectRange(UsageRange)
    case selectGridSource(String)
    /// A click on a row of the view "Turns": its chat ID.
    case openChat(String)
}

/// The identifiers of the ledger's views, for the tests.
public enum UsageSheetID {
    /// The tab of a view.
    public static func tab(_ view: UsageView) -> String { "usage.tab.\(view.rawValue)" }
    /// The four pickers.
    public static let range = "usage.range"
    public static let split = "usage.split"
    public static let grain = "usage.grain"
    public static let gridSource = "usage.gridSource"
    /// The view of a chart (the `NSHostingView`), of the grid, and of a table.
    public static let chart = "usage.chart"
    public static let grid = "usage.grid"
    public static let table = "usage.table"
    /// A cell of the grid: `weekday` 0 (Monday) to 6, `hour` 0 to 23.
    public static func cell(_ weekday: Int, _ hour: Int) -> String { "usage.cell.\(weekday).\(hour)" }
    /// A row of a table, by the `id` of its value.
    public static func row(_ id: String) -> String { "usage.row.\(id)" }
    /// "Loading…", "No usage in this span.", or the error.
    public static let status = "usage.status"
    /// The note of a cut answer.
    public static let note = "usage.note"
}

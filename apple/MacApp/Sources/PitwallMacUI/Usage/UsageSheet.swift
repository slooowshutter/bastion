import AppKit
import Charts
import PitwallKit
import SwiftUI

// Card A32b. The usage sheet: the five views of the usage ledger and of
// the limit history (ARCHITECTURE.md section 21, "Dashboard"). The numbers
// come from `UsageBoard` (PitwallKit, card A32a): this file only draws.
// The two charts are Swift Charts, a framework of the system. Every size,
// font and color is in `Theme.Usage`, `Theme.Sheet` and `Theme.Color`.
// CONTRACTS-6.md section 10.

/// The span of time that the sheet asks for.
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

/// What the usage sheet shows. Its owner (card A35) asks the host for
/// `rows` and `points` (the keys: `UsageBoard.groupBy`; the limits:
/// `UsageBoard.needsLimits`) and gives a new model after each answer.
public struct UsageSheetModel: Equatable, Sendable {
    public var view: UsageView = .tokens
    public var split: UsageSplit = .bucket
    public var grain: UsageGrain = .day
    public var range: UsageRange = .week
    /// What the grid of the view "Hours" counts: "tokens", or the `id` of
    /// a limit line ("<account>/<window>") for the rise of that limit.
    public var gridSource = "tokens"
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
        notBuilt("A32b")
    }

    /// The title of a grid source in its menu: "Tokens" for "tokens";
    /// for "<account>/<window>": "<account> · <UsageBoard.windowTitle(window)>".
    public static func gridSourceTitle(_ source: String) -> String {
        notBuilt("A32b")
    }

    /// The time of a turn in its row: the format `d MMM h:mm a` ("9 Nov
    /// 1:00 AM") of a `DateFormatter` with the locale `en_US_POSIX` and
    /// the time zone that is `utcOffsetMinutes` east of UTC.
    public static func timeText(tsMs: UInt64, utcOffsetMinutes: Int) -> String {
        notBuilt("A32b")
    }
}

/// What the owner did in the usage sheet. The view changes nothing
/// itself: its owner asks the host again and gives a new model.
public enum UsageSheetAction: Equatable, Sendable {
    case selectView(UsageView)
    case selectSplit(UsageSplit)
    case selectGrain(UsageGrain)
    case selectRange(UsageRange)
    case selectGridSource(String)
    /// A click on a row of the view "Turns": its chat ID.
    case openChat(String)
    case close
}

public enum UsageSheetID {
    public static let heading = "usage.heading"
    public static let close = "usage.close"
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

/// The usage sheet: a view of `Theme.Usage.size`, on `surface`.
///
/// The view is "dumb": a click and a choice of a menu send an action
/// through `onAction` and change nothing. Every button is an `NSControl`.
/// The view lays out and draws with no window on the screen (a chart of
/// Swift Charts in an `NSHostingView` does too).
///
/// **The layout**, with `Theme.Sheet.padding` around, from the top:
/// 1. A row of `Theme.Sheet.buttonHeight`: the heading
///    (`UsageSheetID.heading`: "Usage", as the title of a sheet) at the
///    left, and at the right the button "Done" (`UsageSheetID.close`, a
///    button of the sheet), which sends `.close`. Then `Theme.Sheet.gap`.
/// 2. **The tabs**, a row of `tabHeight`: one button for each
///    `UsageView`, in order, `tabGap` apart, from the left
///    (`UsageSheetID.tab(view)`): a pill with corners of half its height
///    and `tabPaddingX` at each side, its title in
///    `Theme.Font.ui(tabSize)`. The tab of `model.view` has `raised`
///    behind it and is in `text`; the others have nothing behind them and
///    are in `mute`. A click sends `.selectView`. At the right of the
///    same row, `Theme.Sheet.buttonGap` apart, the pickers that the view
///    has, the range last (so at the right edge):
///    - `.tokens`: the split (`UsageSheetID.split`), the grain
///      (`UsageSheetID.grain`), the range;
///    - `.hours`: the grid source (`UsageSheetID.gridSource`), the range;
///    - the other views: the range (`UsageSheetID.range`).
///
///    A picker is an `NSPopUpButton` in the dark look, `tabHeight` high,
///    with one item for each choice, in order: its title is the `title`
///    of the choice (for a grid source: `gridSourceTitle`), its
///    `representedObject` the raw value of the choice (for a grid source:
///    the source), and the item of the model is the selected one. Each
///    item has its own `target` and `action`, so
///    `menu.performActionForItem(at:)` picks it as a click does. A pick
///    sends the action of its picker. A picker that the view does not
///    have is hidden. Then `rowBottom`.
/// 3. **The content** takes the rest, down to the note or to the bottom
///    padding. Exactly one of these shows:
///    - **The status** (`UsageSheetID.status`), centered in the content,
///      in `Theme.Font.ui(Theme.Sheet.textSize)`: `model.error` in `del`
///      when it is not empty; else "Loading…" in `mute` while `isLoading`
///      and there is nothing to draw; else "No usage in this span." in
///      `mute` when there is nothing to draw. "Nothing to draw": for
///      `.limits`, no line; for `.hours`, a grid whose `max` is 0; for
///      the others, no bar and no row.
///    - `.tokens`: **a chart** in an `NSHostingView` with the identifier
///      `UsageSheetID.chart`: one stacked bar (`BarMark`) for each `x` of
///      `UsageBoard.bars(rows:split:names:)`, with one piece for each
///      bar value, colored by its series. For the split `.bucket` the
///      five series have the colors of `bucketColors`, in the order of
///      `UsageBoard.bucketNames` (a series with no bar keeps its color);
///      for any other split the series take `seriesColors` in turn, in
///      the order of their first bar. The legend is under the chart.
///    - `.limits`: **a chart** with the same identifier: one line
///      (`LineMark`, with a point at each dot) for each line of
///      `UsageBoard.limitLines`, over the time from `fromMs` to `toMs`,
///      on a scale from 0 to 100 percent, colored with `seriesColors` in
///      turn, named "<account> · <windowTitle>" in the legend; and a
///      dashed vertical line (`RuleMark`) in the color of its line at
///      each of its `resets`.
///    - `.hours`: **the grid** (`UsageSheetID.grid`): 7 rows (Monday at
///      the top) of 24 cells, with the short names of the weekdays
///      ("Mon" to "Sun") at the left and the hours "0", "6", "12", "18"
///      above their columns, in `Theme.Font.ui(axisSize)`, `mute`. The
///      cells share the room that is left, `gridCellGap` apart, with
///      corners of `gridCellRadius`. A cell is a view with the
///      identifier `UsageSheetID.cell(weekday, hour)`: `raised` behind,
///      and over it `Theme.Color.blue` at an opacity of its value divided
///      by the `max` of the grid. Its tooltip is its value: for tokens
///      `UsageBoard.tokensText`, for a limit the rise with one digit
///      after the point and "%". The grid is `UsageBoard.tokenGrid(rows:)`
///      for the source "tokens", else `UsageBoard.riseGrid` of the
///      account and the window of the source (cut at its first "/").
///    - `.turns`: **a table** (`UsageSheetID.table`: an `NSTableView` in a
///      scroll view, a row height of `tableRowHeight`, a head row in
///      `Theme.Font.ui(tableHeadSize, .medium)`, `mute`) with one row for
///      each value of `UsageBoard.turnRows(rows:points:)` and the columns
///      "When" (`timeText`), "Chat" (the name that `names` has for
///      `chatID`, else "Deleted chat"), "Tokens", "Cost", "Time"
///      (`duration`) and "Limits" (`changes` joined with ", ", and
///      "shared" as the last part when the row is `shared`). The view of
///      a row has the identifier `UsageSheetID.row(id)`. Text is
///      `Theme.Font.ui(tableSize)` in `body`; the numbers are
///      `Theme.Font.mono(tableSize)`. A click on a row sends
///      `.openChat(chatID)` (see `activateRow`).
///    - `.tools`: **a table** with the same identifier, of
///      `UsageBoard.toolRows(rows:)`, with the columns "Tool", "Source",
///      "Calls", "Failed" (in `del` when above 0), "Time" and "Output".
/// 4. **The note** (`UsageSheetID.note`), only when `cut`: "The host cut
///    the answer: not everything is here.", `Theme.Review.noteHeight`
///    high, in `Theme.Font.ui(Theme.Review.noteSize)`, `amber`.
///
/// Both charts are on `surface`, with their axis text and their legend
/// in `axisSize` and `mute`, and their grid lines in `line`.
@MainActor
public final class UsageSheet: NSView {
    /// What the view shows. A new value never sends an action.
    public var model: UsageSheetModel {
        get { notBuilt("A32b") }
        set { notBuilt("A32b") }
    }

    public var onAction: (@MainActor (UsageSheetAction) -> Void)?

    public init(model: UsageSheetModel) {
        notBuilt("A32b")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("UsageSheet is made in code")
    }

    /// What a click on the row at this place of the table does. In the
    /// view "Turns": `.openChat` with the chat ID of that row. In any
    /// other view, and for a place outside the rows: nothing. The action
    /// of the table calls it with its `clickedRow`.
    public func activateRow(_ index: Int) {
        notBuilt("A32b")
    }
}

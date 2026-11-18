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

/// The numbers of the sheet that `Theme` does not hold: the widths and gaps
/// of its own parts.
@MainActor
private enum UsageMetric {
    /// The room that a pop up button adds around the longest of its titles.
    static let pickerExtra: CGFloat = 30
    /// Between a weekday name, the hour row and the cells of the grid.
    static let gridLabelGap: CGFloat = 6
    /// The side of a point of a line of the limits, in points.
    static let pointSize: CGFloat = 8
}

/// A time in milliseconds since the epoch as a `Date`, for the axis of a
/// chart.
private func usageDate(_ ms: UInt64) -> Date {
    Date(timeIntervalSince1970: Double(ms) / 1000)
}

/// A button of the sheet that reports a press through `onPress` and changes
/// nothing itself. Its title is text of `Theme`, at its `fittingSize`.
@MainActor
private final class UsageButton: NSButton {
    var onPress: (@MainActor () -> Void)?

    init(title: String, pill: Bool = false) {
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        wantsLayer = true
        if pill {
            layer?.cornerRadius = Theme.Usage.tabHeight / 2
        } else {
            layer?.cornerRadius = Theme.Sheet.buttonRadius
            layer?.backgroundColor = Theme.Color.raised.cgColor
        }
        target = self
        action = #selector(fire)
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: Theme.Font.ui(pill ? Theme.Usage.tabSize : Theme.Sheet.buttonSize, pill ? .regular : .medium), .foregroundColor: Theme.Color.text]
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("UsageButton is made in code")
    }

    /// A pill of a view: `raised` behind and `text` when it is selected,
    /// nothing behind and `mute` when it is not.
    func setSelected(_ selected: Bool) {
        layer?.backgroundColor = selected ? Theme.Color.raised.cgColor : nil
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: Theme.Font.ui(Theme.Usage.tabSize), .foregroundColor: selected ? Theme.Color.text : Theme.Color.mute]
        )
    }

    @objc private func fire() {
        onPress?()
    }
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
///      `UsageBoard.bucketNames` (a series with no bar keeps its color).
///      `bucketColors` is `Theme.Usage.bucketColors` with cache write
///      (the third) set to `Theme.Color.orange`: the theme gives cache
///      read and cache write two greys that cannot be told apart, and the
///      theme has no purple. For any other split the series take
///      `seriesColors` in turn, in
///      the order of their first bar. The legend is under the chart.
///    - `.limits`: **a chart** with the same identifier: one line
///      (`LineMark`, with a point at each dot) for each line of
///      `UsageBoard.limitLines`, over the time from `fromMs` to `toMs`,
///      on a scale from 0 to 100 percent, colored with `seriesColors` in
///      turn, named "<account> · <windowTitle>" in the legend (card A42:
///      `UsageBoard.limitName(of:among:kindNames:)`, with the name of the
///      agent before it when two kinds share the account name); and a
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
///      for the source "tokens", else `UsageBoard.riseGrid` of the kind,
///      the account and the window of the source (`UsageBoard.limitKey`).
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
///    high, in `Theme.Font.ui(Theme.Review.metaSize)`, `amber`.
///
/// Both charts are on `surface`, with their axis text and their legend
/// in `axisSize` and `mute`, and their grid lines in `line`.
@MainActor
public final class UsageSheet: NSView {
    /// What the view shows. A new value never sends an action.
    public var model: UsageSheetModel {
        get { current }
        set {
            current = newValue
            refresh()
        }
    }

    public var onAction: (@MainActor (UsageSheetAction) -> Void)?

    private var current = UsageSheetModel()

    private let headingField = NSTextField(labelWithString: "Usage")
    private let closeButton = UsageButton(title: "Done")
    private var tabButtons: [UsageView: UsageButton] = [:]

    private let splitPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let grainPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let rangePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let gridSourcePopup = NSPopUpButton(frame: .zero, pullsDown: false)

    private let chartHost: NSHostingView<AnyView>
    private let gridView = UsageGridView()
    private let table = NSTableView()
    private let tableScroll = NSScrollView()
    private let statusField = NSTextField(labelWithString: "")
    private let noteField = NSTextField(labelWithString: "The host cut the answer: not everything is here.")

    private enum TableKind { case none, turns, tools }
    private var tableKind: TableKind = .none
    private var turnRows: [UsageTurnRow] = []
    private var toolRows: [UsageToolRow] = []

    public init(model: UsageSheetModel) {
        current = model
        chartHost = NSHostingView(rootView: AnyView(EmptyView()))
        super.init(frame: NSRect(origin: .zero, size: Theme.Usage.size))
        build()
        refresh()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("UsageSheet is made in code")
    }

    public override var isFlipped: Bool { true }

    public override func draw(_ dirtyRect: NSRect) {
        Theme.Color.surface.setFill()
        dirtyRect.fill()
    }

    /// What a click on the row at this place of the table does. In the
    /// view "Turns": `.openChat` with the chat ID of that row. In any
    /// other view, and for a place outside the rows: nothing. The action
    /// of the table calls it with its `clickedRow`.
    public func activateRow(_ index: Int) {
        guard current.view == .turns else { return }
        let rows = UsageBoard.turnRows(rows: current.rows, points: current.points)
        guard index >= 0, index < rows.count else { return }
        onAction?(.openChat(rows[index].chatID))
    }

    // MARK: - building

    private func build() {
        headingField.identifier = NSUserInterfaceItemIdentifier(UsageSheetID.heading)
        headingField.font = Theme.Font.ui(Theme.Sheet.titleSize, .semibold)
        headingField.textColor = Theme.Color.text
        headingField.maximumNumberOfLines = 1

        closeButton.identifier = NSUserInterfaceItemIdentifier(UsageSheetID.close)
        closeButton.onPress = { [weak self] in self?.onAction?(.close) }
        addSubview(closeButton)

        for view in UsageView.allCases {
            let button = UsageButton(title: view.title, pill: true)
            button.identifier = NSUserInterfaceItemIdentifier(UsageSheetID.tab(view))
            button.onPress = { [weak self] in self?.onAction?(.selectView(view)) }
            tabButtons[view] = button
            addSubview(button)
        }

        configure(splitPopup, id: UsageSheetID.split, selector: #selector(splitChosen(_:)))
        configure(grainPopup, id: UsageSheetID.grain, selector: #selector(grainChosen(_:)))
        configure(rangePopup, id: UsageSheetID.range, selector: #selector(rangeChosen(_:)))
        configure(gridSourcePopup, id: UsageSheetID.gridSource, selector: #selector(gridSourceChosen(_:)))

        chartHost.identifier = NSUserInterfaceItemIdentifier(UsageSheetID.chart)
        addSubview(chartHost)

        gridView.identifier = NSUserInterfaceItemIdentifier(UsageSheetID.grid)
        addSubview(gridView)

        tableScroll.drawsBackground = false
        tableScroll.borderType = .noBorder
        tableScroll.hasVerticalScroller = true
        tableScroll.hasHorizontalScroller = false
        tableScroll.autohidesScrollers = true
        tableScroll.scrollerStyle = .overlay
        table.style = .plain
        table.rowHeight = Theme.Usage.tableRowHeight
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.backgroundColor = .clear
        table.gridStyleMask = []
        table.focusRingType = .none
        table.allowsColumnReordering = false
        table.allowsColumnResizing = false
        table.allowsMultipleSelection = false
        table.headerView = NSTableHeaderView()
        table.identifier = NSUserInterfaceItemIdentifier(UsageSheetID.table)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(tableClicked)
        tableScroll.documentView = table
        addSubview(tableScroll)

        statusField.identifier = NSUserInterfaceItemIdentifier(UsageSheetID.status)
        statusField.font = Theme.Font.ui(Theme.Sheet.textSize)
        statusField.textColor = Theme.Color.mute
        statusField.alignment = .center
        statusField.maximumNumberOfLines = 1
        addSubview(statusField)

        noteField.identifier = NSUserInterfaceItemIdentifier(UsageSheetID.note)
        noteField.font = Theme.Font.ui(Theme.Review.metaSize)
        noteField.textColor = Theme.Color.amber
        noteField.maximumNumberOfLines = 1
        addSubview(noteField)

        addSubview(headingField)

        for popup in [splitPopup, grainPopup, rangePopup, gridSourcePopup] {
            addSubview(popup)
        }
    }

    private func configure(_ popup: NSPopUpButton, id: String, selector: Selector) {
        popup.identifier = NSUserInterfaceItemIdentifier(id)
        popup.appearance = NSAppearance(named: .darkAqua)
        popup.isBordered = true
        popup.font = Theme.Font.ui(Theme.Usage.tabSize)
        popup.target = self
        popup.action = selector
    }

    // MARK: - drawing from the model

    private func refresh() {
        refreshTabs()
        refreshPickers()
        refreshContent()
        needsLayout = true
    }

    private func refreshTabs() {
        for (view, button) in tabButtons {
            button.setSelected(view == current.view)
        }
    }

    private func refreshPickers() {
        fill(rangePopup, choices: UsageRange.allCases.map { ($0.title, $0.rawValue) }, selected: current.range.rawValue)
        fill(splitPopup, choices: UsageSplit.allCases.map { ($0.title, $0.rawValue) }, selected: current.split.rawValue)
        fill(grainPopup, choices: UsageGrain.allCases.map { ($0.title, $0.rawValue) }, selected: current.grain.rawValue)
        fill(gridSourcePopup, choices: current.gridSources.map { (current.title(ofGridSource: $0), $0) }, selected: current.gridSource)

        splitPopup.isHidden = current.view != .tokens
        grainPopup.isHidden = current.view != .tokens
        gridSourcePopup.isHidden = current.view != .hours
        rangePopup.isHidden = false
    }

    private func fill(_ popup: NSPopUpButton, choices: [(String, String)], selected: String) {
        popup.removeAllItems()
        for (title, value) in choices {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = value
            item.target = self
            item.action = popup.action
            popup.menu?.addItem(item)
            if value == selected { popup.select(item) }
        }
    }

    /// What the content of the sheet is: which of the five views shows, and
    /// whether the status takes its place.
    private func refreshContent() {
        let hasContent: Bool
        switch current.view {
        case .tokens:
            hasContent = !UsageBoard.bars(rows: current.rows, split: current.split, names: current.names).isEmpty
        case .limits:
            hasContent = !UsageBoard.limitLines(points: current.points, fromMs: current.fromMs, toMs: current.toMs).isEmpty
        case .hours:
            hasContent = currentGrid().max > 0
        case .turns:
            hasContent = !UsageBoard.turnRows(rows: current.rows, points: current.points).isEmpty
        case .tools:
            hasContent = !UsageBoard.toolRows(rows: current.rows).isEmpty
        }

        let status = statusShown(hasContent: hasContent)
        statusField.isHidden = !status
        if status {
            if !current.error.isEmpty {
                statusField.stringValue = current.error
                statusField.textColor = Theme.Color.del
            } else if current.isLoading {
                statusField.stringValue = "Loading…"
                statusField.textColor = Theme.Color.mute
            } else {
                statusField.stringValue = "No usage in this span."
                statusField.textColor = Theme.Color.mute
            }
        }

        let charts = !status && (current.view == .tokens || current.view == .limits)
        let grid = !status && current.view == .hours
        let table = !status && (current.view == .turns || current.view == .tools)

        chartHost.isHidden = !charts
        gridView.isHidden = !grid
        tableScroll.isHidden = !table

        if charts {
            chartHost.rootView = current.view == .tokens ? tokenChart() : limitChart()
        }
        if grid {
            gridView.configure(grid: currentGrid(), isTokens: current.gridSource == "tokens")
        }
        setTable(shown: table)

        noteField.isHidden = !current.cut
    }

    private func statusShown(hasContent: Bool) -> Bool {
        !current.error.isEmpty || !hasContent
    }

    private func currentGrid() -> UsageGrid {
        if current.gridSource == "tokens" { return UsageBoard.tokenGrid(rows: current.rows) }
        guard let key = UsageBoard.limitKey(ofID: current.gridSource) else {
            return UsageGrid(cells: Array(repeating: Array(repeating: 0, count: 24), count: 7))
        }
        // Card A42: the samples of the kind of the line only.
        return UsageBoard.riseGrid(
            points: current.points, kind: key.kind, account: key.account, window: key.window, utcOffsetMinutes: current.utcOffsetMinutes)
    }

    private func setTable(shown: Bool) {
        guard shown else {
            tableKind = .none
            return
        }
        switch current.view {
        case .turns:
            tableKind = .turns
            turnRows = UsageBoard.turnRows(rows: current.rows, points: current.points)
            configureTable(titles: ["When", "Chat", "Tokens", "Cost", "Time", "Limits"])
        case .tools:
            tableKind = .tools
            toolRows = UsageBoard.toolRows(rows: current.rows)
            configureTable(titles: ["Tool", "Source", "Calls", "Failed", "Time", "Output"])
        default:
            tableKind = .none
        }
        table.reloadData()
    }

    private func configureTable(titles: [String]) {
        guard table.tableColumns.map(\.title) != titles else { return }
        for column in table.tableColumns { table.removeTableColumn(column) }
        for (index, title) in titles.enumerated() {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("usage.column.\(index)"))
            column.title = title
            column.resizingMask = .autoresizingMask
            column.headerCell.attributedStringValue = NSAttributedString(
                string: title,
                attributes: [.font: Theme.Font.ui(Theme.Usage.tableHeadSize, .medium), .foregroundColor: Theme.Color.mute]
            )
            table.addTableColumn(column)
        }
    }

    // MARK: - the two charts

    /// The name of a line of the limits in its legend.
    static func limitName(account: String, window: String) -> String {
        "\(account) · \(UsageBoard.windowTitle(window))"
    }

    /// The colors of the five token buckets, in the order of
    /// `UsageBoard.bucketNames`. `Theme.Usage.bucketColors` gives cache read
    /// and cache write two greys that cannot be told apart, so cache write
    /// takes `Theme.Color.orange`, the nearest distinct color of the theme.
    static let bucketColors: [NSColor] = {
        var colors = Theme.Usage.bucketColors
        colors[2] = Theme.Color.orange
        return colors
    }()

    /// The dots of a line, cut into runs of straight segments at the reset
    /// marks of its window. A run holds consecutive dots, and no run crosses
    /// a reset: the segment before a reset ends at the last dot before it,
    /// and the line starts again at the first dot at or after it. Joining
    /// across a reset would draw a fall that did not happen in that shape.
    static func limitSegments(_ line: LimitLine) -> [[LimitLine.Dot]] {
        guard let first = line.dots.first else { return [] }
        guard !line.resets.isEmpty else { return [line.dots] }
        var segments: [[LimitLine.Dot]] = []
        var current: [LimitLine.Dot] = [first]
        for dot in line.dots.dropFirst() {
            guard let previous = current.last else { continue }
            let crossed = line.resets.contains { $0 > previous.tsMs && $0 <= dot.tsMs }
            if crossed {
                segments.append(current)
                current = []
            }
            current.append(dot)
        }
        segments.append(current)
        return segments
    }

    private func tokenChart() -> AnyView {
        let bars = UsageBoard.bars(rows: current.rows, split: current.split, names: current.names)
        var order: [String] = []
        for bar in bars where !order.contains(bar.series) { order.append(bar.series) }
        let domain: [String]
        let colors: [Color]
        if current.split == .bucket {
            domain = UsageBoard.bucketNames
            colors = UsageSheet.bucketColors.map { Color(nsColor: $0) }
        } else {
            domain = order
            colors = order.enumerated().map { Color(nsColor: Theme.Usage.seriesColors[$0.offset % Theme.Usage.seriesColors.count]) }
        }
        return AnyView(
            Chart {
                ForEach(Array(bars.enumerated()), id: \.offset) { pair in
                    BarMark(
                        x: .value("Time", pair.element.x),
                        y: .value("Tokens", Double(pair.element.value)),
                        stacking: .standard
                    )
                    .foregroundStyle(by: .value("Series", pair.element.series))
                }
            }
            .chartForegroundStyleScale(domain: domain, range: colors)
            .chartLegend(position: .bottom, alignment: .leading)
            .chartXAxis { axisMarks() }
            .chartYAxis { axisMarks() }
        )
    }

    private func limitChart() -> AnyView {
        let lines = UsageBoard.limitLines(points: current.points, fromMs: current.fromMs, toMs: current.toMs)
        // Card A42: two kinds that share an account name are two lines.
        let names = Dictionary(lines.map { ($0.id, UsageBoard.limitName(of: $0, among: lines, kindNames: current.kindNames)) }, uniquingKeysWith: { first, _ in first })
        let domain = lines.map { names[$0.id] ?? $0.id }
        let colors = lines.enumerated().map { Color(nsColor: Theme.Usage.seriesColors[$0.offset % Theme.Usage.seriesColors.count]) }
        let from = usageDate(current.fromMs)
        let to = usageDate(current.toMs)
        return AnyView(
            Chart {
                ForEach(lines) { line in
                    let name = names[line.id] ?? line.id
                    ForEach(Array(UsageSheet.limitSegments(line).enumerated()), id: \.offset) { segment in
                        ForEach(Array(segment.element.enumerated()), id: \.offset) { pair in
                            LineMark(
                                x: .value("Time", usageDate(pair.element.tsMs)),
                                y: .value("Percent", pair.element.percent),
                                series: .value("Segment", "\(name)#\(segment.offset)")
                            )
                            .foregroundStyle(by: .value("Line", name))
                            .interpolationMethod(.linear)
                        }
                    }
                    ForEach(Array(line.dots.enumerated()), id: \.offset) { pair in
                        PointMark(
                            x: .value("Time", usageDate(pair.element.tsMs)),
                            y: .value("Percent", pair.element.percent)
                        )
                        .foregroundStyle(by: .value("Line", name))
                        .symbolSize(UsageMetric.pointSize)
                    }
                }
                ForEach(Array(lines.enumerated()), id: \.offset) { pair in
                    ForEach(Array(pair.element.resets.enumerated()), id: \.offset) { reset in
                        RuleMark(x: .value("Time", usageDate(reset.element)))
                            .foregroundStyle(Color(nsColor: Theme.Usage.seriesColors[pair.offset % Theme.Usage.seriesColors.count]))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                }
            }
            .chartForegroundStyleScale(domain: domain, range: colors)
            .chartXScale(domain: from...to)
            .chartYScale(domain: 0...100)
            .chartLegend(position: .bottom, alignment: .leading)
            .chartXAxis { axisMarks() }
            .chartYAxis { axisMarks() }
        )
    }

    @AxisContentBuilder
    private func axisMarks() -> some AxisContent {
        AxisMarks { _ in
            AxisGridLine().foregroundStyle(Color(nsColor: Theme.Color.line))
            AxisTick().foregroundStyle(Color(nsColor: Theme.Color.mute))
            AxisValueLabel()
                .font(.system(size: Theme.Usage.axisSize))
                .foregroundStyle(Color(nsColor: Theme.Color.mute))
        }
    }

    // MARK: - actions

    @objc private func splitChosen(_ sender: Any?) {
        if let value = chosenValue(sender, from: splitPopup), let split = UsageSplit(rawValue: value) {
            onAction?(.selectSplit(split))
        }
        reselect(splitPopup, value: current.split.rawValue)
    }

    @objc private func grainChosen(_ sender: Any?) {
        if let value = chosenValue(sender, from: grainPopup), let grain = UsageGrain(rawValue: value) {
            onAction?(.selectGrain(grain))
        }
        reselect(grainPopup, value: current.grain.rawValue)
    }

    @objc private func rangeChosen(_ sender: Any?) {
        if let value = chosenValue(sender, from: rangePopup), let range = UsageRange(rawValue: value) {
            onAction?(.selectRange(range))
        }
        reselect(rangePopup, value: current.range.rawValue)
    }

    @objc private func gridSourceChosen(_ sender: Any?) {
        if let value = chosenValue(sender, from: gridSourcePopup) {
            onAction?(.selectGridSource(value))
        }
        reselect(gridSourcePopup, value: current.gridSource)
    }

    /// Puts the shown choice of a picker back to the one of the model: a
    /// pick sends an action and changes nothing that shows.
    private func reselect(_ popup: NSPopUpButton, value: String) {
        for item in popup.menu?.items ?? [] where (item.representedObject as? String) == value {
            popup.select(item)
            return
        }
    }

    private func chosenValue(_ sender: Any?, from popup: NSPopUpButton) -> String? {
        if let item = sender as? NSMenuItem, let value = item.representedObject as? String { return value }
        return popup.selectedItem?.representedObject as? String
    }

    @objc private func tableClicked() {
        activateRow(table.clickedRow)
    }

    // MARK: - layout

    public override func layout() {
        super.layout()
        let pad = Theme.Sheet.padding
        let width = bounds.width
        let contentWidth = width - pad * 2

        let headingSize = fittedSize(headingField)
        headingField.frame = NSRect(
            x: pad, y: pad + (Theme.Sheet.buttonHeight - headingSize.height) / 2,
            width: min(headingSize.width, contentWidth), height: headingSize.height)

        let closeWidth = shellTextSize(closeButton.title, font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium)).width + Theme.Sheet.buttonPaddingX * 2
        closeButton.frame = NSRect(x: width - pad - closeWidth, y: pad, width: closeWidth, height: Theme.Sheet.buttonHeight)

        let tabsTop = pad + Theme.Sheet.buttonHeight + Theme.Sheet.gap
        var x = pad
        for view in UsageView.allCases {
            guard let button = tabButtons[view] else { continue }
            let textWidth = shellTextSize(view.title, font: Theme.Font.ui(Theme.Usage.tabSize)).width
            let tabWidth = textWidth + Theme.Usage.tabPaddingX * 2
            button.frame = NSRect(x: x, y: tabsTop, width: tabWidth, height: Theme.Usage.tabHeight)
            x = button.frame.maxX + Theme.Usage.tabGap
        }

        let pickers = visiblePickers()
        var pickerX = width - pad
        for popup in pickers.reversed() {
            let pickerWidth = popupWidth(popup)
            pickerX -= pickerWidth
            popup.frame = NSRect(x: pickerX, y: tabsTop + (Theme.Usage.tabHeight - Theme.Usage.tabHeight) / 2, width: pickerWidth, height: Theme.Usage.tabHeight)
            pickerX -= Theme.Sheet.buttonGap
        }

        let contentTop = tabsTop + Theme.Usage.tabHeight + Theme.Usage.rowBottom
        let noteHeight = current.cut ? Theme.Review.noteHeight : 0
        let contentBottom = bounds.height - pad - noteHeight
        let content = NSRect(x: pad, y: contentTop, width: contentWidth, height: max(0, contentBottom - contentTop))

        chartHost.frame = content
        gridView.frame = content
        tableScroll.frame = content

        let statusSize = fittedSize(statusField)
        statusField.frame = NSRect(
            x: (width - statusSize.width) / 2, y: content.midY - statusSize.height / 2,
            width: statusSize.width, height: statusSize.height)

        noteField.frame = NSRect(x: pad, y: bounds.height - pad - noteHeight, width: contentWidth, height: noteHeight)

        layoutTable()
    }

    private func layoutTable() {
        let size = tableScroll.contentSize
        let count = max(table.tableColumns.count, 1)
        let columnWidth = size.width / CGFloat(count)
        for column in table.tableColumns { column.width = columnWidth }
        let rows = max(tableKind == .none ? 0 : table.numberOfRows, 1)
        table.frame = NSRect(x: 0, y: 0, width: size.width, height: CGFloat(rows) * Theme.Usage.tableRowHeight)
    }

    private func visiblePickers() -> [NSPopUpButton] {
        [splitPopup, grainPopup, gridSourcePopup, rangePopup].filter { !$0.isHidden }
    }

    private func popupWidth(_ popup: NSPopUpButton) -> CGFloat {
        let text = (popup.menu?.items ?? []).map { shellTextSize($0.title, font: Theme.Font.ui(Theme.Usage.tabSize)).width }.max() ?? 0
        return text + UsageMetric.pickerExtra
    }
}

// MARK: - the table

extension UsageSheet: NSTableViewDataSource, NSTableViewDelegate {
    public func numberOfRows(in tableView: NSTableView) -> Int {
        switch tableKind {
        case .turns: turnRows.count
        case .tools: toolRows.count
        case .none: 0
        }
    }

    public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = NSTableRowView()
        if let id = rowID(row) {
            view.identifier = NSUserInterfaceItemIdentifier(UsageSheetID.row(id))
        }
        return view
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn, let index = tableView.tableColumns.firstIndex(of: column) else { return nil }
        let cell = NSTextField(labelWithString: "")
        cell.maximumNumberOfLines = 1
        cell.lineBreakMode = .byTruncatingTail
        let (text, mono, isDel) = cellValue(row: row, column: index)
        cell.stringValue = text
        cell.font = mono ? Theme.Font.mono(Theme.Usage.tableSize) : Theme.Font.ui(Theme.Usage.tableSize)
        cell.textColor = isDel ? Theme.Color.del : Theme.Color.body
        return cell
    }

    private func rowID(_ row: Int) -> String? {
        switch tableKind {
        case .turns:
            guard row >= 0, row < turnRows.count else { return nil }
            return turnRows[row].id
        case .tools:
            guard row >= 0, row < toolRows.count else { return nil }
            return toolRows[row].id
        case .none:
            return nil
        }
    }

    private func cellValue(row: Int, column: Int) -> (String, Bool, Bool) {
        switch tableKind {
        case .turns:
            guard row >= 0, row < turnRows.count else { return ("", false, false) }
            let value = turnRows[row]
            switch column {
            case 0: return (UsageSheetModel.timeText(tsMs: value.tsMs, utcOffsetMinutes: current.utcOffsetMinutes), false, false)
            case 1: return (current.names[value.chatID] ?? "Deleted chat", false, false)
            case 2: return (value.tokens, true, false)
            case 3: return (value.cost, true, false)
            case 4: return (value.duration, true, false)
            default:
                var parts = value.changes
                if value.shared { parts.append("shared") }
                return (parts.joined(separator: ", "), false, false)
            }
        case .tools:
            guard row >= 0, row < toolRows.count else { return ("", false, false) }
            let value = toolRows[row]
            switch column {
            case 0: return (value.tool, false, false)
            case 1: return (value.source, false, false)
            case 2: return ("\(value.calls)", true, false)
            case 3: return ("\(value.failures)", true, value.failures > 0)
            case 4: return (value.duration, true, false)
            default: return (value.output, true, false)
            }
        case .none:
            return ("", false, false)
        }
    }
}

// MARK: - the grid

/// A cell of the grid of hours: `raised` behind, `blue` at an opacity of its
/// value over the largest value, and its value as a tooltip.
@MainActor
private final class UsageGridCell: NSView {
    private let fill = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.raised.cgColor
        layer?.cornerRadius = Theme.Usage.gridCellRadius
        layer?.masksToBounds = true
        fill.wantsLayer = true
        fill.layer?.backgroundColor = Theme.Color.blue.cgColor
        fill.layer?.cornerRadius = Theme.Usage.gridCellRadius
        fill.layer?.masksToBounds = true
        addSubview(fill)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("UsageGridCell is made in code")
    }

    func setValue(_ value: Double, max maxValue: Double, tooltip: String) {
        toolTip = tooltip
        fill.alphaValue = maxValue > 0 ? CGFloat(min(1, max(0, value / maxValue))) : 0
    }

    override func layout() {
        super.layout()
        fill.frame = bounds
    }
}

/// The grid of the view "Hours": 7 rows of 24 cells with the weekday names
/// at the left and four hour labels above their columns.
@MainActor
private final class UsageGridView: NSView {
    private static let weekdays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    private static let hours = [0, 6, 12, 18]

    private let weekLabels: [NSTextField]
    private let hourLabels: [NSTextField]
    private var cells: [UsageGridCell] = []

    override init(frame frameRect: NSRect) {
        weekLabels = UsageGridView.weekdays.map { name in
            let field = NSTextField(labelWithString: name)
            field.font = Theme.Font.ui(Theme.Usage.axisSize)
            field.textColor = Theme.Color.mute
            field.maximumNumberOfLines = 1
            return field
        }
        hourLabels = UsageGridView.hours.map { hour in
            let field = NSTextField(labelWithString: "\(hour)")
            field.font = Theme.Font.ui(Theme.Usage.axisSize)
            field.textColor = Theme.Color.mute
            field.maximumNumberOfLines = 1
            return field
        }
        super.init(frame: frameRect)
        for label in weekLabels + hourLabels { addSubview(label) }
        for _ in 0..<(7 * 24) { cells.append(UsageGridCell(frame: .zero)) }
        for weekday in 0..<7 {
            for hour in 0..<24 {
                let cell = cells[weekday * 24 + hour]
                cell.identifier = NSUserInterfaceItemIdentifier(UsageSheetID.cell(weekday, hour))
                addSubview(cell)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("UsageGridView is made in code")
    }

    override var isFlipped: Bool { true }

    func configure(grid: UsageGrid, isTokens: Bool) {
        let maxValue = grid.max
        for weekday in 0..<7 {
            for hour in 0..<24 {
                let value = grid.cells[weekday][hour]
                let tooltip = isTokens ? UsageBoard.tokensText(UInt64(value)) : String(format: "%.1f%%", value)
                cells[weekday * 24 + hour].setValue(value, max: maxValue, tooltip: tooltip)
            }
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let gap = Theme.Usage.gridCellGap
        let leftWidth = weekLabels.map { fittedSize($0).width }.max() ?? 0
        let topHeight = hourLabels.map { fittedSize($0).height }.max() ?? 0
        let gridX = leftWidth + UsageMetric.gridLabelGap
        let gridY = topHeight + UsageMetric.gridLabelGap
        let gridWidth = max(0, bounds.width - gridX)
        let gridHeight = max(0, bounds.height - gridY)
        let cellWidth = (gridWidth - 23 * gap) / 24
        let cellHeight = (gridHeight - 6 * gap) / 7

        for (index, label) in weekLabels.enumerated() {
            let size = fittedSize(label)
            label.frame = NSRect(
                x: 0, y: gridY + CGFloat(index) * (cellHeight + gap) + (cellHeight - size.height) / 2,
                width: leftWidth, height: size.height)
        }
        for (index, label) in hourLabels.enumerated() {
            let size = fittedSize(label)
            let x = gridX + CGFloat(UsageGridView.hours[index]) * (cellWidth + gap)
            label.frame = NSRect(x: x, y: 0, width: max(size.width, cellWidth), height: size.height)
        }
        for weekday in 0..<7 {
            for hour in 0..<24 {
                cells[weekday * 24 + hour].frame = NSRect(
                    x: gridX + CGFloat(hour) * (cellWidth + gap),
                    y: gridY + CGFloat(weekday) * (cellHeight + gap),
                    width: max(0, cellWidth), height: max(0, cellHeight))
            }
        }
    }
}

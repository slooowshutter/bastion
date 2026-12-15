import AppKit
import Charts
import BastionKit
import SwiftUI

// Card A32b, then card A928. The ledger and the limit history: the five views
// of `UsageSheetModel` (Tokens, Limits, Hours, Turns, Tools), drawn from the
// numbers of `UsageBoard` (BastionKit, card A32a): this file only draws. It
// was the body of the usage sheet; card A928 made it a part of the Settings
// window's Usage page (`Settings/Pages/UsagePage.swift`), in the page's look:
// no title, no "Done" and no background of its own, its tabs drawn as the
// page's segmented control, its pickers as the page's menus, its text in the
// face and the colors of the theme in front. The two charts are Swift Charts.

/// The lengths and the fixed colors of the ledger, each with the web's value where the web has one
/// (`v11-palette.tsx`: `Segmented`, `Select`, `Bar`, and its colors `c.blue`, `c.green`, `c.match`).
enum UsageLedgerMetrics {
    /// The row of the tabs and the pickers: the page's segmented control and menus are 32 high.
    static let rowHeight: CGFloat = 32
    /// Under that row.
    static let rowBottom: CGFloat = 14
    /// Between two pickers.
    static let pickerGap: CGFloat = 8
    /// A picker: the page's menu (`h-8 rounded-[8px] pl-3 pr-2`, 13, its chevrons 14 in `soft`, white at 0.06).
    static let pickerLeading: CGFloat = 12
    static let pickerTrailing: CGFloat = 8
    static let pickerSpacing: CGFloat = 8
    static let pickerGlyph: CGFloat = 11
    /// The tabs: the page's segmented control (`rounded-[9px] p-[3px]`, items `h-[26px] rounded-[7px] px-3`, 12.5).
    static let tabsPadding: CGFloat = 3
    /// The text of an axis, of a legend and of the grid's labels, in `soft`.
    static let axisSize: CGFloat = 11
    /// A legend's mark, and the room around it.
    static let legendMark: CGFloat = 8
    static let legendSpacing: CGFloat = 14
    static let legendMarkGap: CGFloat = 6
    static let legendWidth: CGFloat = 120
    static let legendLineSpacing: CGFloat = 6
    static let legendTop: CGFloat = 8
    /// The side of a point of a line of the limits.
    static let pointSize: CGFloat = 8
    /// The grid of the hours: between the labels and the cells, between two cells, a cell's corner.
    static let gridLabelGap: CGFloat = 8
    static let gridCellGap: CGFloat = 3
    static let gridCellRadius: CGFloat = 3
    /// A cell with nothing, and a bar's track: white at this alpha (the web's `Bar`).
    static let trackAlpha = 0.08
    /// The tables: a row, its text, the numbers in the mono face, the head in `soft`.
    static let tableRowHeight: CGFloat = 30
    static let tableSize: CGFloat = 12.5
    static let tableHeadSize: CGFloat = 11.5
    static let tableHeadHeight: CGFloat = 26
    static let cellPadding: CGFloat = 8
    /// The status ("Loading…", "No usage in this span.", an error), and the note of a cut answer.
    static let statusSize: CGFloat = 13.5
    static let noteSize: CGFloat = 12.5
    static let noteHeight: CGFloat = 22

    /// The settings' blue (the web's `c.blue`): the bars, the largest cell, the first series.
    static let blue = SettingsMetrics.blue
    /// The web's `c.green`.
    static let green = SettingsMetrics.added
    /// The web's `c.match`, a light blue.
    static let lightBlue = RGB(red: 0x9d, green: 0xbd, blue: 0xff)
    static let amber = RGB(red: 0xe0, green: 0xa4, blue: 0x58)
    /// A failure, and the error of the host.
    static let red = SettingsMetrics.removed
    static let violet = RGB(red: 0xc8, green: 0x9b, blue: 0xe8)
}

/// A time in milliseconds since the epoch as a `Date`, for the axis of a chart.
private func usageDate(_ ms: UInt64) -> Date {
    Date(timeIntervalSince1970: Double(ms) / 1000)
}

/// The lines on the sheet's color: the owner's line, or the text at 9 percent, as one color.
private func lineColor(_ tokens: StyleTokens) -> NSColor {
    RGB.mix(tokens.line, tokens.sheet, tokens.lineAlpha).color()
}

/// A tab of the ledger: an item of the page's segmented control. The one in front has white at 0.11 behind it,
/// with a small shadow, and its title in `text`; the others have nothing behind and are in `soft`. A press
/// reports through `onPress` and changes nothing itself.
@MainActor
private final class UsageTab: NSButton {
    var onPress: (@MainActor () -> Void)?
    var tokens: StyleTokens { didSet { needsDisplay = true } }
    var selected = false { didSet { needsDisplay = true } }

    init(title: String, tokens: StyleTokens) {
        self.tokens = tokens
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    var font12: NSFont { tokens.font(SettingsMetrics.controlFont) }

    /// The width of the item: its title and `px-3`.
    var itemWidth: CGFloat {
        ceil(shellTextSize(title, font: font12).width) + 2 * SettingsMetrics.segmentItemPadding
    }

    override func draw(_ dirtyRect: NSRect) {
        if selected {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = SettingsMetrics.black.color(SettingsMetrics.segmentShadowAlpha)
            shadow.shadowOffset = NSSize(width: 0, height: -SettingsMetrics.shadowY)
            shadow.shadowBlurRadius = SettingsMetrics.knobShadowBlur
            shadow.set()
            SettingsMetrics.white.color(SettingsMetrics.segmentOnAlpha).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: SettingsMetrics.segmentItemRadius, yRadius: SettingsMetrics.segmentItemRadius).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        let attributes: [NSAttributedString.Key: Any] = [.font: font12, .foregroundColor: (selected ? tokens.text : tokens.soft).color()]
        let size = shellTextSize(title, font: font12)
        title.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2), withAttributes: attributes)
    }

    @objc private func fire() {
        onPress?()
    }
}

/// The five tabs as the page's segmented control: the text at the hover alpha behind, a ring in the line color.
@MainActor
private final class UsageTabs: NSView {
    let tabs: [(view: UsageView, tab: UsageTab)]
    var tokens: StyleTokens {
        didSet {
            for item in tabs { item.tab.tokens = tokens }
            needsDisplay = true
        }
    }

    init(tokens: StyleTokens) {
        self.tokens = tokens
        tabs = UsageView.allCases.map { ($0, UsageTab(title: $0.title, tokens: tokens)) }
        super.init(frame: .zero)
        for item in tabs {
            item.tab.identifier = NSUserInterfaceItemIdentifier(UsageSheetID.tab(item.view))
            addSubview(item.tab)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    var fittingWidth: CGFloat {
        tabs.reduce(2 * UsageLedgerMetrics.tabsPadding) { $0 + $1.tab.itemWidth }
    }

    func select(_ view: UsageView) {
        for item in tabs { item.tab.selected = item.view == view }
    }

    // Keep all labels visible before wrapping a segmented control.
    func frames(width: CGFloat) -> [NSRect] {
        let inset = UsageLedgerMetrics.tabsPadding
        let room = max(0, width - 2 * inset)
        let excess = max(0, fittingWidth - width)
        let trim = min(2 * (SettingsMetrics.segmentItemPadding - inset), ceil(excess / CGFloat(tabs.count)))
        var x = inset
        var y = inset
        return tabs.map { item in
            let length = min(room, item.tab.itemWidth - trim)
            if x > inset && x + length > width - inset {
                x = inset
                y += UsageLedgerMetrics.rowHeight
            }
            defer { x += length }
            return NSRect(x: x, y: y, width: length, height: SettingsMetrics.segmentHeight)
        }
    }

    override func layout() {
        super.layout()
        for (item, rect) in zip(tabs, frames(width: bounds.width)) {
            item.tab.frame = rect
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds, xRadius: SettingsMetrics.segmentRadius, yRadius: SettingsMetrics.segmentRadius)
        tokens.text.color(tokens.tintAlpha).setFill()
        shape.fill()
        let ring = NSBezierPath(
            roundedRect: bounds.insetBy(dx: SettingsMetrics.line / 2, dy: SettingsMetrics.line / 2), xRadius: SettingsMetrics.segmentRadius,
            yRadius: SettingsMetrics.segmentRadius)
        ring.lineWidth = SettingsMetrics.line
        tokens.lineColor.setStroke()
        ring.stroke()
    }
}

/// A picker of the ledger drawn as the page's menu: white at 0.06 behind, its choice at the left, the chevrons
/// at the right. The menu that opens is the system's, as the page's menus are.
@MainActor
private final class UsagePickerCell: NSPopUpButtonCell {
    var tokens = Theme.style

    var titleFont: NSFont { tokens.font(SettingsMetrics.menuFont) }

    /// The width of the picker for its longest choice.
    func width(of titles: [String]) -> CGFloat {
        let text = titles.map { ceil(shellTextSize($0, font: titleFont).width) }.max() ?? 0
        return text + UsageLedgerMetrics.pickerLeading + UsageLedgerMetrics.pickerSpacing + UsageLedgerMetrics.pickerGlyph
            + UsageLedgerMetrics.pickerTrailing
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        let shape = NSBezierPath(roundedRect: cellFrame, xRadius: SettingsMetrics.menuRadius, yRadius: SettingsMetrics.menuRadius)
        SettingsMetrics.white.color(SettingsMetrics.menuAlpha).setFill()
        shape.fill()
        let title = titleOfSelectedItem ?? ""
        let size = shellTextSize(title, font: titleFont)
        let room = cellFrame.width - UsageLedgerMetrics.pickerLeading - UsageLedgerMetrics.pickerSpacing - UsageLedgerMetrics.pickerGlyph
            - UsageLedgerMetrics.pickerTrailing
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        title.draw(
            with: NSRect(x: cellFrame.minX + UsageLedgerMetrics.pickerLeading, y: cellFrame.midY - size.height / 2, width: max(0, room), height: size.height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: [.font: titleFont, .foregroundColor: tokens.text.color(), .paragraphStyle: style])
        let configuration = NSImage.SymbolConfiguration(pointSize: UsageLedgerMetrics.pickerGlyph, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [tokens.soft.color()]))
        if let glyph = NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
            let rect = NSRect(
                x: cellFrame.maxX - UsageLedgerMetrics.pickerTrailing - glyph.size.width, y: cellFrame.midY - glyph.size.height / 2,
                width: glyph.size.width, height: glyph.size.height)
            glyph.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}

/// The ledger: the row of the five tabs (at the left) and the pickers of the view in front (at the right, the
/// range last), then the view's content, then a note when the host cut its answer.
///
/// The view is "dumb": a click and a choice of a menu send an action through `onAction` and change nothing.
/// Every button is an `NSControl`. It lays out and draws with no window on the screen (a chart of Swift
/// Charts in an `NSHostingView` does too). It has no background: the page's color shows through.
///
/// - **The tabs** (`UsageSheetID.tab(view)`), one for each `UsageView`, in order: the tab of `model.view` is in
///   front. A click sends `.selectView`.
/// - **The pickers**: `.tokens` has the split (`UsageSheetID.split`), the grain (`UsageSheetID.grain`) and the
///   range; `.hours` the grid source (`UsageSheetID.gridSource`) and the range; the others the range
///   (`UsageSheetID.range`). A picker is an `NSPopUpButton` with one item for each choice, in order: its title
///   is the `title` of the choice (for a grid source: `title(ofGridSource:)`), its `representedObject` the
///   raw value of the choice, and the item of the model is the selected one. Each item has its own `target`
///   and `action`, so `menu.performActionForItem(at:)` picks it as a click does. A pick sends the action of its
///   picker; the picker then shows the model's choice again. A picker that the view does not have is hidden.
/// - **The content**: exactly one of these shows.
///   - **The status** (`UsageSheetID.status`), in the middle: `model.error` in `red` when it is not empty;
///     else "Loading…" in `soft` while `isLoading` and there is nothing to draw; else "No usage in this
///     span." in `soft` when there is nothing to draw. "Nothing to draw": for `.limits`, no line; for `.hours`,
///     a grid whose `max` is 0; for the others, no bar and no row.
///   - `.tokens`: **a chart** (`UsageSheetID.chart`): one stacked bar for each `x` of
///     `UsageBoard.bars(rows:split:names:)`, a piece for each bar value, colored by its series: the split
///     `.bucket` in `bucketColors`, in the order of `UsageBoard.bucketNames` (a series with no bar keeps its
///     color); any other split in `seriesColors` in turn, in the order of their first bar. The legend is under it.
///   - `.limits`: **a chart** with the same identifier: one line for each line of `UsageBoard.limitLines`, over
///     the time from `fromMs` to `toMs`, from 0 to 100 percent, in `seriesColors` in turn, named by
///     `UsageBoard.limitName(of:among:kindNames:)` in the legend (card A42); a dashed vertical line in the
///     color of its line at each of its `resets`. A line never crosses a reset (`limitSegments`).
///   - `.hours`: **the grid** (`UsageSheetID.grid`): 7 rows (Monday at the top) of 24 cells, "Mon" to "Sun" at
///     the left and the hours 0, 6, 12, 18 above their columns. A cell (`UsageSheetID.cell(weekday, hour)`)
///     is the track (white at 0.08) with `blue` over it at an opacity of its value over the grid's `max`; its
///     tooltip is its value: for tokens `UsageBoard.tokensText`, for a limit the rise with one digit and "%".
///     The grid is `UsageBoard.tokenGrid(rows:)` for "tokens", else `UsageBoard.riseGrid` of the source.
///   - `.turns`: **a table** (`UsageSheetID.table`) of `UsageBoard.turnRows(rows:points:)`, the newest first,
///     with the columns "When" (`timeText`), "Chat" (the name that `names` has for `chatID`, else "Deleted
///     chat"), "Tokens", "Cost", "Time" and "Limits" (`changes` joined with ", ", and "shared" last when the
///     row is `shared`). A row's view is `UsageSheetID.row(id)`. A click on a row sends `.openChat(chatID)`.
///   - `.tools`: **a table** of `UsageBoard.toolRows(rows:)`: "Tool", "Source", "Calls", "Failed" (in `red`
///     above 0), "Time" and "Output".
/// - **The note** (`UsageSheetID.note`), only when `cut`: "The host cut the answer: not everything is here.",
///   in `amber`.
@MainActor
public final class UsageLedger: NSView {
    /// The ledger of the page, as the page lays it out: the room of the content holds a chart of a week.
    public static let height: CGFloat = 400

    /// What the view shows. A new value never sends an action.
    public var model: UsageSheetModel {
        get { current }
        set {
            current = newValue
            refresh()
        }
    }

    /// The theme in front: the page gives its own.
    var tokens: StyleTokens {
        didSet {
            guard tokens != oldValue else { return }
            applyTokens()
            refresh()
        }
    }

    public var onAction: (@MainActor (UsageSheetAction) -> Void)?

    private var current = UsageSheetModel()

    private let tabs: UsageTabs
    private let splitPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let grainPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let rangePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let gridSourcePopup = NSPopUpButton(frame: .zero, pullsDown: false)

    private let chartHost: NSHostingView<AnyView>
    private let gridView: UsageGridView
    private let table = NSTableView()
    private let tableScroll = NSScrollView()
    private let tableHead = UsageTableHead()
    private let statusField = NSTextField(labelWithString: "")
    private let noteField = NSTextField(wrappingLabelWithString: "The host cut the answer: not everything is here.")

    private enum TableKind { case none, turns, tools }
    private var tableKind: TableKind = .none
    private var turnRows: [UsageTurnRow] = []
    private var toolRows: [UsageToolRow] = []

    public convenience init(model: UsageSheetModel) {
        self.init(model: model, tokens: Theme.style)
    }

    init(model: UsageSheetModel, tokens: StyleTokens) {
        current = model
        self.tokens = tokens
        tabs = UsageTabs(tokens: tokens)
        gridView = UsageGridView(tokens: tokens)
        chartHost = NSHostingView(rootView: AnyView(EmptyView()))
        super.init(frame: NSRect(x: 0, y: 0, width: SettingsMetrics.pageWidth - 2 * SettingsMetrics.pageInset, height: Self.height))
        build()
        applyTokens()
        refresh()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { nil }

    public override var isFlipped: Bool { true }

    /// What a click on the row at this place of the table does. In the view "Turns": `.openChat` with the chat
    /// ID of that row. In any other view, and for a place outside the rows: nothing. The action of the table
    /// calls it with its `clickedRow`.
    public func activateRow(_ index: Int) {
        guard current.view == .turns else { return }
        let rows = UsageBoard.turnRows(rows: current.rows, points: current.points)
        guard index >= 0, index < rows.count else { return }
        onAction?(.openChat(rows[index].chatID))
    }

    // MARK: - building

    private func build() {
        for item in tabs.tabs {
            let view = item.view
            item.tab.onPress = { [weak self] in self?.onAction?(.selectView(view)) }
        }
        addSubview(tabs)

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
        table.rowHeight = UsageLedgerMetrics.tableRowHeight
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.backgroundColor = .clear
        table.focusRingType = .none
        table.allowsColumnReordering = false
        table.allowsColumnResizing = false
        table.allowsMultipleSelection = false
        // The head is a view of its own above the scroll view: a table's header view leaves the page out of a
        // picture of it (`Snapshotter`), and it would scroll with the rows' clip view anyway.
        table.headerView = nil
        tableHead.table = table
        addSubview(tableHead)
        table.identifier = NSUserInterfaceItemIdentifier(UsageSheetID.table)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(tableClicked)
        tableScroll.documentView = table
        addSubview(tableScroll)

        statusField.identifier = NSUserInterfaceItemIdentifier(UsageSheetID.status)
        statusField.alignment = .center
        statusField.maximumNumberOfLines = 1
        addSubview(statusField)

        noteField.identifier = NSUserInterfaceItemIdentifier(UsageSheetID.note)
        addSubview(noteField)

        for popup in [splitPopup, grainPopup, rangePopup, gridSourcePopup] {
            addSubview(popup)
        }
    }

    private func configure(_ popup: NSPopUpButton, id: String, selector: Selector) {
        let cell = UsagePickerCell(textCell: "", pullsDown: false)
        cell.arrowPosition = .noArrow
        popup.cell = cell
        popup.identifier = NSUserInterfaceItemIdentifier(id)
        popup.appearance = NSAppearance(named: .darkAqua)
        popup.isBordered = false
        popup.focusRingType = .none
        popup.target = self
        popup.action = selector
    }

    /// The colors and the faces of the theme in front.
    private func applyTokens() {
        tabs.tokens = tokens
        gridView.tokens = tokens
        for popup in [splitPopup, grainPopup, rangePopup, gridSourcePopup] {
            (popup.cell as? UsagePickerCell)?.tokens = tokens
            popup.font = tokens.font(SettingsMetrics.menuFont)
            popup.needsDisplay = true
        }
        tableHead.tokens = tokens
        statusField.font = tokens.font(UsageLedgerMetrics.statusSize)
        noteField.font = tokens.font(UsageLedgerMetrics.noteSize)
        noteField.textColor = UsageLedgerMetrics.amber.color()
        table.reloadData()
    }

    // MARK: - drawing from the model

    private func refresh() {
        tabs.select(current.view)
        refreshPickers()
        refreshContent()
        needsLayout = true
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

    /// Which of the five views shows, and whether the status takes its place.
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

        let status = !current.error.isEmpty || !hasContent
        statusField.isHidden = !status
        if status {
            if !current.error.isEmpty {
                statusField.stringValue = current.error
                statusField.textColor = UsageLedgerMetrics.red.color()
            } else if current.isLoading {
                statusField.stringValue = "Loading…"
                statusField.textColor = tokens.soft.color()
            } else {
                statusField.stringValue = "No usage in this span."
                statusField.textColor = tokens.soft.color()
            }
        }

        let charts = !status && (current.view == .tokens || current.view == .limits)
        let grid = !status && current.view == .hours
        let table = !status && (current.view == .turns || current.view == .tools)

        chartHost.isHidden = !charts
        gridView.isHidden = !grid
        tableScroll.isHidden = !table
        tableHead.isHidden = !table

        if charts {
            chartHost.rootView = current.view == .tokens ? tokenChart() : limitChart()
        }
        if grid {
            gridView.configure(grid: currentGrid(), isTokens: current.gridSource == "tokens")
        }
        setTable(shown: table)

        noteField.isHidden = !current.cut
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

    /// The columns of a table: its title, its share of the width, and whether it holds numbers (right aligned).
    private typealias Column = (title: String, share: CGFloat, numbers: Bool)

    private static let turnColumns: [Column] = [
        ("When", 0.19, false), ("Chat", 0.26, false), ("Tokens", 0.09, true), ("Cost", 0.09, true), ("Time", 0.11, true), ("Limits", 0.26, false),
    ]
    private static let toolColumns: [Column] = [
        ("Tool", 0.26, false), ("Source", 0.22, false), ("Calls", 0.12, true), ("Failed", 0.12, true), ("Time", 0.12, true), ("Output", 0.16, true),
    ]

    private var columns: [Column] {
        switch tableKind {
        case .turns: Self.turnColumns
        case .tools: Self.toolColumns
        case .none: []
        }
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
        case .tools:
            tableKind = .tools
            toolRows = UsageBoard.toolRows(rows: current.rows)
        default:
            tableKind = .none
        }
        configureTable(columns)
        table.reloadData()
    }

    private func configureTable(_ columns: [Column]) {
        guard table.tableColumns.map(\.title) != columns.map(\.title) else { return }
        for column in table.tableColumns { table.removeTableColumn(column) }
        for (index, value) in columns.enumerated() {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("usage.column.\(index)"))
            column.title = value.title
            column.resizingMask = []
            column.headerCell.alignment = value.numbers ? .right : .left
            table.addTableColumn(column)
        }
    }

    // MARK: - the two charts

    /// The name of a line of the limits in its legend.
    static func limitName(account: String, window: String) -> String {
        "\(account) · \(UsageBoard.windowTitle(window))"
    }

    /// The colors of the five token buckets, in the order of `UsageBoard.bucketNames`: input in the settings'
    /// blue, cache read in the light blue beside it, cache write in amber, output in green, reasoning in violet.
    /// No two are alike, so cache read and cache write are told apart.
    static let bucketColors: [NSColor] = [
        UsageLedgerMetrics.blue, UsageLedgerMetrics.lightBlue, UsageLedgerMetrics.amber, UsageLedgerMetrics.green, UsageLedgerMetrics.violet,
    ].map { $0.color() }

    /// The colors of series that are not buckets (accounts, models, limit windows), used in turn.
    static let seriesColors: [NSColor] = [
        UsageLedgerMetrics.blue, UsageLedgerMetrics.green, UsageLedgerMetrics.amber, UsageLedgerMetrics.red, UsageLedgerMetrics.lightBlue,
        UsageLedgerMetrics.violet,
    ].map { $0.color() }

    /// The dots of a line, cut into runs of straight segments at the reset marks of its window. A run holds
    /// consecutive dots, and no run crosses a reset: the segment before a reset ends at the last dot before it,
    /// and the line starts again at the first dot at or after it. Joining across a reset would draw a fall that
    /// did not happen in that shape.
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

    private static func seriesColor(_ index: Int) -> Color {
        Color(nsColor: Self.seriesColors[index % Self.seriesColors.count])
    }

    private func tokenChart() -> AnyView {
        let bars = UsageBoard.bars(rows: current.rows, split: current.split, names: current.names)
        var order: [String] = []
        for bar in bars where !order.contains(bar.series) { order.append(bar.series) }
        let domain: [String]
        let colors: [Color]
        if current.split == .bucket {
            domain = UsageBoard.bucketNames
            colors = Self.bucketColors.map { Color(nsColor: $0) }
        } else {
            domain = order
            colors = order.indices.map(UsageLedger.seriesColor)
        }
        let tokens = self.tokens
        return AnyView(
            Chart {
                ForEach(Array(bars.enumerated()), id: \.offset) { pair in
                    BarMark(
                        x: .value("Time", pair.element.x),
                        y: .value("Tokens", Double(pair.element.value)),
                        stacking: .standard
                    )
                    .foregroundStyle(by: .value("Series", pair.element.series))
                    .cornerRadius(2)
                }
            }
            .chartForegroundStyleScale(domain: domain, range: colors)
            .chartLegend(position: .bottom, alignment: .leading) { UsageLegend(names: domain, colors: colors, tokens: tokens) }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 8)) { value in
                    AxisValueLabel {
                        if let key = value.as(String.self) { UsageLedger.axisText(UsageLedger.timeLabel(key), tokens) }
                    }
                }
            }
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine().foregroundStyle(Color(nsColor: lineColor(tokens)))
                    AxisValueLabel {
                        if let count = value.as(Double.self) { UsageLedger.axisText(UsageBoard.tokensText(UInt64(max(0, count))), tokens) }
                    }
                }
            }
        )
    }

    /// The text of an axis: 11 in `soft`.
    private static func axisText(_ text: String, _ tokens: StyleTokens) -> some View {
        Text(text).font(tokens.ui(UsageLedgerMetrics.axisSize)).foregroundStyle(Color(tokens.soft))
    }

    /// A place on the time axis of "Tokens" as people read it: "12 Nov" for a day ("2026-11-12"), "14:00" for an
    /// hour ("2026-11-12 14"). Anything else stays as it is.
    static func timeLabel(_ key: String) -> String {
        let parts = key.split(separator: " ")
        if parts.count == 2, let hour = Int(parts[1]) { return String(format: "%02d:00", hour) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: key) else { return key }
        formatter.dateFormat = "d MMM"
        return formatter.string(from: date)
    }

    /// A time of the limits' axis, in the model's time zone: its day as the turns' "When" writes it ("17 Nov"),
    /// or its hour ("3 PM") over a span of a day.
    static func dayLabel(_ date: Date, offset: Int, hours: Bool) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: offset * 60)
        formatter.dateFormat = hours ? "h a" : "d MMM"
        return formatter.string(from: date)
    }

    private func limitChart() -> AnyView {
        let lines = UsageBoard.limitLines(points: current.points, fromMs: current.fromMs, toMs: current.toMs)
        // Card A42: two kinds that share an account name are two lines.
        let names = Dictionary(
            lines.map { ($0.id, UsageBoard.limitName(of: $0, among: lines, kindNames: current.kindNames)) }, uniquingKeysWith: { first, _ in first })
        let domain = lines.map { names[$0.id] ?? $0.id }
        let colors = lines.indices.map(UsageLedger.seriesColor)
        let from = usageDate(current.fromMs)
        let to = usageDate(current.toMs)
        let tokens = self.tokens
        let offset = current.utcOffsetMinutes
        let oneDay = current.toMs - min(current.fromMs, current.toMs) <= UsageRange.day.milliseconds
        return AnyView(
            Chart {
                ForEach(lines) { line in
                    let name = names[line.id] ?? line.id
                    ForEach(Array(UsageLedger.limitSegments(line).enumerated()), id: \.offset) { segment in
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
                        .symbolSize(UsageLedgerMetrics.pointSize)
                    }
                }
                ForEach(Array(lines.enumerated()), id: \.offset) { pair in
                    ForEach(Array(pair.element.resets.enumerated()), id: \.offset) { reset in
                        RuleMark(x: .value("Time", usageDate(reset.element)))
                            .foregroundStyle(UsageLedger.seriesColor(pair.offset))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                }
            }
            .chartForegroundStyleScale(domain: domain, range: colors)
            .chartXScale(domain: from...to)
            .chartYScale(domain: 0...100)
            .chartLegend(position: .bottom, alignment: .leading) { UsageLegend(names: domain, colors: colors, tokens: tokens) }
            .chartXAxis {
                AxisMarks { value in
                    AxisValueLabel {
                        if let date = value.as(Date.self) { UsageLedger.axisText(UsageLedger.dayLabel(date, offset: offset, hours: oneDay), tokens) }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(values: [0, 25, 50, 75, 100]) { value in
                    AxisGridLine().foregroundStyle(Color(nsColor: lineColor(tokens)))
                    AxisValueLabel {
                        if let percent = value.as(Int.self) { UsageLedger.axisText("\(percent)%", tokens) }
                    }
                }
            }
        )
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

    /// Puts the shown choice of a picker back to the one of the model: a pick sends an action and changes
    /// nothing that shows.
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
        let width = bounds.width
        let row = UsageLedgerMetrics.rowHeight
        let gap = UsageLedgerMetrics.pickerGap
        let tabWidth = min(tabs.fittingWidth, width)
        let tabHeight = (tabs.frames(width: tabWidth).last?.maxY ?? 0) + UsageLedgerMetrics.tabsPadding
        tabs.frame = NSRect(x: 0, y: 0, width: tabWidth, height: tabHeight)

        let pickers = visiblePickers().map { popup in
            let wanted = (popup.cell as? UsagePickerCell)?.width(of: popup.itemTitles) ?? 0
            return (popup, min(wanted, width))
        }
        let needed = pickers.reduce(CGFloat.zero) { $0 + gap + $1.1 }
        let fits = tabWidth + needed <= width
        var x = fits ? width - needed + gap : 0
        var y = fits ? 0 : tabs.frame.maxY + gap
        for (popup, length) in pickers {
            if x > 0 && x + length > width {
                x = 0
                y += row + gap
            }
            popup.frame = NSRect(x: x, y: y, width: length, height: row)
            x += length + gap
        }

        let contentTop = y + row + UsageLedgerMetrics.rowBottom
        let lines = noteField.cell?.cellSize(forBounds: bounds).height ?? fittedSize(noteField).height
        let noteHeight = current.cut ? max(UsageLedgerMetrics.noteHeight, ceil(lines)) : 0
        let content = NSRect(x: 0, y: contentTop, width: width, height: max(0, bounds.height - noteHeight - contentTop))

        chartHost.frame = content
        gridView.frame = content
        let head = UsageLedgerMetrics.tableHeadHeight
        tableHead.frame = NSRect(x: content.minX, y: content.minY, width: content.width, height: head)
        tableScroll.frame = NSRect(x: content.minX, y: content.minY + head, width: content.width, height: max(0, content.height - head))

        let statusSize = fittedSize(statusField)
        let statusWidth = min(statusSize.width, width)
        statusField.frame = NSRect(
            x: (width - statusWidth) / 2, y: content.midY - statusSize.height / 2, width: statusWidth, height: statusSize.height)

        noteField.frame = NSRect(x: 0, y: bounds.height - (noteHeight + ceil(lines)) / 2, width: width, height: ceil(lines))

        layoutTable()
    }

    private func layoutTable() {
        let size = tableScroll.contentSize
        for (column, value) in zip(table.tableColumns, columns) { column.width = floor(size.width * value.share) }
        let rows = max(tableKind == .none ? 0 : table.numberOfRows, 1)
        table.frame = NSRect(x: 0, y: 0, width: size.width, height: CGFloat(rows) * UsageLedgerMetrics.tableRowHeight)
        tableHead.needsDisplay = true
    }

    private func visiblePickers() -> [NSPopUpButton] {
        [splitPopup, grainPopup, gridSourcePopup, rangePopup].filter { !$0.isHidden }
    }
}

/// The legend under a chart: a round mark in each series' color and its name, in `soft`.
private struct UsageLegend: View {
    let names: [String]
    let colors: [Color]
    let tokens: StyleTokens

    var body: some View {
        // As many names on a line as fit, the others on the next lines.
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: UsageLedgerMetrics.legendWidth), spacing: UsageLedgerMetrics.legendSpacing, alignment: .leading)],
            alignment: .leading, spacing: UsageLedgerMetrics.legendLineSpacing
        ) {
            ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                HStack(spacing: UsageLedgerMetrics.legendMarkGap) {
                    Circle().fill(colors[index % max(1, colors.count)]).frame(width: UsageLedgerMetrics.legendMark, height: UsageLedgerMetrics.legendMark)
                    Text(name).font(tokens.ui(UsageLedgerMetrics.axisSize)).foregroundStyle(Color(tokens.soft)).lineLimit(1)
                }
            }
        }
        .padding(.top, UsageLedgerMetrics.legendTop)
    }
}

// MARK: - the table

extension UsageLedger {
    /// `font` with digits of one width, so the numbers of a column line up (the page's `tabular-nums`).
    static func digits(_ font: NSFont) -> NSFont {
        let feature: [NSFontDescriptor.FeatureKey: Int] = [.typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector]
        return NSFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: [feature]]), size: font.pointSize) ?? font
    }
}

/// A row of a table, with the line under it: lines only under rows, none in the room below them.
@MainActor
private final class UsageTableRow: NSTableRowView {
    var line = NSColor.clear

    override func drawBackground(in dirtyRect: NSRect) {
        line.setFill()
        NSRect(x: 0, y: bounds.height - SettingsMetrics.line, width: bounds.width, height: SettingsMetrics.line).fill()
    }
}

/// The head of a table: each column's title in `soft`, over its column, with the line under it.
@MainActor
private final class UsageTableHead: NSView {
    var tokens = Theme.style { didSet { needsDisplay = true } }
    weak var table: NSTableView?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let table else { return }
        let font = tokens.font(UsageLedgerMetrics.tableHeadSize, .medium)
        for (index, column) in table.tableColumns.enumerated() {
            let columnRect = table.rect(ofColumn: index)
            // A label's text sits 2 in from its frame: the titles take the same place as the cells' text.
            let rect = NSRect(x: columnRect.minX, y: 0, width: columnRect.width, height: bounds.height).insetBy(dx: UsageLedgerMetrics.cellPadding + 2, dy: 0)
            let size = shellTextSize(column.title, font: font)
            let x = column.headerCell.alignment == .right ? rect.maxX - size.width : rect.minX
            column.title.draw(
                at: NSPoint(x: x, y: (bounds.height - size.height) / 2), withAttributes: [.font: font, .foregroundColor: tokens.soft.color()])
        }
        lineColor(tokens).setFill()
        NSRect(x: 0, y: bounds.height - SettingsMetrics.line, width: bounds.width, height: SettingsMetrics.line).fill()
    }
}

/// A cell of a table: its text, one line, in the middle of the row's height.
@MainActor
private final class UsageTableCell: NSView {
    let field = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        field.maximumNumberOfLines = 1
        field.lineBreakMode = .byTruncatingTail
        addSubview(field)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let height = fittedSize(field).height
        field.frame = NSRect(
            x: UsageLedgerMetrics.cellPadding, y: (bounds.height - height) / 2, width: max(0, bounds.width - 2 * UsageLedgerMetrics.cellPadding),
            height: height)
    }
}

extension UsageLedger: NSTableViewDataSource, NSTableViewDelegate {
    public func numberOfRows(in tableView: NSTableView) -> Int {
        switch tableKind {
        case .turns: turnRows.count
        case .tools: toolRows.count
        case .none: 0
        }
    }

    public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = UsageTableRow()
        view.line = lineColor(tokens)
        if let id = rowID(row) {
            view.identifier = NSUserInterfaceItemIdentifier(UsageSheetID.row(id))
        }
        return view
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn, let index = tableView.tableColumns.firstIndex(of: column) else { return nil }
        let cell = UsageTableCell()
        let (text, mono, isFailed) = cellValue(row: row, column: index)
        cell.field.stringValue = text
        cell.field.alignment = index < columns.count && columns[index].numbers ? .right : .left
        let font = tokens.font(UsageLedgerMetrics.tableSize)
        cell.field.font = mono ? UsageLedger.digits(font) : font
        cell.field.textColor = isFailed ? UsageLedgerMetrics.red.color() : tokens.text.color()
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

/// A cell of the grid of hours: the track behind, `blue` at an opacity of its value over the largest value,
/// and its value as a tooltip.
@MainActor
private final class UsageGridCell: NSView {
    private let fill = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = SettingsMetrics.white.color(UsageLedgerMetrics.trackAlpha).cgColor
        layer?.cornerRadius = UsageLedgerMetrics.gridCellRadius
        layer?.masksToBounds = true
        fill.wantsLayer = true
        fill.layer?.backgroundColor = UsageLedgerMetrics.blue.color().cgColor
        fill.layer?.cornerRadius = UsageLedgerMetrics.gridCellRadius
        fill.layer?.masksToBounds = true
        addSubview(fill)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func setValue(_ value: Double, max maxValue: Double, tooltip: String) {
        toolTip = tooltip
        fill.alphaValue = maxValue > 0 ? CGFloat(min(1, max(0, value / maxValue))) : 0
    }

    override func layout() {
        super.layout()
        fill.frame = bounds
    }
}

/// The grid of the view "Hours": 7 rows of 24 cells with the weekday names at the left and four hour labels
/// above their columns.
@MainActor
private final class UsageGridView: NSView {
    private static let weekdays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    private static let hours = [0, 6, 12, 18]

    private let weekLabels: [NSTextField]
    private let hourLabels: [NSTextField]
    private var cells: [UsageGridCell] = []

    var tokens: StyleTokens {
        didSet {
            for label in weekLabels + hourLabels {
                label.font = tokens.font(UsageLedgerMetrics.axisSize)
                label.textColor = tokens.soft.color()
            }
            needsLayout = true
        }
    }

    init(tokens: StyleTokens) {
        self.tokens = tokens
        weekLabels = UsageGridView.weekdays.map { NSTextField(labelWithString: $0) }
        hourLabels = UsageGridView.hours.map { NSTextField(labelWithString: "\($0)") }
        super.init(frame: .zero)
        for label in weekLabels + hourLabels {
            label.maximumNumberOfLines = 1
            label.font = tokens.font(UsageLedgerMetrics.axisSize)
            label.textColor = tokens.soft.color()
            addSubview(label)
        }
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
    required init?(coder: NSCoder) { nil }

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
        let gap = UsageLedgerMetrics.gridCellGap
        let leftWidth = weekLabels.map { fittedSize($0).width }.max() ?? 0
        let topHeight = hourLabels.map { fittedSize($0).height }.max() ?? 0
        let gridX = leftWidth + UsageLedgerMetrics.gridLabelGap
        let gridY = topHeight + UsageLedgerMetrics.gridLabelGap
        let gridWidth = max(0, bounds.width - gridX)
        let gridHeight = max(0, bounds.height - gridY)
        let cellWidth = (gridWidth - 23 * gap) / 24
        let cellHeight = (gridHeight - 6 * gap) / 7

        for (index, label) in weekLabels.enumerated() {
            let size = fittedSize(label)
            label.frame = NSRect(
                x: 0, y: gridY + CGFloat(index) * (cellHeight + gap) + (cellHeight - size.height) / 2, width: leftWidth, height: size.height)
        }
        for (index, label) in hourLabels.enumerated() {
            let size = fittedSize(label)
            let x = gridX + CGFloat(UsageGridView.hours[index]) * (cellWidth + gap)
            label.frame = NSRect(x: x, y: 0, width: max(size.width, cellWidth), height: size.height)
        }
        for weekday in 0..<7 {
            for hour in 0..<24 {
                cells[weekday * 24 + hour].frame = NSRect(
                    x: gridX + CGFloat(hour) * (cellWidth + gap), y: gridY + CGFloat(weekday) * (cellHeight + gap), width: max(0, cellWidth),
                    height: max(0, cellHeight))
            }
        }
    }
}

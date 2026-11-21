import AppKit
import PitwallKit

// Card A30a. The sheet that archives a workspace: what the archive stops,
// the entries that it would not keep by itself, and one choice for each.
// The choices and their rules are `ArchivePlan` (PitwallKit). Every size,
// font and color is in `Theme.Sheet` and `Theme.Color`. CONTRACTS-6.md
// 7.3 and 7.4.

/// What the archive sheet shows. Its owner (card A35) makes it from
/// `preview_archive`.
public struct ArchiveSheetModel: Equatable, Sendable {
    public var workspaceName = ""
    /// The lost entries with their choices. `nil`: the preview is not
    /// there yet.
    public var plan: ArchivePlan?
    /// The titles of the chats with a turn that runs.
    public var runningChats: [String] = []
    /// The titles of the terminals that are alive.
    public var liveTerminals: [String] = []
    /// `archive_workspace` is on its way.
    public var isArchiving = false
    /// Why the host refused. Empty: it did not.
    public var error = ""
    /// Card A945c. Not `nil`: the workspace began to move, or moved, after
    /// the sheet opened, and its host takes no archive (CONTRACTS-8.md
    /// 7.12). "Archive" is off, with this reason as its tooltip.
    public var offReason: String?

    public init() {}

    /// What the archive stops, for the line of the sheet. Empty when it
    /// stops nothing. The parts that count 0 are left out; with both they
    /// are joined with " and ":
    /// - "1 chat that runs (<title>)", "<n> chats that run (<titles>)";
    /// - "1 terminal (<title>)", "<n> terminals (<titles>)".
    ///
    /// The titles are joined with ", "; an empty title of a chat reads
    /// "New chat". The whole line: "This stops <parts>."
    public var stopsText: String {
        var parts: [String] = []
        if !runningChats.isEmpty {
            let titles = runningChats.map { $0.isEmpty ? "New chat" : $0 }.joined(separator: ", ")
            parts.append(runningChats.count == 1 ? "1 chat that runs (\(titles))" : "\(runningChats.count) chats that run (\(titles))")
        }
        if !liveTerminals.isEmpty {
            let titles = liveTerminals.joined(separator: ", ")
            parts.append(liveTerminals.count == 1 ? "1 terminal (\(titles))" : "\(liveTerminals.count) terminals (\(titles))")
        }
        guard !parts.isEmpty else { return "" }
        return "This stops \(parts.joined(separator: " and "))."
    }
}

/// What the owner did in the archive sheet.
public enum ArchiveSheetAction: Equatable, Sendable {
    /// A choice of the menu of an entry: its path and the choice. The
    /// owner of the view calls `ArchivePlan.choose` and gives a new model.
    case choose(path: String, choice: LostChoice)
    /// "Archive": `plan.choices`, for `archive_workspace`.
    case archive([ChosenEntry])
    case cancel
}

public enum ArchiveSheetID {
    public static let heading = "archive.heading"
    /// What an archive does.
    public static let text = "archive.text"
    /// What it stops (`stopsText`).
    public static let stops = "archive.stops"
    /// "Looking at the files…", while there is no plan.
    public static let loading = "archive.loading"
    /// The head line of the list.
    public static let listHeading = "archive.listHeading"
    /// The row of an entry, its two labels and its menu, by the path.
    public static func row(_ path: String) -> String { "archive.row.\(path)" }
    public static func name(_ path: String) -> String { "archive.name.\(path)" }
    public static func detail(_ path: String) -> String { "archive.detail.\(path)" }
    public static func choice(_ path: String) -> String { "archive.choice.\(path)" }
    public static let summary = "archive.summary"
    /// The warning about processes that still write.
    public static let warning = "archive.warning"
    public static let problem = "archive.problem"
    public static let archive = "archive.archive"
    public static let cancel = "archive.cancel"
}

/// The archive sheet: a view of `ArchiveSheet.size`, on `surface`.
///
/// The view is "dumb": a click and a choice of a menu send an action
/// through `onAction` and change nothing; the choices are in the model.
/// Every button is an `NSControl`. The view lays out with no window on
/// the screen. A label of one line is as wide as its `fittingSize`, or it
/// cuts its text with "…".
///
/// **The layout**, with `Theme.Sheet.padding` around, from the top:
/// 1. The heading (`ArchiveSheetID.heading`): "Archive <workspaceName>?",
///    as the title of a sheet (`titleSize`, semibold, `text`, a line of
///    `titleHeight`, cut in its middle). Then `titleBottom`.
/// 2. The text (`ArchiveSheetID.text`): `ArchiveSheet.explanation`, in
///    `Theme.Font.ui(textSize)`, `body`, the line height `textLineHeight`,
///    on as many lines as it needs.
/// 3. When `stopsText` is not empty: `gap`, and that line
///    (`ArchiveSheetID.stops`) in the same font, `amber`, on as many
///    lines as it needs.
/// 4. `gap`, then, with a plan that has entries, the head line of the list
///    (`ArchiveSheetID.listHeading`): "The checkpoint does not keep these.
///    Choose for each:", in `Theme.Font.ui(textSize, .semibold)`, `text`,
///    a line of `labelHeight`; `labelGap`; and the list.
/// 5. **The list** takes the height that is left: a scroll view (a
///    vertical scroller of the overlay style) on `raised` with corners of
///    `fieldRadius`, with one row for each entry of `plan.entries`, in
///    order, `tallRowHeight` high, and a line of 1 in `line` between two
///    rows. A row (`ArchiveSheetID.row(path)`) has `fieldPaddingX` at each
///    side. At the left, two lines, `rowLineGap` apart, centered together
///    in the height: the name (`ArchiveSheetID.name(path)`:
///    `ArchivePlan.name(of:)` in `Theme.Font.mono(12.5)`, `text`, cut in
///    its middle), and the detail (`ArchiveSheetID.detail(path)`:
///    "<reason.text> · <ArchivePlan.bytesText(bytes)>" in
///    `Theme.Font.ui(metaSize)`, `mute`). At the right, centered in the
///    height, the menu (`ArchiveSheetID.choice(path)`): an
///    `NSPopUpButton` of `rowMenuWidth` by `fieldHeight`, in the dark
///    look, with one item for each choice of `plan.allowed(for:)`, in
///    order: its title is `LostChoice.title`, its `representedObject` the
///    raw value of the choice (a `String`), and the item of
///    `plan.choice(for:)` is the selected one. Each item has its own
///    `target` and `action`, so `menu.performActionForItem(at:)` picks it
///    as a click does. A pick sends `.choose(path:choice:)`; the menu
///    shows the new choice only when its owner gives a new model. A menu
///    with one choice (the entry "…") is not enabled. The two lines end
///    `gap` before the menu. While `isArchiving`, no menu is enabled.
/// 6. With a plan that has no entry, the list and its head line are not
///    shown. With no plan, a label (`ArchiveSheetID.loading`) reads
///    "Looking at the files…" in `Theme.Font.ui(textSize)`, `mute`, at
///    the place of the head line.
/// 7. Under the list, `gap` apart, each a line of `textLineHeight`: the
///    summary (`ArchiveSheetID.summary`: `plan.summary`, in
///    `Theme.Font.ui(textSize)`, `soft`; not shown with no plan); the
///    warning (`ArchiveSheetID.warning`: `ArchiveSheet.warning`, in
///    `Theme.Font.ui(metaSize)`, `mute`, on up to two lines); and, when
///    `error` is not empty, the problem (`ArchiveSheetID.problem`, in
///    `Theme.Font.ui(problemSize)`, `del`, cut with "…").
/// 8. At the bottom right: "Archive" (`ArchiveSheetID.archive`) and,
///    `buttonGap` to its left, "Cancel" (`ArchiveSheetID.cancel`).
///    "Archive" is the main button of the sheet; when `plan.deleted.count`
///    is above 0 it is a button that destroys (`del` behind) and reads
///    "Archive and delete <n>". It is enabled with a plan and while
///    `isArchiving` is false and `offReason` is `nil` (else that reason is
///    its tooltip and the problem's line); while `isArchiving` it reads "Archiving…".
///    It sends `.archive(plan.choices)`. "Cancel" sends `.cancel` and is
///    not enabled while `isArchiving` (an archive that began goes on).
@MainActor
public final class ArchiveSheet: NSView {
    public static let size = NSSize(width: 600, height: 560)

    /// What an archive does.
    public static let explanation =
        "The folder of the workspace is removed. Its branch, its chats and a checkpoint of its files stay, and you can restore the workspace later."

    /// CONTRACTS-6.md 7.4 step 4: what a process that was not stopped
    /// writes after this is lost.
    public static let warning =
        "A program that still runs in this folder (a server started with nohup) can write after this point: what it writes then is lost with the folder."

    private var storedModel: ArchiveSheetModel

    private let headingField = shellLabel("", font: Theme.Font.ui(Theme.Sheet.titleSize, .semibold), color: Theme.Color.text)
    private let textField = ArchiveSheet.bodyLabel(font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.body)
    private let stopsField = ArchiveSheet.bodyLabel(font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.amber)
    private let listHeadingField = shellLabel("", font: Theme.Font.ui(Theme.Sheet.textSize, .semibold), color: Theme.Color.text)
    private let loadingField = shellLabel("", font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.mute)
    private let listScroll = NSScrollView()
    private let listDocument = ArchiveListDocument()
    private let summaryField = shellLabel("", font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.soft)
    private let warningField = ArchiveSheet.bodyLabel(font: Theme.Font.ui(Theme.Sheet.metaSize), color: Theme.Color.mute)
    private let problemField = shellLabel("", font: Theme.Font.ui(Theme.Sheet.problemSize), color: Theme.Color.del)
    private let archiveButton = ArchiveSheetButton()
    private let cancelButton = ArchiveSheetButton()

    private var rows: [ArchiveRowView] = []
    private var separators: [NSView] = []

    /// What the view shows. A new value never sends an action.
    public var model: ArchiveSheetModel {
        get { storedModel }
        set {
            storedModel = newValue
            refresh()
        }
    }

    public var onAction: (@MainActor (ArchiveSheetAction) -> Void)?

    public init(model: ArchiveSheetModel) {
        storedModel = model
        super.init(frame: NSRect(origin: .zero, size: ArchiveSheet.size))
        build()
        refresh()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ArchiveSheet is made in code")
    }

    public override var isFlipped: Bool { true }

    public override func draw(_ dirtyRect: NSRect) {
        Theme.Color.surface.setFill()
        dirtyRect.fill()
    }

    // MARK: Building

    private func build() {
        headingField.identifier = NSUserInterfaceItemIdentifier(ArchiveSheetID.heading)
        headingField.lineBreakMode = .byTruncatingMiddle

        textField.identifier = NSUserInterfaceItemIdentifier(ArchiveSheetID.text)
        textField.stringValue = ArchiveSheet.explanation

        stopsField.identifier = NSUserInterfaceItemIdentifier(ArchiveSheetID.stops)

        listHeadingField.identifier = NSUserInterfaceItemIdentifier(ArchiveSheetID.listHeading)
        listHeadingField.stringValue = "The checkpoint does not keep these. Choose for each:"

        loadingField.identifier = NSUserInterfaceItemIdentifier(ArchiveSheetID.loading)
        loadingField.stringValue = "Looking at the files…"

        listScroll.drawsBackground = true
        listScroll.backgroundColor = Theme.Color.raised
        listScroll.borderType = .noBorder
        listScroll.hasVerticalScroller = true
        listScroll.scrollerStyle = .overlay
        listScroll.autohidesScrollers = true
        listScroll.wantsLayer = true
        listScroll.layer?.cornerRadius = Theme.Sheet.fieldRadius
        listScroll.layer?.masksToBounds = true
        listScroll.documentView = listDocument

        summaryField.identifier = NSUserInterfaceItemIdentifier(ArchiveSheetID.summary)
        warningField.identifier = NSUserInterfaceItemIdentifier(ArchiveSheetID.warning)
        warningField.stringValue = ArchiveSheet.warning
        warningField.maximumNumberOfLines = 2
        problemField.identifier = NSUserInterfaceItemIdentifier(ArchiveSheetID.problem)
        problemField.lineBreakMode = .byTruncatingTail

        archiveButton.identifier = NSUserInterfaceItemIdentifier(ArchiveSheetID.archive)
        archiveButton.onPress = { [weak self] in self?.archivePressed() }
        cancelButton.identifier = NSUserInterfaceItemIdentifier(ArchiveSheetID.cancel)
        cancelButton.onPress = { [weak self] in self?.onAction?(.cancel) }

        for view in [headingField, textField, stopsField, listHeadingField, loadingField, listScroll,
                     summaryField, warningField, problemField, archiveButton, cancelButton] {
            addSubview(view)
        }
    }

    // MARK: Drawing from the model

    private func refresh() {
        headingField.stringValue = "Archive \(storedModel.workspaceName)?"

        stopsField.stringValue = storedModel.stopsText
        stopsField.isHidden = storedModel.stopsText.isEmpty

        warningField.isHidden = false
        // Card A945c: why "Archive" is off, in the line of the problem.
        let problem = storedModel.offReason ?? storedModel.error
        problemField.stringValue = problem
        problemField.isHidden = problem.isEmpty

        let plan = storedModel.plan
        let entries = plan?.entries ?? []
        let hasEntries = plan != nil && !entries.isEmpty

        loadingField.isHidden = plan != nil
        listHeadingField.isHidden = !hasEntries
        listScroll.isHidden = !hasEntries
        summaryField.isHidden = plan == nil
        summaryField.stringValue = plan?.summary ?? ""

        rebuildRows(plan)

        archiveButton.show(title: archiveTitle(plan), style: archiveStyle(plan), enabled: archiveEnabled(plan))
        archiveButton.toolTip = storedModel.offReason
        cancelButton.show(title: "Cancel", style: .normal, enabled: !storedModel.isArchiving)

        needsLayout = true
    }

    private func rebuildRows(_ plan: ArchivePlan?) {
        for row in rows { row.removeFromSuperview() }
        for line in separators { line.removeFromSuperview() }
        rows = []
        separators = []
        guard let plan, !plan.entries.isEmpty else { return }
        for (index, entry) in plan.entries.enumerated() {
            let row = ArchiveRowView()
            row.identifier = NSUserInterfaceItemIdentifier(ArchiveSheetID.row(entry.path))
            row.nameField.identifier = NSUserInterfaceItemIdentifier(ArchiveSheetID.name(entry.path))
            row.detailField.identifier = NSUserInterfaceItemIdentifier(ArchiveSheetID.detail(entry.path))
            row.choiceMenu.identifier = NSUserInterfaceItemIdentifier(ArchiveSheetID.choice(entry.path))
            row.nameField.stringValue = ArchivePlan.name(of: entry)
            row.detailField.stringValue = "\(entry.reason.text) · \(ArchivePlan.bytesText(entry.bytes))"
            let allowed = plan.allowed(for: entry.path)
            row.choiceMenu.configure(
                path: entry.path,
                choices: allowed,
                selected: plan.choice(for: entry.path),
                enabled: allowed.count > 1 && !storedModel.isArchiving
            ) { [weak self] path, choice in
                guard let self else { return }
                self.onAction?(.choose(path: path, choice: choice))
                self.restoreChoice(path)
            }
            listDocument.addSubview(row)
            rows.append(row)
            if index < plan.entries.count - 1 {
                let line = ArchiveSheet.lineView()
                listDocument.addSubview(line)
                separators.append(line)
            }
        }
    }

    private func restoreChoice(_ path: String) {
        guard let row = rows.first(where: { $0.identifier?.rawValue == ArchiveSheetID.row(path) }),
              let plan = storedModel.plan
        else { return }
        row.choiceMenu.selectModelChoice(plan.choice(for: path))
    }

    // MARK: The buttons

    private func archiveTitle(_ plan: ArchivePlan?) -> String {
        if storedModel.isArchiving { return "Archiving…" }
        guard let plan else { return "Archive" }
        let deleted = plan.deleted.count
        return deleted > 0 ? "Archive and delete \(deleted)" : "Archive"
    }

    private func archiveStyle(_ plan: ArchivePlan?) -> ArchiveSheetButton.Style {
        guard let plan else { return .main }
        return plan.deleted.count > 0 ? .destructive : .main
    }

    private func archiveEnabled(_ plan: ArchivePlan?) -> Bool {
        plan != nil && !storedModel.isArchiving && storedModel.offReason == nil
    }

    private func archivePressed() {
        guard let plan = storedModel.plan, !storedModel.isArchiving, storedModel.offReason == nil else { return }
        onAction?(.archive(plan.choices))
    }

    // MARK: Layout

    public override func layout() {
        super.layout()
        let pad = Theme.Sheet.padding
        let width = bounds.width
        let height = bounds.height
        let content = max(0, width - pad * 2)

        var y = pad
        headingField.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.titleHeight)
        y += Theme.Sheet.titleHeight + Theme.Sheet.titleBottom

        let textHeight = ArchiveSheet.measuredHeight(textField, width: content)
        textField.frame = NSRect(x: pad, y: y, width: content, height: textHeight)
        y += textHeight

        if !stopsField.isHidden {
            y += Theme.Sheet.gap
            let stopsHeight = ArchiveSheet.measuredHeight(stopsField, width: content)
            stopsField.frame = NSRect(x: pad, y: y, width: content, height: stopsHeight)
            y += stopsHeight
        } else {
            stopsField.frame = .zero
        }

        y += Theme.Sheet.gap
        var listTop = y
        if !loadingField.isHidden {
            loadingField.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.labelHeight)
            y += Theme.Sheet.labelHeight
        } else {
            loadingField.frame = .zero
        }
        if !listHeadingField.isHidden {
            listHeadingField.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.labelHeight)
            y += Theme.Sheet.labelHeight + Theme.Sheet.labelGap
            listTop = y
        } else {
            listHeadingField.frame = .zero
        }

        let buttonsY = height - pad - Theme.Sheet.buttonHeight
        let blockHeight = layoutBottomBlock(pad: pad, content: content, bottom: buttonsY)
        let blockTop = buttonsY - Theme.Sheet.gap - blockHeight
        let listBottom = blockTop - Theme.Sheet.gap
        let listHeight = max(0, listBottom - listTop)
        listScroll.frame = NSRect(x: pad, y: listTop, width: content, height: listHeight)
        layoutRows(width: content)

        let archiveWidth = ArchiveSheet.buttonWidth(archiveButton.title)
        let cancelWidth = ArchiveSheet.buttonWidth("Cancel")
        archiveButton.frame = NSRect(x: width - pad - archiveWidth, y: buttonsY, width: archiveWidth, height: Theme.Sheet.buttonHeight)
        cancelButton.frame = NSRect(
            x: expressMinX(archiveButton, cancelWidth), y: buttonsY, width: cancelWidth, height: Theme.Sheet.buttonHeight)
    }

    private func expressMinX(_ button: NSView, _ width: CGFloat) -> CGFloat {
        button.frame.minX - Theme.Sheet.buttonGap - width
    }

    /// Positions the summary, the warning and the problem under the list, and
    /// answers the height that they take together.
    private func layoutBottomBlock(pad: CGFloat, content: CGFloat, bottom: CGFloat) -> CGFloat {
        var items: [(view: NSTextField, height: CGFloat)] = []
        if !summaryField.isHidden {
            items.append((summaryField, Theme.Sheet.textLineHeight))
        }
        if !warningField.isHidden {
            let lines = min(2, ArchiveSheet.lineCount(warningField, width: content))
            items.append((warningField, CGFloat(lines) * Theme.Sheet.textLineHeight))
        }
        if !problemField.isHidden {
            items.append((problemField, Theme.Sheet.textLineHeight))
        }
        guard !items.isEmpty else { return 0 }
        let total = items.reduce(0) { $0 + $1.height } + Theme.Sheet.gap * CGFloat(items.count - 1)
        var y = bottom - Theme.Sheet.gap - total
        for item in items {
            item.view.frame = NSRect(x: pad, y: y, width: content, height: item.height)
            y += item.height + Theme.Sheet.gap
        }
        return total
    }

    private func layoutRows(width: CGFloat) {
        let rowHeight = Theme.Sheet.tallRowHeight
        let gap: CGFloat = 1
        let step = rowHeight + gap
        for (index, row) in rows.enumerated() {
            row.frame = NSRect(x: 0, y: CGFloat(index) * step, width: width, height: rowHeight)
        }
        for (index, line) in separators.enumerated() {
            line.frame = NSRect(x: 0, y: CGFloat(index) * step + rowHeight, width: width, height: gap)
        }
        let documentHeight = rows.isEmpty ? 0 : CGFloat(rows.count) * rowHeight + CGFloat(rows.count - 1) * gap
        listDocument.frame = NSRect(x: 0, y: 0, width: width, height: documentHeight)
    }

    // MARK: Small parts

    private static func bodyLabel(font: NSFont, color: NSColor) -> NSTextField {
        let field = shellLabel("", font: font, color: color)
        field.maximumNumberOfLines = 0
        field.lineBreakMode = .byWordWrapping
        field.usesSingleLineMode = false
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        return field
    }

    private static func measuredHeight(_ field: NSTextField, width: CGFloat) -> CGFloat {
        guard width > 0, !field.stringValue.isEmpty else { return Theme.Sheet.textLineHeight }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [
            .font: field.font ?? Theme.Font.ui(Theme.Sheet.textSize),
            .paragraphStyle: style,
        ]
        let rect = (field.stringValue as NSString).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes
        )
        return max(Theme.Sheet.textLineHeight, ceil(rect.height))
    }

    private static func lineCount(_ field: NSTextField, width: CGFloat) -> Int {
        guard let font = field.font, width > 0, !field.stringValue.isEmpty else { return 1 }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        let rect = (field.stringValue as NSString).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font, .paragraphStyle: style]
        )
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        guard lineHeight > 0 else { return 1 }
        return max(1, Int(ceil(rect.height / lineHeight)))
    }

    private static func lineView() -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = Theme.Color.line.cgColor
        return view
    }

    private static func buttonWidth(_ title: String) -> CGFloat {
        shellTextSize(title, font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium)).width + Theme.Sheet.buttonPaddingX * 2
    }
}

/// The document of the list: a view whose y grows downwards.
@MainActor
private final class ArchiveListDocument: FlippedView {}

/// One row of the list: the name and the detail at the left, the menu at the
/// right.
@MainActor
private final class ArchiveRowView: FlippedView {
    let nameField = shellLabel("", font: Theme.Font.mono(12.5), color: Theme.Color.text)
    let detailField = shellLabel("", font: Theme.Font.ui(Theme.Sheet.metaSize), color: Theme.Color.mute)
    let choiceMenu = ChoiceMenu(frame: .zero, pullsDown: false)

    init() {
        super.init(frame: .zero)
        nameField.lineBreakMode = .byTruncatingMiddle
        detailField.lineBreakMode = .byTruncatingTail
        choiceMenu.isBordered = true
        choiceMenu.font = Theme.Font.ui(Theme.Sheet.textSize)
        choiceMenu.appearance = NSAppearance(named: .darkAqua)
        for view in [nameField, detailField, choiceMenu] { addSubview(view) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ArchiveRowView is made in code")
    }

    override func layout() {
        super.layout()
        let menuWidth = Theme.Sheet.rowMenuWidth
        let menuHeight = Theme.Sheet.fieldHeight
        let menuX = bounds.width - Theme.Sheet.fieldPaddingX - menuWidth
        choiceMenu.frame = NSRect(x: menuX, y: (bounds.height - menuHeight) / 2, width: menuWidth, height: menuHeight)

        let nameHeight = fittedSize(nameField).height
        let detailHeight = fittedSize(detailField).height
        let total = nameHeight + Theme.Sheet.rowLineGap + detailHeight
        let top = (bounds.height - total) / 2
        let labelWidth = max(0, menuX - Theme.Sheet.fieldPaddingX - Theme.Sheet.gap)
        nameField.frame = NSRect(x: Theme.Sheet.fieldPaddingX, y: top, width: labelWidth, height: nameHeight)
        detailField.frame = NSRect(
            x: Theme.Sheet.fieldPaddingX, y: top + nameHeight + Theme.Sheet.rowLineGap, width: labelWidth, height: detailHeight)
    }
}

/// The menu of one row. Each item has its own target and action; its
/// `representedObject` is the raw value of its choice.
@MainActor
private final class ChoiceMenu: NSPopUpButton {
    private var path = ""
    private var onPick: ((String, LostChoice) -> Void)?

    func configure(
        path: String,
        choices: [LostChoice],
        selected: LostChoice,
        enabled: Bool,
        onPick: @escaping (String, LostChoice) -> Void
    ) {
        self.path = path
        self.onPick = onPick
        removeAllItems()
        for choice in choices {
            let item = NSMenuItem(title: choice.title, action: #selector(itemPicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice.rawValue
            item.isEnabled = true
            menu?.addItem(item)
        }
        selectModelChoice(selected)
        isEnabled = enabled
    }

    func selectModelChoice(_ choice: LostChoice) {
        let raw = choice.rawValue
        guard let index = menu?.items.firstIndex(where: { $0.representedObject as? String == raw }) else { return }
        selectItem(at: index)
    }

    @objc private func itemPicked(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let choice = LostChoice(rawValue: raw) else { return }
        onPick?(path, choice)
    }
}

/// A button of the sheet. The main button has `text` behind and its word in
/// `bg`; a button that destroys has `del` behind and its word in `bg`; else
/// `raised` behind and `text` (`mute` when off). It reports a press through
/// `onPress` and never changes `isEnabled` itself.
@MainActor
private final class ArchiveSheetButton: NSButton {
    enum Style { case main, destructive, normal }

    var onPress: (@MainActor () -> Void)?
    private var style: Style = .normal

    init() {
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = Theme.Sheet.buttonRadius
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ArchiveSheetButton is made in code")
    }

    override var isFlipped: Bool { true }

    func show(title: String, style: Style, enabled: Bool) {
        self.style = style
        self.title = title
        isEnabled = enabled
        let background: NSColor
        let foreground: NSColor
        switch style {
        case .main:
            background = enabled ? Theme.Color.text : Theme.Color.raised
            foreground = enabled ? Theme.Color.bg : Theme.Color.mute
        case .destructive:
            background = enabled ? Theme.Color.del : Theme.Color.raised
            foreground = enabled ? Theme.Color.bg : Theme.Color.mute
        case .normal:
            background = Theme.Color.raised
            foreground = enabled ? Theme.Color.text : Theme.Color.mute
        }
        layer?.backgroundColor = background.cgColor
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium),
                .foregroundColor: foreground,
            ]
        )
    }

    @objc private func fire() {
        onPress?()
    }
}

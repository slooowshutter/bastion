import AppKit
import PitwallKit

// Card A27. The body of the Changes drawer: the files that changed against
// the base, and the diff of the selected one. Also the "+32 -4" of the
// header. Every size, font and color is in `Theme.Review` and
// `Theme.Color`. The hunks come from `UnifiedDiff.parse` (PitwallKit).
// CONTRACTS-6.md section 4, `design/reference/v15-drawer-changes.png`.

/// One file of `diff_workspace` (`DiffEntry` of the schema).
public struct ChangedFile: Equatable, Sendable, Identifiable {
    public enum Status: String, Equatable, Sendable {
        case added, modified, deleted, renamed, typeChanged
    }

    public var path: String
    /// For a rename: the path before. Else empty. `diff_file` wants it.
    public var oldPath: String
    public var status: Status
    /// The added and the removed lines. `nil` for a binary file.
    public var added: UInt32?
    public var removed: UInt32?
    public var binary: Bool

    public var id: String { path }

    public init(path: String, oldPath: String = "", status: Status = .modified, added: UInt32? = nil, removed: UInt32? = nil, binary: Bool = false) {
        self.path = path
        self.oldPath = oldPath
        self.status = status
        self.added = added
        self.removed = removed
        self.binary = binary
    }
}

/// One row of the diff of the drawer.
public enum DiffRow: Equatable, Sendable {
    /// The head line of a hunk. `newStart` is where its new side starts.
    case hunk(header: String, newStart: Int)
    /// A line of a hunk. `target` is the line of the new file that a click
    /// opens. `nil`: a click does nothing.
    case line(DiffLine, target: Int?)
}

/// What the Changes drawer shows. Its owner (card A35) makes it from
/// `diff_workspace` and `diff_file`.
public struct ChangesDrawerModel: Equatable, Sendable {
    /// The changed files, in the order of the host (by path).
    public var files: [ChangedFile] = []
    /// The file whose diff shows. `nil`: none.
    public var selectedPath: String?
    /// The diff of the selected file.
    public var hunks: [DiffHunk] = []
    /// A line in place of the diff while `hunks` is empty, or under it:
    /// "Loading…", "A binary file.", "The diff is cut: the file changed too
    /// much.", an error. Empty: none.
    public var diffNote = ""
    /// A line under the list of files: "The list is cut…", the files that
    /// are too large for the diff. Empty: none.
    public var note = ""
    /// Shown in place of everything while `files` is empty, for example
    /// "No changes against origin/main."
    public var emptyText = ""

    public init() {}

    /// The small text of the head of the drawer: "1 file", "<n> files".
    public var meta: String {
        files.count == 1 ? "1 file" : "\(files.count) files"
    }

    /// The rows of the diff, from the top down: for each hunk its head
    /// line and then its lines.
    ///
    /// The `target` of a line: its `newLine` when it has one. For a
    /// removed line: the `newLine` of the first line after it in its hunk
    /// that has one; with none, the `newLine` of the last line before it
    /// that has one; with none, `newStart` of the hunk (at least 1). For a
    /// note: `nil`. When the selected file has the status `.deleted`,
    /// every target is `nil`: there is no file to open.
    ///
    /// The `newStart` of a hunk row is `newStart` of the hunk, and 1 when
    /// that is 0.
    public var diffRows: [DiffRow] {
        let deleted = files.contains { $0.path == selectedPath && $0.status == .deleted }
        var rows: [DiffRow] = []
        for hunk in hunks {
            rows.append(.hunk(header: hunk.header, newStart: max(hunk.newStart, 1)))
            let count = hunk.lines.count
            // For a removed line: the nearest new-side number after it in
            // its hunk, then the nearest before it, then the hunk start.
            var before = [Int?](repeating: nil, count: count)
            var last: Int?
            for offset in 0..<count {
                before[offset] = last
                if let number = hunk.lines[offset].newLine { last = number }
            }
            var after = [Int?](repeating: nil, count: count)
            last = nil
            if count > 0 {
                for offset in stride(from: count - 1, through: 0, by: -1) {
                    after[offset] = last
                    if let number = hunk.lines[offset].newLine { last = number }
                }
            }
            let fallback = max(hunk.newStart, 1)
            for (offset, line) in hunk.lines.enumerated() {
                let target: Int?
                if deleted || line.kind == .note {
                    target = nil
                } else if let number = line.newLine {
                    target = number
                } else {
                    target = after[offset] ?? before[offset] ?? fallback
                }
                rows.append(.line(line, target: target))
            }
        }
        return rows
    }
}

/// What the owner did in the Changes drawer.
public enum ChangesDrawerAction: Equatable, Sendable {
    /// A click on a file: its path. The owner of the view asks for its
    /// diff and gives a new model.
    case select(String)
    /// A click on a line of the diff, or on the head line of a hunk: open
    /// the file in the peek at this line of its new side.
    case openLine(path: String, line: Int)
}

/// The identifiers of the views of the Changes drawer.
public enum ChangesID {
    /// The row of a file, and the view with its counts.
    public static func file(_ path: String) -> String { "changes.file.\(path)" }
    public static func counts(_ path: String) -> String { "changes.counts.\(path)" }
    /// The `NSTableView` of the diff.
    public static let diff = "changes.diff"
    /// The view of a row of the diff, by its place in `diffRows`.
    public static func diffRow(_ index: Int) -> String { "changes.diffRow.\(index)" }
    public static let diffNote = "changes.diffNote"
    public static let note = "changes.note"
    public static let empty = "changes.empty"
    /// The two labels of a `DiffCountView`.
    public static let added = "diff.added"
    public static let removed = "diff.removed"
}

/// "+32 -4": the count of added lines in `add`, a space, and the count of
/// removed lines in `del`, in `Theme.Font.mono(Theme.Review.countSize)`.
/// Two labels with the identifiers `ChangesID.added`
/// (`DiffCount.addedText`) and `ChangesID.removed`
/// (`DiffCount.removedText`), on one base line, the width of one space of
/// that font apart. The header of the window shows one for the workspace
/// (CONTRACTS-6.md 4.3, design 15 line 982), and each row of the drawer
/// one for its file. The view draws nothing behind itself.
@MainActor
public final class DiffCountView: NSView {
    private let addedField = shellLabel("", font: Theme.Font.mono(Theme.Review.countSize), color: Theme.Color.add)
    private let removedField = shellLabel("", font: Theme.Font.mono(Theme.Review.countSize), color: Theme.Color.del)
    private var addedCount: UInt64
    private var removedCount: UInt64

    public var added: UInt64 {
        get { addedCount }
        set {
            addedCount = newValue
            update()
        }
    }

    public var removed: UInt64 {
        get { removedCount }
        set {
            removedCount = newValue
            update()
        }
    }

    public init(added: UInt64, removed: UInt64) {
        addedCount = added
        removedCount = removed
        super.init(frame: .zero)
        addedField.identifier = NSUserInterfaceItemIdentifier(ChangesID.added)
        removedField.identifier = NSUserInterfaceItemIdentifier(ChangesID.removed)
        addSubview(addedField)
        addSubview(removedField)
        update()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("DiffCountView is made in code")
    }

    public override var isFlipped: Bool { true }

    /// The size of the two labels with their space. It changes with the
    /// counts, and the view calls `invalidateIntrinsicContentSize()` then.
    public override var intrinsicContentSize: NSSize {
        let addedSize = fittedSize(addedField)
        let removedSize = fittedSize(removedField)
        return NSSize(
            width: addedSize.width + spaceWidth + removedSize.width,
            height: max(addedSize.height, removedSize.height))
    }

    public override func layout() {
        super.layout()
        let addedSize = fittedSize(addedField)
        let removedSize = fittedSize(removedField)
        let height = max(addedSize.height, removedSize.height)
        addedField.frame = NSRect(x: 0, y: 0, width: addedSize.width, height: height)
        removedField.frame = NSRect(x: addedSize.width + spaceWidth, y: 0, width: removedSize.width, height: height)
    }

    /// The width of one space of the monospaced font of the counts.
    private var spaceWidth: CGFloat {
        (" " as NSString).size(withAttributes: [.font: Theme.Font.mono(Theme.Review.countSize)]).width
    }

    private func update() {
        addedField.stringValue = DiffCount.addedText(addedCount)
        removedField.stringValue = DiffCount.removedText(removedCount)
        invalidateIntrinsicContentSize()
        needsLayout = true
    }
}

/// The body of the Changes drawer. The shell draws the drawer around it
/// (the head with "Changes", `model.meta` and a `DiffCountView`).
///
/// The view is "dumb": a click sends an action through `onAction` and
/// changes nothing. The view lays out with no window on the screen. A
/// label of one line is as wide as its `fittingSize`, or it cuts its text
/// with "…".
///
/// **With no file**, a label with the identifier `ChangesID.empty` shows
/// `model.emptyText`, centered, `emptyTop` under the top, in
/// `Theme.Font.ui(emptySize)`, `mute`, and nothing else shows.
///
/// **The layout** with files, from the top:
///
/// 1. **The list of files**, with `bodyPaddingX` at each side: one row for
///    each file, `changeRowHeight` high, in a scroll view with no scroller
///    shown. The list is as high as its rows, and at most
///    `changeListMaxShare` of the height of the view: then it scrolls. A
///    row is a button (an `NSControl`) with the identifier
///    `ChangesID.file(path)` and corners of `rowRadius`: `hover` behind
///    the row of `model.selectedPath`, `hoverWash` under the pointer, else
///    nothing. A click sends `.select(path)`. From the left,
///    `changeRowPaddingX` from the edge and `changeGap` apart:
///    - the icon of the file, `changeIcon` wide, in `soft`: the SF Symbol
///      `doc.text` for a name that ends in ".md", `curlybraces` for
///      ".json", else `doc`;
///    - the name (after the last "/") in `Theme.Font.ui(changeNameSize)`:
///      `text`, and for a deleted file `mute` with a line through it;
///    - the folder (the path before the last "/", empty at the top) in
///      `Theme.Font.ui(changeDirSize)`, `mute`, cut with "…". For a rename
///      it reads "from <oldPath>". The name is never cut before the
///      folder is.
///
///    At the right, `changeRowPaddingX` from the edge: a `DiffCountView`
///    with the identifier `ChangesID.counts(path)` and the counts of the
///    file. A binary file has there the word "binary" in
///    `Theme.Font.mono(countSize)`, `mute`, in a label with the same
///    identifier.
/// 2. With a note: the label `ChangesID.note`, `noteHeight` high, at
///    `bodyPaddingX` + `changeRowPaddingX` from the left,
///    `Theme.Font.ui(noteSize)`, `mute`, cut with "…".
/// 3. `changeListBottom`, then a line of 1 in `line` over the whole width.
/// 4. **The diff**, down to the bottom, on `bg`: an `NSTableView` with the
///    identifier `ChangesID.diff` in a scroll view (no border, scrollers
///    of the overlay style, both directions). One column, no head, no
///    grid, no space between rows, no selection highlight of AppKit. One
///    row for each entry of `model.diffRows`; only the rows on the screen
///    have a view. `diffPaddingY` of empty space is above the first row
///    and under the last. The column is as wide as the widest row, and at
///    least as wide as the drawer: long lines scroll sideways and never
///    wrap. Every text is `Theme.Font.mono(diffSize)`. The view of a row
///    has the identifier `ChangesID.diffRow(index)`:
///    - **A hunk row** is `hunkRowHeight` high: the head line in `mute`,
///      `hunkPaddingX` from the left, centered in the height.
///    - **A line row** is `diffLineHeight` high. From the left: the number
///      of the old side, then the number of the new side, each in a
///      column of `diffNumberWidth`, right aligned with
///      `diffNumberPaddingRight` at its right, in `faint` (an empty place
///      for a side that the line does not have); the sign in a column of
///      `diffSignWidth`: "+" in `add`, "-" in `del`, nothing for a line of
///      context; the text of the line; `diffPaddingRight`. An added line
///      has `diffAddBackground` behind the whole row and its text in
///      `diffAddText`; a removed line `diffDelBackground` and
///      `diffDelText`; a line of context nothing behind it and its text in
///      `soft`. A tab of the text is drawn as four spaces.
///    - **A note row** (`DiffLine.Kind.note`) is `diffLineHeight` high: "\"
///      and a space and the text of the note, in `faint`, where the text
///      of a line starts.
///
///    A click on a row does what `activateDiffRow` does.
/// 5. **The note of the diff**: a label with the identifier
///    `ChangesID.diffNote`, `Theme.Font.ui(noteSize)`, `mute`. While
///    `hunks` is empty it is centered in the width, `emptyTop` under the
///    line of step 3. With hunks it is a bar of `noteHeight` at the bottom
///    of the view, on `surface`, with a line of 1 in `line` above it and
///    its text `hunkPaddingX` from the left. With an empty note it is hidden.
@MainActor
public final class ChangesDrawerView: NSView {
    private var storedModel: ChangesDrawerModel
    private var cachedRows: [DiffRow] = []

    private let listScroll = NSScrollView()
    private let listContent = FlippedView()
    private let noteLabel = shellLabel("", font: Theme.Font.ui(Theme.Review.noteSize), color: Theme.Color.mute)
    private let rule = shellLine()
    private let diffScroll = NSScrollView()
    private let table = NSTableView()
    private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("changes.column"))
    private let diffNoteRule = shellLine()
    private let diffNoteLabel = shellLabel("", font: Theme.Font.ui(Theme.Review.noteSize), color: Theme.Color.mute)
    private let emptyLabel = shellLabel("", font: Theme.Font.ui(Theme.Review.emptySize), color: Theme.Color.mute)

    /// What the view shows. A new value never sends an action. A new
    /// value with the same `selectedPath` keeps the scroll place of the
    /// diff (the diff is read again every `LIST_POLL_INTERVAL` while the
    /// drawer is open); another selected file starts at the top.
    public var model: ChangesDrawerModel {
        get { storedModel }
        set { apply(newValue) }
    }

    public var onAction: (@MainActor (ChangesDrawerAction) -> Void)?

    public init(model: ChangesDrawerModel) {
        storedModel = model
        cachedRows = model.diffRows
        super.init(frame: .zero)

        listScroll.drawsBackground = false
        listScroll.borderType = .noBorder
        listScroll.hasVerticalScroller = false
        listScroll.autohidesScrollers = true
        listScroll.scrollerStyle = .overlay
        listScroll.automaticallyAdjustsContentInsets = false
        listScroll.documentView = listContent
        addSubview(listScroll)

        noteLabel.identifier = NSUserInterfaceItemIdentifier(ChangesID.note)
        noteLabel.lineBreakMode = .byTruncatingTail
        addSubview(noteLabel)

        addSubview(rule)

        diffScroll.drawsBackground = true
        diffScroll.backgroundColor = Theme.Color.bg
        diffScroll.borderType = .noBorder
        diffScroll.hasVerticalScroller = true
        diffScroll.hasHorizontalScroller = true
        diffScroll.autohidesScrollers = true
        diffScroll.scrollerStyle = .overlay
        diffScroll.automaticallyAdjustsContentInsets = false
        diffScroll.contentInsets = NSEdgeInsets(top: Theme.Review.diffPaddingY, left: 0, bottom: Theme.Review.diffPaddingY, right: 0)

        column.resizingMask = []
        table.addTableColumn(column)
        table.style = .plain
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.headerView = nil
        table.rowHeight = Theme.Review.diffLineHeight
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.selectionHighlightStyle = .none
        table.backgroundColor = .clear
        table.gridStyleMask = []
        table.usesAutomaticRowHeights = false
        table.focusRingType = .none
        table.allowsColumnReordering = false
        table.allowsColumnResizing = false
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.identifier = NSUserInterfaceItemIdentifier(ChangesID.diff)
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(tableClicked(_:))
        diffScroll.documentView = table
        addSubview(diffScroll)

        diffNoteLabel.identifier = NSUserInterfaceItemIdentifier(ChangesID.diffNote)
        diffNoteLabel.lineBreakMode = .byTruncatingTail
        addSubview(diffNoteRule)
        addSubview(diffNoteLabel)

        emptyLabel.identifier = NSUserInterfaceItemIdentifier(ChangesID.empty)
        emptyLabel.alignment = .center
        addSubview(emptyLabel)

        apply(storedModel)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ChangesDrawerView is made in code")
    }

    public override var isFlipped: Bool { true }

    /// Card A908. The colors of `Theme.Color` again, after a change of the
    /// theme: the labels, the lines, the ground of the diff, and the rows
    /// of the files and of the diff, made again (the place of the scroll
    /// stays).
    func applyColors() {
        for label in [noteLabel, diffNoteLabel, emptyLabel] { label.textColor = Theme.Color.mute }
        for line in [rule, diffNoteRule] { line.layer?.backgroundColor = Theme.Color.line.cgColor }
        diffScroll.backgroundColor = Theme.Color.bg
        rebuildFileRows()
        table.reloadData()
        needsLayout = true
    }

    public override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height
        let pad = Theme.Review.bodyPaddingX
        let contentWidth = max(0, width - 2 * pad)

        let rowsHeight = CGFloat(storedModel.files.count) * Theme.Review.changeRowHeight
        let listHeight = min(rowsHeight, height * Theme.Review.changeListMaxShare)
        listScroll.frame = NSRect(x: pad, y: 0, width: contentWidth, height: listHeight)
        listContent.frame = NSRect(x: 0, y: 0, width: contentWidth, height: max(rowsHeight, listHeight))
        for (index, row) in listContent.subviews.enumerated() {
            row.frame = NSRect(x: 0, y: CGFloat(index) * Theme.Review.changeRowHeight, width: contentWidth, height: Theme.Review.changeRowHeight)
        }

        var y = listHeight
        if !storedModel.note.isEmpty {
            noteLabel.frame = NSRect(x: pad + Theme.Review.changeRowPaddingX, y: y, width: max(0, contentWidth - Theme.Review.changeRowPaddingX), height: Theme.Review.noteHeight)
            y += Theme.Review.noteHeight
        }
        y += Theme.Review.changeListBottom
        rule.frame = NSRect(x: 0, y: y, width: width, height: 1)
        y += 1

        updateColumnWidth()

        let bar = !storedModel.hunks.isEmpty && !storedModel.diffNote.isEmpty ? Theme.Review.noteHeight : 0
        diffScroll.frame = NSRect(x: 0, y: y, width: width, height: max(0, height - y - bar))

        if !storedModel.diffNote.isEmpty {
            if storedModel.hunks.isEmpty {
                diffNoteLabel.alignment = .center
                diffNoteLabel.frame = NSRect(x: 0, y: y + Theme.Review.emptyTop, width: width, height: Theme.Review.noteHeight)
            } else {
                diffNoteLabel.alignment = .left
                diffNoteLabel.frame = NSRect(x: Theme.Review.hunkPaddingX, y: height - bar, width: max(0, width - 2 * Theme.Review.hunkPaddingX), height: bar)
            }
        }
        diffNoteRule.frame = NSRect(x: 0, y: height - bar - 1, width: width, height: 1)

        emptyLabel.frame = NSRect(x: 0, y: Theme.Review.emptyTop, width: width, height: fittedSize(emptyLabel).height)

        fillVisibleRows()
    }

    /// What a click on the row at this place of `model.diffRows` does.
    /// With a selected file: a hunk row sends `.openLine(path:
    /// selectedPath, line: newStart)`; a line row with a target sends
    /// `.openLine(path: selectedPath, line: target)`. A row with no
    /// target, a place outside the rows, and a model with no selected
    /// file: nothing. The action of the table calls it with its
    /// `clickedRow`.
    public func activateDiffRow(_ index: Int) {
        guard let path = storedModel.selectedPath, index >= 0, index < cachedRows.count else { return }
        switch cachedRows[index] {
        case .hunk(_, let newStart):
            onAction?(.openLine(path: path, line: newStart))
        case .line(_, let target):
            guard let target else { return }
            onAction?(.openLine(path: path, line: target))
        }
    }

    @objc private func tableClicked(_ sender: Any?) {
        activateDiffRow(table.clickedRow)
    }

    /// Writes the model into the views, reloads the table and keeps the
    /// place of the scroll for the same selected file. Sends no action.
    private func apply(_ newModel: ChangesDrawerModel) {
        let sameSelection = newModel.selectedPath == storedModel.selectedPath
        let origin = diffScroll.contentView.bounds.origin
        storedModel = newModel
        cachedRows = newModel.diffRows
        rebuildFileRows()
        noteLabel.stringValue = newModel.note
        diffNoteLabel.stringValue = newModel.diffNote
        emptyLabel.stringValue = newModel.emptyText
        updateColumnWidth()
        table.reloadData()
        if sameSelection {
            diffScroll.contentView.scroll(to: origin)
        } else {
            diffScroll.contentView.scroll(to: .zero)
        }
        diffScroll.reflectScrolledClipView(diffScroll.contentView)
        applyVisibility()
        needsLayout = true
        fillVisibleRows()
    }

    /// One button for each file, stacked from the top.
    private func rebuildFileRows() {
        for view in listContent.subviews {
            view.removeFromSuperview()
        }
        for (index, file) in storedModel.files.enumerated() {
            let button = ChangeRowButton(frame: NSRect(x: 0, y: CGFloat(index) * Theme.Review.changeRowHeight, width: listContent.bounds.width, height: Theme.Review.changeRowHeight))
            button.configure(file: file, selected: file.path == storedModel.selectedPath)
            button.onClick = { [weak self] in self?.onAction?(.select(file.path)) }
            listContent.addSubview(button)
        }
    }

    private func applyVisibility() {
        let hasFiles = !storedModel.files.isEmpty
        listScroll.isHidden = !hasFiles
        diffScroll.isHidden = !hasFiles
        rule.isHidden = !hasFiles
        noteLabel.isHidden = !hasFiles || storedModel.note.isEmpty
        diffNoteLabel.isHidden = !hasFiles || storedModel.diffNote.isEmpty
        diffNoteRule.isHidden = !hasFiles || storedModel.hunks.isEmpty || storedModel.diffNote.isEmpty
        emptyLabel.isHidden = hasFiles
    }

    /// The width of the column: the widest row, and at least the drawer.
    private func updateColumnWidth() {
        var widest: CGFloat = 0
        for row in cachedRows {
            widest = max(widest, rowWidth(row))
        }
        let width = max(widest, bounds.width, 1)
        column.width = width
        table.frame.size.width = width
    }

    /// The width a row needs, measured from its longest text and not by
    /// laying the row out.
    private func rowWidth(_ row: DiffRow) -> CGFloat {
        switch row {
        case .hunk(let header, _):
            return Theme.Review.hunkPaddingX + measured(header) + Theme.Review.hunkPaddingX
        case .line(let line, _):
            let start = 2 * Theme.Review.diffNumberWidth + Theme.Review.diffSignWidth
            let text = line.kind == .note ? "\\ " + line.text : line.text
            return start + measured(text) + Theme.Review.diffPaddingRight
        }
    }

    /// The width of a monospaced text: one character, four for a tab.
    private func measured(_ text: String) -> CGFloat {
        let characters = text.contains("\t") ? text.replacingOccurrences(of: "\t", with: "    ").count : text.count
        return CGFloat(characters) * Self.characterWidth
    }

    private static let characterWidth: CGFloat = ("0" as NSString).size(withAttributes: [.font: Theme.Font.mono(Theme.Review.diffSize)]).width

    /// Gives the rows on the screen their views, and only them.
    private func fillVisibleRows() {
        let range = table.rows(in: table.visibleRect)
        guard range.location != NSNotFound else { return }
        for row in range.location..<(range.location + range.length) {
            guard row >= 0, row < cachedRows.count else { continue }
            _ = table.view(atColumn: 0, row: row, makeIfNecessary: true)
        }
    }
}

extension ChangesDrawerView: NSTableViewDataSource, NSTableViewDelegate {
    public func numberOfRows(in tableView: NSTableView) -> Int {
        cachedRows.count
    }

    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        height(of: row)
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < cachedRows.count else { return nil }
        let view = DiffRowView(frame: NSRect(x: 0, y: 0, width: tableView.bounds.width, height: height(of: row)))
        view.configure(cachedRows[row])
        view.identifier = NSUserInterfaceItemIdentifier(ChangesID.diffRow(row))
        return view
    }

    /// The height of the row at this place: a hunk head is taller.
    private func height(of row: Int) -> CGFloat {
        guard row >= 0, row < cachedRows.count else { return Theme.Review.diffLineHeight }
        if case .hunk = cachedRows[row] { return Theme.Review.hunkRowHeight }
        return Theme.Review.diffLineHeight
    }
}

/// One row of the list of changed files: a button with the icon, the name,
/// the folder and the counts.
@MainActor
private final class ChangeRowButton: ShellButton {
    private let iconView = NSImageView()
    private let nameField = shellLabel("", font: Theme.Font.ui(Theme.Review.changeNameSize), color: Theme.Color.text)
    private let dirField = shellLabel("", font: Theme.Font.ui(Theme.Review.changeDirSize), color: Theme.Color.mute)
    private let binaryField = shellLabel("", font: Theme.Font.mono(Theme.Review.countSize), color: Theme.Color.mute)
    private var countsView: DiffCountView?
    private var countsHost: NSView?
    private var isSelected = false
    private var isHovered = false
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.cornerRadius = Theme.Review.rowRadius
        iconView.imageScaling = .scaleProportionallyDown
        addSubview(iconView)
        addSubview(nameField)
        addSubview(dirField)
    }

    func configure(file: ChangedFile, selected: Bool) {
        identifier = NSUserInterfaceItemIdentifier(ChangesID.file(file.path))
        isSelected = selected

        let name = file.path.split(separator: "/").last.map(String.init) ?? file.path
        let folder = file.path.lastIndex(of: "/").map { String(file.path[..<$0]) } ?? ""
        if file.status == .deleted {
            nameField.attributedStringValue = NSAttributedString(
                string: name,
                attributes: [
                    .font: Theme.Font.ui(Theme.Review.changeNameSize),
                    .foregroundColor: Theme.Color.mute,
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                ])
        } else {
            nameField.stringValue = name
            nameField.textColor = Theme.Color.text
        }
        dirField.stringValue = file.status == .renamed ? "from \(file.oldPath)" : folder

        iconView.image = symbol(for: name)
        iconView.contentTintColor = Theme.Color.soft

        countsHost?.removeFromSuperview()
        countsView = nil
        if file.binary {
            binaryField.stringValue = "binary"
            binaryField.identifier = NSUserInterfaceItemIdentifier(ChangesID.counts(file.path))
            countsHost = binaryField
        } else {
            let view = DiffCountView(added: UInt64(file.added ?? 0), removed: UInt64(file.removed ?? 0))
            view.identifier = NSUserInterfaceItemIdentifier(ChangesID.counts(file.path))
            countsView = view
            countsHost = view
        }
        if let countsHost { addSubview(countsHost) }
        updateBackground()
        needsLayout = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateBackground()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateBackground()
    }

    private func updateBackground() {
        let color: NSColor? = isHovered ? Theme.Color.hoverWash : (isSelected ? Theme.Color.hover : nil)
        layer?.backgroundColor = color?.cgColor
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height
        var x = Theme.Review.changeRowPaddingX
        iconView.frame = NSRect(x: x, y: (height - Theme.Review.changeIcon) / 2, width: Theme.Review.changeIcon, height: Theme.Review.changeIcon)
        x += Theme.Review.changeIcon + Theme.Review.changeGap

        var right = width - Theme.Review.changeRowPaddingX
        if let countsHost {
            let size = countsHost is DiffCountView ? countsHost.intrinsicContentSize : fittedSize(binaryField)
            countsHost.frame = NSRect(x: right - size.width, y: (height - size.height) / 2, width: size.width, height: size.height)
            right -= size.width + Theme.Review.changeGap
        }

        let nameSize = fittedSize(nameField)
        let nameMax = max(0, right - x)
        let nameWidth = min(nameSize.width, nameMax)
        nameField.frame = NSRect(x: x, y: (height - nameSize.height) / 2, width: nameWidth, height: nameSize.height)
        x = nameField.frame.maxX + Theme.Review.changeGap

        let dirSize = fittedSize(dirField)
        dirField.frame = NSRect(x: x, y: (height - dirSize.height) / 2, width: max(0, right - x), height: dirSize.height)
    }

    private func symbol(for name: String) -> NSImage? {
        let symbol = name.hasSuffix(".md") ? "doc.text" : (name.hasSuffix(".json") ? "curlybraces" : "doc")
        let configuration = NSImage.SymbolConfiguration(pointSize: Theme.Review.changeIcon, weight: .regular)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        image?.isTemplate = true
        return image
    }
}

/// One row of the diff: the head line of a hunk, a line with its two line
/// numbers and its sign, or a note.
@MainActor
private final class DiffRowView: FlippedView {
    private let font = Theme.Font.mono(Theme.Review.diffSize)
    private let oldField: NSTextField
    private let newField: NSTextField
    private let signField: NSTextField
    private let textField: NSTextField
    private var isHunk = false

    override init(frame frameRect: NSRect) {
        oldField = shellLabel("", font: font, color: Theme.Color.faint)
        newField = shellLabel("", font: font, color: Theme.Color.faint)
        signField = shellLabel("", font: font, color: Theme.Color.soft)
        textField = shellLabel("", font: font, color: Theme.Color.soft)
        super.init(frame: frameRect)
        wantsLayer = true
        oldField.alignment = .right
        newField.alignment = .right
        addSubview(oldField)
        addSubview(newField)
        addSubview(signField)
        addSubview(textField)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DiffRowView is made in code")
    }

    func configure(_ row: DiffRow) {
        switch row {
        case .hunk(let header, _):
            isHunk = true
            oldField.stringValue = ""
            newField.stringValue = ""
            signField.stringValue = ""
            textField.stringValue = header
            textField.textColor = Theme.Color.mute
            layer?.backgroundColor = nil
        case .line(let line, _):
            isHunk = false
            oldField.stringValue = line.oldLine.map(String.init) ?? ""
            newField.stringValue = line.newLine.map(String.init) ?? ""
            if line.kind == .note {
                signField.stringValue = ""
                textField.stringValue = "\\ " + line.text
                textField.textColor = Theme.Color.faint
                layer?.backgroundColor = nil
            } else {
                switch line.kind {
                case .added:
                    signField.stringValue = "+"
                    signField.textColor = Theme.Color.add
                    textField.textColor = Theme.Review.diffAddText
                    layer?.backgroundColor = Theme.Review.diffAddBackground.cgColor
                case .removed:
                    signField.stringValue = "-"
                    signField.textColor = Theme.Color.del
                    textField.textColor = Theme.Review.diffDelText
                    layer?.backgroundColor = Theme.Review.diffDelBackground.cgColor
                default:
                    signField.stringValue = ""
                    textField.textColor = Theme.Color.soft
                    layer?.backgroundColor = nil
                }
                textField.stringValue = line.text.contains("\t") ? line.text.replacingOccurrences(of: "\t", with: "    ") : line.text
            }
        }
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height
        if isHunk {
            textField.frame = NSRect(x: Theme.Review.hunkPaddingX, y: 0, width: max(0, width - 2 * Theme.Review.hunkPaddingX), height: height)
            return
        }
        oldField.frame = NSRect(x: 0, y: 0, width: Theme.Review.diffNumberWidth - Theme.Review.diffNumberPaddingRight, height: height)
        newField.frame = NSRect(x: Theme.Review.diffNumberWidth, y: 0, width: Theme.Review.diffNumberWidth - Theme.Review.diffNumberPaddingRight, height: height)
        let textX = 2 * Theme.Review.diffNumberWidth
        signField.frame = NSRect(x: textX, y: 0, width: Theme.Review.diffSignWidth, height: height)
        textField.frame = NSRect(x: textX + Theme.Review.diffSignWidth, y: 0, width: max(0, width - textX - Theme.Review.diffSignWidth - Theme.Review.diffPaddingRight), height: height)
    }
}

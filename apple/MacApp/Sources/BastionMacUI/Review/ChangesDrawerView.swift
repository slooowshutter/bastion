import AppKit
import BastionKit

// Card A27. The body of the Changes drawer: the files that changed against
// the base, and the diff of the selected one. Also the "+32 -4" of the
// header. Every size, font and color is in `Theme.Review` and
// `Theme.Color`. The hunks come from `UnifiedDiff.parse` (BastionKit).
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
    var name: String { (path as NSString).lastPathComponent }
    var folder: String { (path as NSString).deletingLastPathComponent }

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
    static func listNotes(_ diff: BNWorkspaceDiff) -> [String] {
        var notes: [String] = []
        if diff.cut { notes.append("The list is cut: more than \(diff.files.count) files changed.") }
        if !diff.skipped.isEmpty {
            notes.append(
                diff.skipped.count == 1 ? "1 file is too large for the diff." : "\(diff.skipped.count) files are too large for the diff.")
        }
        return notes
    }

    /// The changed files, in the order of the host (by path).
    public var files: [ChangedFile] = []
    /// The file whose diff shows. `nil`: none.
    public var selectedPath: String?
    /// The diff of the selected file.
    public var hunks: [DiffHunk] = []
    var fileNote: WorkspaceDiffNote?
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
        let deleted = files.contains { $0.status == .deleted && selectedPath?.utf8.elementsEqual($0.path.utf8) == true }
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
    private let addedField: NSTextField
    private let removedField: NSTextField
    private var addedCount: UInt64
    private var removedCount: UInt64
    /// Card A915. The space between the two counts: one space of the font,
    /// or the web's `countGap`.
    private let gap: CGFloat?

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
        addedField = shellLabel("", font: Theme.Font.mono(Theme.Review.countSize), color: Theme.Color.add)
        removedField = shellLabel("", font: Theme.Font.mono(Theme.Review.countSize), color: Theme.Color.del)
        gap = nil
        addedCount = added
        removedCount = removed
        super.init(frame: .zero)
        finishInit()
    }

    /// Card A915. The web's `Counts` (305): the row's face at `metaSize`
    /// with figures of one width, "+12" in green, "−3" in red `countGap`
    /// after it. The text of the second label stays `DiffCount.removedText`;
    /// it is drawn with the minus sign of the web.
    init(webAdded added: UInt64, removed: UInt64) {
        addedField = shellLabel("", font: Theme.Review.metaFont, color: Theme.Review.green)
        let minus = TypesetLabel.make("", font: Theme.Review.metaFont, color: Theme.Review.red)
        minus.shown = { $0.replacingOccurrences(of: "-", with: "\u{2212}") }
        removedField = minus
        gap = Theme.Review.countGap
        addedCount = added
        removedCount = removed
        super.init(frame: .zero)
        finishInit()
    }

    private func finishInit() {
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
            width: addedSize.width + (gap ?? spaceWidth) + removedSize.width,
            height: max(addedSize.height, removedSize.height))
    }

    public override func layout() {
        super.layout()
        let addedSize = fittedSize(addedField)
        let removedSize = fittedSize(removedField)
        let height = max(addedSize.height, removedSize.height)
        addedField.frame = NSRect(x: 0, y: 0, width: addedSize.width, height: height)
        removedField.frame = NSRect(x: addedSize.width + (gap ?? spaceWidth), y: 0, width: removedSize.width, height: height)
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
/// `model.emptyText` as the web's `Quiet` (`quietLabel`, `placeQuiet`), and
/// nothing else shows.
///
/// **The layout** with files (card A915, the web's `ChangesPanel` and
/// `Diff`, `Theme.Review`), from the top:
///
/// 1. **The list of files**, `listInset` from each side: one row for each
///    file, `changeRowHeight` high, in a scroll view with no scroller
///    shown. The list is as high as its rows, and at most
///    `changeListMaxShare` of the height of the view: then it scrolls. A
///    row is a button (an `NSControl`) with the identifier
///    `ChangesID.file(path)` and corners of `rowRadius`: `hover` behind
///    the row of `model.selectedPath`, `hoverWash` under the pointer, else
///    nothing. A click sends `.select(path)`. From the left, `rowPaddingX`
///    from the edge and `rowGap` apart:
///    - the web's `FileGlyph` of the file, `glyph` wide, in the web's `mute`;
///    - the name (after the last "/") in `Theme.Font.ui(textSize)`: `text`
///      when selected, else `soft`, and for a deleted file the web's `mute`
///      with a line through it;
///    - the folder (the path before the last "/", empty at the top) in
///      `Theme.Font.ui(metaSize)`, the web's `mute`, cut with "…". For a
///      rename it reads "from <old name>" when the folder stayed, else
///      "from <old folder>". The name is never cut before the folder is.
///
///    At the right, `rowPaddingX` from the edge: a `DiffCountView` (the
///    web's `Counts`) with the identifier `ChangesID.counts(path)` and the
///    counts of the file. A binary file has there "Binary", a file moved
///    with no change "Moved", in `metaFont`, the web's `mute`, in a label
///    with the same identifier.
/// 2. With a note: the label `ChangesID.note`, `noteHeight` high, at
///    `listInset` + `rowPaddingX` from the left, `Theme.Font.ui(metaSize)`,
///    the web's `mute`, cut with "…".
/// 3. `changeListBottom`, then, only while the list scrolls, a line of 1
///    in `line` over the whole width.
/// 4. **The diff**, down to the bottom, on `bg`: an `NSTableView` with the
///    identifier `ChangesID.diff` in a scroll view (no border, scrollers
///    of the overlay style, both directions), its right `fade` dissolving.
///    One column, no head, no grid, no space between rows, no selection
///    highlight of AppKit. One row for each entry of `model.diffRows`;
///    only the rows on the screen have a view. `diffBottom` of empty space
///    is under the last row. The column is as wide as the widest row, and
///    at least as wide as the view: long lines scroll sideways and never
///    wrap. The code is `Theme.Font.mono(codeSize)`. The view of a row has
///    the identifier `ChangesID.diffRow(index)`:
///    - **A hunk row** is the place of the hunk (`DiffRowView.place`: its
///      head with no "@@ … @@", or "From line <n>") in the web's `mute`,
///      `placeLeft` from the left, on a line of `lineHeight`, with
///      `placeBelow` under it and `placeAbove` above it after a hunk.
///    - **A line row** is `lineHeight` high. From the left: one number (the
///      new side's, the old side's for a removed line) in a column of
///      `numberWidth`, right aligned, in the web's `faint`, or in the
///      line's green or red at `toneAlpha`; the mark in a column of
///      `signWidth`: "+" in the web's green, "−" in its red, nothing for a
///      line of context; the code in the colors of the editor (card
///      A2208: the code colors in front, plain text in their plain color);
///      `codeRight`. An added line has `addWash` behind the whole row, a
///      removed line `delWash`. A tab of the text is drawn as four spaces.
///    - **A note row** (`DiffLine.Kind.note`) is `lineHeight` high: "\"
///      and a space and the text of the note, in the web's `faint`, where
///      the code of a line starts.
///
///    A click on a row does what `activateDiffRow` does.
/// 5. **The note of the diff**: a label with the identifier
///    `ChangesID.diffNote`, `Theme.Font.ui(noteSize)`, the web's `mute`,
///    `placeLeft` from the left. While `hunks` is empty it stands
///    `noteTop` under the list. With hunks it is a bar of `noteHeight` at
///    the bottom of the view, with a line of 1 in `line` above it. With an
///    empty note it is hidden.
@MainActor
public final class ChangesDrawerView: NSView {
    private var storedModel: ChangesDrawerModel
    private var cachedRows: [DiffRow] = []

    private let listScroll = NSScrollView()
    private let listContent = FlippedView()
    private let noteLabel = shellLabel("", font: Theme.Font.ui(Theme.Review.metaSize), color: Theme.Review.mute)
    private let rule = shellLine()
    private let diffScroll = NSScrollView()
    private let table = NSTableView()
    private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("changes.column"))
    private let diffNoteRule = shellLine()
    private let diffNoteLabel = shellLabel("", font: Theme.Font.ui(Theme.Review.noteSize), color: Theme.Review.mute)
    private let fileNote = WorkspaceDiffHeading()
    private let emptyLabel = shellLabel("", font: Theme.Font.ui(Theme.Review.quietTitleSize), color: Theme.Color.soft)
    private let fade = DiffFadeView()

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

        column.resizingMask = []
        table.addTableColumn(column)
        table.style = .plain
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.headerView = nil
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
        fileNote.identifier = .init("changes.context")
        addSubview(fileNote)
        addSubview(diffNoteRule)
        addSubview(diffNoteLabel)

        emptyLabel.identifier = NSUserInterfaceItemIdentifier(ChangesID.empty)
        emptyLabel.alignment = .center
        addSubview(emptyLabel)

        wearTheWebsLook()
        NotificationCenter.default.addObserver(self, selector: #selector(diffLayoutChanged), name: AppearanceSettings.layoutDidChange, object: nil)
        apply(storedModel)
    }

    @objc private func diffLayoutChanged() {
        applyColors()
    }

    /// Card A915. The web's `ChangesPanel` and `Diff`: the notes in its
    /// sizes and `mute`, the diff in the editor's size with no space above
    /// it, its right end dissolving, and the empty text as its `Quiet`.
    private func wearTheWebsLook() {
        let look = Theme.Review.self
        quietLabel(emptyLabel, detail: false)
        diffScroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: look.diffBottom, right: 0)
        table.rowHeight = look.lineHeight
        // Over the code and under the scrollers, which stay in sight.
        diffScroll.addSubview(fade, positioned: .above, relativeTo: diffScroll.contentView)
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
        for label in [noteLabel, diffNoteLabel] { label.textColor = Theme.Review.mute }
        emptyLabel.textColor = Theme.Color.soft
        fade.needsDisplay = true
        for line in [rule, diffNoteRule] { line.layer?.backgroundColor = Theme.Color.line.cgColor }
        diffScroll.backgroundColor = Theme.Color.bg
        fileNote.show(storedModel.fileNote)
        rebuildFileRows()
        table.reloadData()
        needsLayout = true
    }

    /// Card A915. The layout of the web's `ChangesPanel` (938): the list
    /// `px-2 pb-2.5`, at most `changeListMaxShare` of the height, with a
    /// line under it only when it scrolls; the diff under it, down to the
    /// bottom; a note in place of the diff `px-5 pt-2`, at the left.
    public override func layout() {
        super.layout()
        let look = Theme.Review.self
        let width = bounds.width
        let height = bounds.height
        let contentWidth = max(0, width - 2 * look.listInset)

        let rowsHeight = CGFloat(storedModel.files.count) * look.changeRowHeight
        let listHeight = min(rowsHeight, (height * look.changeListMaxShare).rounded())
        listScroll.frame = NSRect(x: look.listInset, y: 0, width: contentWidth, height: listHeight)
        listContent.frame = NSRect(x: 0, y: 0, width: contentWidth, height: max(rowsHeight, listHeight))
        for (index, row) in listContent.subviews.enumerated() {
            row.frame = NSRect(x: 0, y: CGFloat(index) * look.changeRowHeight, width: contentWidth, height: look.changeRowHeight)
        }

        var y = listHeight
        if !storedModel.note.isEmpty {
            noteLabel.frame = NSRect(x: look.listInset + look.rowPaddingX, y: y, width: max(0, contentWidth - look.rowPaddingX), height: Theme.Review.noteHeight)
            y += Theme.Review.noteHeight
        }
        y += look.changeListBottom
        let scrolls = rowsHeight > listHeight + 0.5
        rule.isHidden = storedModel.files.isEmpty || !scrolls
        rule.frame = NSRect(x: 0, y: y, width: width, height: 1)
        if scrolls { y += 1 }

        updateColumnWidth()

        let bar = !storedModel.hunks.isEmpty && !storedModel.diffNote.isEmpty ? Theme.Review.noteHeight : 0
        y += fileNote.place(top: y, width: width, available: height - y - bar - look.noteHeight)
        diffScroll.frame = NSRect(x: 0, y: y, width: width, height: max(0, height - y - bar))
        fade.frame = NSRect(x: max(0, width - look.fade), y: 0, width: min(look.fade, width), height: diffScroll.frame.height)
        fade.isHidden = storedModel.hunks.isEmpty

        if !storedModel.diffNote.isEmpty {
            diffNoteLabel.alignment = .left
            if storedModel.hunks.isEmpty {
                let box = NSRect(x: look.placeLeft, y: y + look.noteTop, width: max(0, width - 2 * look.placeLeft),
                                 height: max(0, height - y - look.noteTop))
                let needed = ceil(diffNoteLabel.cell?.cellSize(forBounds: box).height ?? look.noteHeight)
                diffNoteLabel.frame = NSRect(x: box.minX, y: box.minY, width: box.width, height: min(needed, box.height))
            } else {
                diffNoteLabel.frame = NSRect(x: look.placeLeft, y: height - bar, width: max(0, width - 2 * look.placeLeft), height: bar)
            }
        }
        diffNoteRule.frame = NSRect(x: 0, y: height - bar - 1, width: width, height: 1)

        placeQuiet(title: emptyLabel, in: bounds)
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
        let sameSelection = newModel.selectedPath?.utf8.elementsEqual((storedModel.selectedPath ?? "").utf8) ?? (storedModel.selectedPath == nil)
        let origin = diffScroll.contentView.bounds.origin
        storedModel = newModel
        cachedRows = newModel.diffRows
        rebuildFileRows()
        noteLabel.stringValue = newModel.note
        fileNote.show(newModel.fileNote)
        diffNoteLabel.maximumNumberOfLines = newModel.hunks.isEmpty ? 0 : 1
        diffNoteLabel.lineBreakMode = newModel.hunks.isEmpty ? .byWordWrapping : .byTruncatingTail
        diffNoteLabel.toolTip = newModel.diffNote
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
            button.configure(file: file, selected: storedModel.selectedPath?.utf8.elementsEqual(file.path.utf8) == true,
                             separated: AppearanceSettings.current.layout == .notion && index < storedModel.files.count - 1)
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
    /// Card A915: the place of a hunk from `placeLeft`, a line after its
    /// number and its mark, and `codeRight` after the text.
    private func rowWidth(_ row: DiffRow) -> CGFloat {
        let look = Theme.Review.self
        let text: String
        let start: CGFloat
        switch row {
        case .hunk(let header, let newStart):
            text = DiffRowView.place(header, newStart: newStart)
            start = look.placeLeft
        case .line(let line, _):
            text = line.kind == .note ? "\\ " + line.text : line.text
            start = look.numberWidth + look.signWidth
        }
        let characters = text.contains("\t") ? text.replacingOccurrences(of: "\t", with: "    ").count : text.count
        return start + CGFloat(characters) * Self.characterWidth + look.codeRight
    }

    private static let characterWidth: CGFloat =
        ("0" as NSString).size(withAttributes: [.font: Theme.Font.mono(Theme.Review.codeSize)]).width

    /// Gives the rows on the screen their views, and only them.
    private func fillVisibleRows() {
        let range = table.rows(in: table.visibleRect)
        guard range.location != NSNotFound else { return }
        for row in range.location..<(range.location + range.length) {
            guard row >= 0, row < cachedRows.count else { continue }
            // A long code line can keep the table wider than the pane on
            // either side of a resize. Use the actual drawer for headings.
            if let view = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? DiffRowView,
               case .hunk = cachedRows[row], view.compact != compact {
                view.configure(cachedRows[row], compact: compact)
            }
        }
    }

    private var compact: Bool { bounds.width < Theme.Metric.drawerWidth }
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
        view.configure(cachedRows[row], compact: compact, language: storedModel.selectedPath.flatMap { CodeLanguage.of(path: $0) })
        view.identifier = NSUserInterfaceItemIdentifier(ChangesID.diffRow(row))
        return view
    }

    /// The height of the row at this place: a hunk head is taller.
    private func height(of row: Int) -> CGFloat {
        // Card A915. The place of a hunk: 6 under it, and 16 above it after a hunk.
        let look = Theme.Review.self
        guard row >= 0, row < cachedRows.count, case .hunk = cachedRows[row] else { return look.lineHeight }
        return (row == 0 ? 0 : look.placeAbove) + look.lineHeight + look.placeBelow
    }
}

/// One row of the list of changed files: a button with the icon, the name,
/// the folder and the counts.
@MainActor
private final class ChangeRowButton: ShellButton {
    private let nameField = shellLabel("", font: Theme.Font.ui(Theme.Review.textSize), color: Theme.Color.text)
    private let dirField = shellLabel("", font: Theme.Font.ui(Theme.Review.metaSize), color: Theme.Color.mute)
    private let binaryField = shellLabel("", font: Theme.Review.metaFont, color: Theme.Color.mute)
    private var countsView: DiffCountView?
    private var countsHost: NSView?
    private var separator: NSView?
    private var isSelected = false
    private var isHovered = false
    private var tracking: NSTrackingArea?
    /// Card A915. The web's row (941): its glyph in place of a symbol.
    private let glyphView = ReviewGlyphView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.cornerRadius = Theme.Review.rowRadius
        addSubview(glyphView)
        addSubview(nameField)
        addSubview(dirField)
    }

    func configure(file: ChangedFile, selected: Bool, separated: Bool) {
        identifier = NSUserInterfaceItemIdentifier(ChangesID.file(file.path))
        isSelected = selected
        configureTheWebsWay(file)
        separator?.removeFromSuperview()
        separator = separated ? shellLine() : nil
        if let separator {
            separator.identifier = .init("changes.separator")
            separator.setAccessibilityElement(false)
            addSubview(separator)
        }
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
        // The web's: the selected file on `press`, another under the pointer on `tint`.
        layer?.backgroundColor = (isSelected ? Theme.Color.hover : (isHovered ? Theme.Color.hoverWash : nil))?.cgColor
    }

    /// Card A915. The web's row (941 to 972): the glyph in `mute`; the name
    /// in `text` when selected, else `soft` (a deleted one in `mute`, struck
    /// through); the folder at 12 in `mute`, or where a moved file came
    /// from; at the right the counts, or "Binary", or "Moved".
    private func configureTheWebsWay(_ file: ChangedFile) {
        let look = Theme.Review.self
        let name = file.name
        let folder = file.folder
        glyphView.glyph = ReviewGlyph.file(name)
        glyphView.color = look.mute
        let nameColor = file.status == .deleted ? look.mute : (isSelected ? Theme.Color.text : Theme.Color.soft)
        var attributes: [NSAttributedString.Key: Any] = [.font: Theme.Font.ui(look.textSize), .foregroundColor: nameColor]
        if file.status == .deleted { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        nameField.attributedStringValue = NSAttributedString(string: name, attributes: attributes)
        nameField.lineBreakMode = .byTruncatingTail
        if file.status == .renamed, !file.oldPath.isEmpty {
            // As the web says it: the old name when the folder stayed, else the old folder.
            let oldFolder = (file.oldPath as NSString).deletingLastPathComponent
            dirField.stringValue = "from " + (oldFolder.isEmpty || oldFolder == folder ? (file.oldPath as NSString).lastPathComponent : oldFolder)
        } else {
            dirField.stringValue = folder
        }
        dirField.textColor = look.mute

        countsHost?.removeFromSuperview()
        countsView = nil
        let moved = file.status == .renamed && (file.added ?? 0) == 0 && (file.removed ?? 0) == 0
        if file.binary || moved {
            binaryField.stringValue = file.binary ? "Binary" : "Moved"
            binaryField.textColor = look.mute
            binaryField.identifier = NSUserInterfaceItemIdentifier(ChangesID.counts(file.path))
            countsHost = binaryField
        } else {
            let view = DiffCountView(webAdded: UInt64(file.added ?? 0), removed: UInt64(file.removed ?? 0))
            view.identifier = NSUserInterfaceItemIdentifier(ChangesID.counts(file.path))
            countsView = view
            countsHost = view
        }
        if let countsHost { addSubview(countsHost) }
        updateBackground()
        needsLayout = true
    }

    /// Card A915. `px-3 gap-2`: the glyph, the name, the folder taking the
    /// room that is left, the counts at the right. The name is cut only
    /// when the folder has no room left.
    override func layout() {
        super.layout()
        let look = Theme.Review.self
        let width = bounds.width
        let height = bounds.height
        var x = look.rowPaddingX
        separator?.frame = NSRect(x: 0, y: height - Theme.Bar.rule, width: width, height: Theme.Bar.rule)
        glyphView.frame = NSRect(x: x, y: ((height - look.glyph) / 2).rounded(), width: look.glyph, height: look.glyph)
        x += look.glyph + look.rowGap

        var right = width - look.rowPaddingX
        if let countsHost {
            let size = countsHost is DiffCountView ? countsHost.intrinsicContentSize : fittedSize(binaryField)
            countsHost.frame = NSRect(x: right - size.width, y: ((height - size.height) / 2).rounded(), width: size.width, height: size.height)
            right -= size.width + look.rowGap
        }

        let nameSize = fittedSize(nameField)
        nameField.frame = NSRect(x: x, y: ((height - nameSize.height) / 2).rounded(), width: min(nameSize.width, max(0, right - x)), height: nameSize.height)
        x = nameField.frame.maxX + look.rowGap
        let dirSize = fittedSize(dirField)
        // The folder sits on the name's base line: its face is a point smaller.
        dirField.frame = NSRect(x: x, y: nameField.frame.minY + 1, width: max(0, right - x), height: dirSize.height)
    }

}

/// One row of the diff: the head line of a hunk, a line with its two line
/// numbers and its sign, or a note.
@MainActor
private final class DiffRowView: FlippedView {
    /// Card A915. The web's row: one column of numbers, the editor's size.
    private let font = Theme.Font.mono(Theme.Review.codeSize)
    private let newField: NSTextField
    private let signField: NSTextField
    private let textField: NSTextField
    private var isHunk = false
    private(set) var compact = false

    override init(frame frameRect: NSRect) {
        newField = shellLabel("", font: font, color: Theme.Color.faint)
        signField = shellLabel("", font: font, color: Theme.Color.soft)
        textField = shellLabel("", font: font, color: Theme.Color.soft)
        super.init(frame: frameRect)
        wantsLayer = true
        newField.alignment = .right
        signField.alignment = .center
        addSubview(newField)
        addSubview(signField)
        addSubview(textField)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DiffRowView is made in code")
    }

    /// The name of a hunk's place, as the web writes it (1001): the head
    /// with no "@@ … @@", or "From line <n>" when nothing follows it.
    static func place(_ header: String, newStart: Int) -> String {
        guard header.hasPrefix("@@"), let close = header.range(of: "@@", range: header.index(header.startIndex, offsetBy: 2)..<header.endIndex) else {
            return header
        }
        let rest = header[close.upperBound...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? "From line \(newStart)" : rest
    }

    /// `language`: the one of the file, for the web's colors of the code.
    /// Card A915. The web's line (1021 to 1044): the place of a hunk in
    /// `mute`; a line's number (the new one, the old one for a removed
    /// line) in `faint`, or in the line's green or red at 60 percent; its
    /// mark "+" or "−" in that color; the code in the colors of the editor;
    /// an added line on the green wash, a removed one on the red.
    func configure(_ row: DiffRow, compact: Bool, language: CodeLanguage? = nil) {
        self.compact = compact
        let look = Theme.Review.self
        textField.font = font
        switch row {
        case .hunk(let header, let newStart):
            isHunk = true
            newField.stringValue = ""
            signField.stringValue = ""
            let place = Self.place(header, newStart: newStart)
            if AppearanceSettings.current.layout == .notion, header.hasPrefix("@@ -"),
               let location = WorkspaceDiffHeading.location(place, compact: compact) {
                textField.attributedStringValue = location
            } else {
                textField.stringValue = place
                textField.textColor = look.mute
            }
            layer?.backgroundColor = nil
            toolTip = "Open at line \(newStart)"
        case .line(let line, let target):
            isHunk = false
            // As the web's title of a line (1051): where a click opens the file.
            toolTip = target.map { "Open at line \($0)" }
            let tone: NSColor? = line.kind == .added ? look.green : (line.kind == .removed ? look.red : nil)
            newField.stringValue = line.kind == .note ? "" : (line.newLine ?? line.oldLine).map(String.init) ?? ""
            newField.textColor = tone?.withAlphaComponent(look.toneAlpha) ?? look.faint
            signField.stringValue = line.kind == .added ? "+" : (line.kind == .removed ? "\u{2212}" : "")
            signField.textColor = tone ?? look.faint
            layer?.backgroundColor = (line.kind == .added ? look.addWash : (line.kind == .removed ? look.delWash : nil))?.cgColor
            if line.kind == .note {
                textField.stringValue = "\\ " + line.text
                textField.textColor = look.faint
            } else {
                let text = line.text.contains("\t") ? line.text.replacingOccurrences(of: "\t", with: "    ") : line.text
                textField.attributedStringValue = Self.colored(text, language: language, font: font)
            }
        }
    }

    /// The code of a line in the colors of the editor: card A2208, the code
    /// colors in front, its plain text in their plain color, as the web's
    /// `CodeLine` (`shared/parts.tsx` 401).
    private static func colored(_ text: String, language: CodeLanguage?, font: NSFont) -> NSAttributedString {
        let code = Theme.style.code
        let string = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: Theme.Code.fg])
        let length = string.length
        let rules = SyntaxRules.spans(text, language: language)
        let highlights = code.highlights(in: text, language: language, rules: rules)
        if let color = code.custom[.functions]?.color() {
            for call in highlights.functions {
                string.addAttribute(.foregroundColor, value: color, range: NSRange(call))
            }
        }
        for span in highlights.kinds where span.start >= 0 && span.start + span.length <= length {
            string.addAttribute(.foregroundColor, value: code[span.kind].color(), range: NSRange(location: span.start, length: span.length))
        }
        return string
    }

    /// The height of one line of the code's face in a label, to centre it in its row.
    private static let textHeight: CGFloat = fittedSize(shellLabel("0", font: Theme.Font.mono(Theme.Review.codeSize), color: .clear)).height

    override func layout() {
        super.layout()
        let look = Theme.Review.self
        let width = bounds.width
        let height = bounds.height
        let text = Self.textHeight
        if isHunk {
            // The place sits in the line of `lineHeight` above its space of `placeBelow`.
            let band = height - look.placeBelow - look.lineHeight
            textField.frame = NSRect(
                x: look.placeLeft, y: band + ((look.lineHeight - text) / 2).rounded(), width: max(0, width - look.placeLeft - look.codeRight), height: text)
            return
        }
        let y = ((height - text) / 2).rounded()
        newField.frame = NSRect(x: 0, y: y, width: look.numberWidth, height: text)
        signField.frame = NSRect(x: look.numberWidth, y: y, width: look.signWidth, height: text)
        let codeX = look.numberWidth + look.signWidth
        textField.frame = NSRect(x: codeX, y: y, width: max(0, width - codeX - look.codeRight), height: text)
    }
}

// MARK: - Card A915: the web's parts, shared by Changes, Files and Checks

/// The line icons of the web's panels, as Lucide draws them on a 24-point
/// grid (`FileGlyph` 317, the chevron of `Tree`, the marks of
/// `ChecksPanel`, the icon of the search field). Drawn in a flipped view.
enum ReviewGlyph {
    /// `file-code`, `braces` and `file-text`: the three faces of `FileGlyph`.
    case code, braces, text
    case chevronRight, chevronDown, search
    case check, cross, circleMinus
    /// A changed file's mark in the tree: a round dot, filled.
    case dot

    /// `FileGlyph`'s choice: `braces` for ".json", `file-text` for ".md"
    /// and ".txt", else `file-code`.
    static func file(_ name: String) -> ReviewGlyph {
        name.hasSuffix(".json") ? .braces : (name.hasSuffix(".md") || name.hasSuffix(".txt")) ? .text : .code
    }

    @MainActor
    func draw(in box: CGRect, size: CGFloat, stroke: CGFloat, color: NSColor) {
        if self == .code {
            // The dock's tab draws the same `file-code`, with the web's line of 1.5.
            DockGlyph.file.draw(in: box, size: size, color: color)
            return
        }
        let scale = size / 24
        let origin = CGPoint(x: box.midX - size / 2, y: box.midY - size / 2)
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * scale, y: origin.y + y * scale) }
        // A quarter of a circle from `a` to `b` around `c`, as a curve.
        func quarter(_ path: NSBezierPath, to b: CGPoint, around c: CGPoint) {
            let a = path.currentPoint
            let k: CGFloat = 0.5523
            path.curve(
                to: b, controlPoint1: CGPoint(x: a.x + k * (b.x - c.x), y: a.y + k * (b.y - c.y)),
                controlPoint2: CGPoint(x: b.x + k * (a.x - c.x), y: b.y + k * (a.y - c.y)))
        }
        let path = NSBezierPath()
        switch self {
        case .code:
            return
        case .braces:
            // `M8 3H7a2 2 0 0 0-2 2v5a2 2 0 0 1-2 2 2 2 0 0 1 2 2v5c0 1.1.9 2 2 2h1`
            path.move(to: at(8, 3))
            path.line(to: at(7, 3))
            quarter(path, to: at(5, 5), around: at(7, 5))
            path.line(to: at(5, 10))
            quarter(path, to: at(3, 12), around: at(3, 10))
            quarter(path, to: at(5, 14), around: at(3, 14))
            path.line(to: at(5, 19))
            quarter(path, to: at(7, 21), around: at(7, 19))
            path.line(to: at(8, 21))
            // `M16 21h1a2 2 0 0 0 2-2v-5c0-1.1.9-2 2-2a2 2 0 0 1-2-2V5a2 2 0 0 0-2-2h-1`
            path.move(to: at(16, 21))
            path.line(to: at(17, 21))
            quarter(path, to: at(19, 19), around: at(17, 19))
            path.line(to: at(19, 14))
            quarter(path, to: at(21, 12), around: at(21, 14))
            quarter(path, to: at(19, 10), around: at(21, 10))
            path.line(to: at(19, 5))
            quarter(path, to: at(17, 3), around: at(17, 5))
            path.line(to: at(16, 3))
        case .text:
            // The page of `file-code` with its fold, and three lines of text.
            path.move(to: at(6, 22))
            quarter(path, to: at(4, 20), around: at(6, 20))
            path.line(to: at(4, 4))
            quarter(path, to: at(6, 2), around: at(6, 4))
            path.line(to: at(14, 2))
            path.line(to: at(20, 8))
            path.line(to: at(20, 20))
            quarter(path, to: at(18, 22), around: at(18, 20))
            path.close()
            path.move(to: at(14, 2))
            path.line(to: at(14, 7))
            quarter(path, to: at(15, 8), around: at(15, 7))
            path.line(to: at(20, 8))
            for (from, to, y) in [(10, 8, 9), (16, 8, 13), (16, 8, 17)] as [(CGFloat, CGFloat, CGFloat)] {
                path.move(to: at(from, y))
                path.line(to: at(to, y))
            }
        case .chevronRight:
            path.move(to: at(9, 18))
            path.line(to: at(15, 12))
            path.line(to: at(9, 6))
        case .chevronDown:
            path.move(to: at(6, 9))
            path.line(to: at(12, 15))
            path.line(to: at(18, 9))
        case .search:
            path.appendOval(in: CGRect(origin: at(3, 3), size: CGSize(width: 16 * scale, height: 16 * scale)))
            path.move(to: at(21, 21))
            path.line(to: at(16.7, 16.7))
        case .check:
            path.move(to: at(20, 6))
            path.line(to: at(9, 17))
            path.line(to: at(4, 12))
        case .cross:
            path.move(to: at(18, 6))
            path.line(to: at(6, 18))
            path.move(to: at(6, 6))
            path.line(to: at(18, 18))
        case .circleMinus:
            path.appendOval(in: CGRect(origin: at(2, 2), size: CGSize(width: 20 * scale, height: 20 * scale)))
            path.move(to: at(8, 12))
            path.line(to: at(16, 12))
        case .dot:
            color.setFill()
            NSBezierPath(ovalIn: CGRect(x: box.midX - size / 2, y: box.midY - size / 2, width: size, height: size)).fill()
            return
        }
        path.lineWidth = stroke * scale
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }
}

/// Card A915. A view that draws one `ReviewGlyph` in its middle.
@MainActor
final class ReviewGlyphView: FlippedView {
    var glyph: ReviewGlyph = .code {
        didSet { needsDisplay = true }
    }
    var color: NSColor = Theme.Color.soft {
        didSet { needsDisplay = true }
    }
    /// The side of the glyph, and its line on the grid of 24.
    var size: CGFloat = Theme.Review.glyph
    var stroke: CGFloat = Theme.Review.glyphStroke

    override func draw(_ dirtyRect: NSRect) {
        glyph.draw(in: bounds, size: size, stroke: stroke, color: color)
    }
}

/// Card A915. A label that keeps its text and draws it as the web sets it:
/// `shown` turns the text into the one that the label draws and measures
/// (the minus sign for "-", a capital at the start), as CSS does with its
/// text; `stringValue` stays the label's own text.
@MainActor
final class TypesetLabel: NSTextField {
    override class var cellClass: AnyClass? {
        get { TypesetCell.self }
        set {}
    }

    static func make(_ text: String, font: NSFont, color: NSColor) -> TypesetLabel {
        let field = TypesetLabel(labelWithString: text)
        field.font = font
        field.textColor = color
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        return field
    }

    var shown: ((String) -> String)? {
        get { (cell as? TypesetCell)?.shown }
        set {
            (cell as? TypesetCell)?.shown = newValue
            needsDisplay = true
        }
    }
}

/// The cell of a `TypesetLabel`: what it draws and measures is its text as `shown` sets it.
final class TypesetCell: NSTextFieldCell {
    var shown: ((String) -> String)?

    override var attributedStringValue: NSAttributedString {
        get {
            let value = super.attributedStringValue
            guard let shown else { return value }
            let text = NSMutableAttributedString(attributedString: value)
            text.mutableString.setString(shown(value.string))
            return text
        }
        set { super.attributedStringValue = newValue }
    }

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard shown != nil else {
            super.drawInterior(withFrame: cellFrame, in: controlView)
            return
        }
        attributedStringValue.draw(with: titleRect(forBounds: cellFrame), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    /// The size of the cell for its typeset text: its own size, with the
    /// width that the typeset text adds or takes.
    override func cellSize(forBounds rect: NSRect) -> NSSize {
        let size = super.cellSize(forBounds: rect)
        guard shown != nil else { return size }
        let change = attributedStringValue.size().width - super.attributedStringValue.size().width
        return NSSize(width: size.width + ceil(change), height: size.height)
    }
}

/// Card A915. A label of the web's `Quiet` (1062), centred and wrapped:
/// the title (13 in `soft`) or the line under it (12.5 in `mute`, a line
/// height of 1.5).
@MainActor
func quietLabel(_ field: NSTextField, detail: Bool) {
    let look = Theme.Review.self
    field.font = Theme.Font.ui(detail ? look.quietDetailSize : look.quietTitleSize)
    field.textColor = detail ? look.mute : Theme.Color.soft
    field.alignment = .center
    field.maximumNumberOfLines = 0
    field.lineBreakMode = .byWordWrapping
    field.cell?.wraps = true
    field.cell?.truncatesLastVisibleLine = false
}

/// The text of a `quietLabel` for the line under the title: centred, with
/// the web's line height.
@MainActor
func quietDetailText(_ text: String) -> NSAttributedString {
    let look = Theme.Review.self
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    paragraph.minimumLineHeight = look.quietDetailLineHeight
    paragraph.maximumLineHeight = look.quietDetailLineHeight
    return NSAttributedString(
        string: text, attributes: [.font: Theme.Font.ui(look.quietDetailSize), .foregroundColor: look.mute, .paragraphStyle: paragraph])
}

/// Card A915. Places the web's `Quiet` in `area`: the title, the line under
/// it (when it has text) and a button (when it shows, `buttonWidth` wide),
/// as one block centred in the width and a little above the middle.
@MainActor
func placeQuiet(title: NSTextField, detail: NSTextField? = nil, button: NSView? = nil, buttonWidth: CGFloat = 0, in area: NSRect) {
    let look = Theme.Review.self
    let width = max(0, min(look.quietWidth, area.width - 2 * look.quietSide))
    func height(_ field: NSTextField) -> CGFloat {
        ceil(field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10_000)).height ?? 0)
    }
    let titleHeight = height(title)
    let detailHeight = detail.map { $0.stringValue.isEmpty || $0.isHidden ? 0 : height($0) } ?? 0
    let showsButton = button.map { !$0.isHidden } ?? false
    let block =
        titleHeight + (detailHeight > 0 ? look.quietGap + detailHeight : 0) + (showsButton ? look.buttonTop + look.buttonHeight : 0)
    var y = area.minY + max(look.quietSide, ((area.height - block) * look.quietRise).rounded())
    let x = area.minX + ((area.width - width) / 2).rounded()
    title.frame = NSRect(x: x, y: y, width: width, height: titleHeight)
    y += titleHeight
    if let detail {
        detail.frame = NSRect(x: x, y: y + look.quietGap, width: width, height: detailHeight)
        if detailHeight > 0 { y += look.quietGap + detailHeight }
    }
    if let button, showsButton {
        button.frame = NSRect(
            x: area.minX + ((area.width - buttonWidth) / 2).rounded(), y: y + look.buttonTop, width: buttonWidth, height: look.buttonHeight)
    }
}

/// Card A915. The right end of the diff dissolves into its ground, as the
/// web's mask (1003): the ground at nothing, then at full, over `fade`. It
/// takes no click.
@MainActor
final class DiffFadeView: FlippedView {
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext,
            let gradient = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                colors: [Theme.Color.bg.withAlphaComponent(0).cgColor, Theme.Color.bg.cgColor] as CFArray, locations: [0, 1])
        else { return }
        context.drawLinearGradient(gradient, start: CGPoint(x: bounds.minX, y: 0), end: CGPoint(x: bounds.maxX, y: 0), options: [])
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

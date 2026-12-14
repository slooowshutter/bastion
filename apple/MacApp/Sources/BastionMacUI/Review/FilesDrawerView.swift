import AppKit
import BastionKit

// Card A25a. The body of the Files drawer: the filter, and the tree of the
// files of the workspace (or the list of the filter). Every size, font and
// color is in `Theme.Review` and `Theme.Color`. The rows come from
// `FileTree` (BastionKit). CONTRACTS-6.md 3.2 and 3.5,
// `design/reference/v15-drawer-files.png`.

/// What the Files drawer shows. Its owner (card A35) makes it with `make`.
public struct FilesDrawerModel: Equatable, Sendable {
    /// The rows, from the top down: of `FileTree.rows`, or of
    /// `FileTree.filtered` while the filter has text.
    public var rows: [FileTreeRow] = []
    var folderLabels: [String: String] = [:]
    var isWorkspaceTree = false
    /// The path of the file that is open in the peek or the editor. Its
    /// row is drawn as selected. `nil`: none.
    public var selectedPath: String?
    /// A line under the list, in `mute`. Empty: no line.
    public var note = ""
    /// Shown in place of the list while `rows` is empty.
    public var emptyText = ""

    public init() {}

    /// The model of a list of files.
    ///
    /// - Parameters:
    ///   - items: every entry of `list_files`, all pages together.
    ///   - expanded: the open folders.
    ///   - filter: the text of the filter field.
    ///   - selectedPath: the open file.
    ///   - cut: `FileList.cut` of a page was true.
    ///   - skippedNames: the sum of `FileList.skipped_names` of the pages.
    ///
    /// - `rows`: `FileTree.filtered(items, query: filter)` when the filter
    ///   has a character that is no space, else `FileTree.rows(items,
    ///   expanded: expanded)`.
    /// - `emptyText`: with no item at all: "No files." With items, a
    ///   filter and no row: "No file fits "<filter>"." (the filter with no
    ///   white space at its two ends, between two `"`). Else empty.
    /// - `note`: these sentences, joined with one space, each only when it
    ///   applies: "The list is cut: this folder has too many files."
    ///   (`cut`); "1 name is not valid UTF-8 and is not listed." or "<n>
    ///   names are not valid UTF-8 and are not listed." (`skippedNames`).
    public static func make(items: [FileItem], expanded: Set<String>, filter: String, selectedPath: String?, cut: Bool, skippedNames: Int) -> FilesDrawerModel {
        var model = FilesDrawerModel()
        let hasFilter = filter.contains { !$0.isWhitespace }
        model.rows = hasFilter ? FileTree.filtered(items, query: filter) : FileTree.rows(items, expanded: expanded)
        model.selectedPath = selectedPath
        if items.isEmpty {
            model.emptyText = "No files."
        } else if hasFilter, model.rows.isEmpty {
            model.emptyText = "No file fits \"\(filter.trimmingCharacters(in: .whitespacesAndNewlines))\"."
        }
        var notes: [String] = []
        if cut { notes.append("The list is cut: this folder has too many files.") }
        if skippedNames > 0 {
            notes.append(
                skippedNames == 1
                    ? "1 name is not valid UTF-8 and is not listed."
                    : "\(skippedNames) names are not valid UTF-8 and are not listed.")
        }
        model.note = notes.joined(separator: " ")
        return model
    }
}

/// What the owner did in the Files drawer.
public enum FilesDrawerAction: Equatable, Sendable {
    /// A click on a folder: its path. The owner of the view opens or
    /// closes it and gives a new model.
    case toggleFolder(String)
    /// A click on a file, a link or a submodule row: its path.
    case open(String)
    /// The text of the filter changed by the hand of the owner. The whole
    /// new text.
    case filterChanged(String)
}

/// The identifiers of the views of the Files drawer.
public enum FilesID {
    /// The text field of the filter.
    public static let filter = "files.filter"
    /// The `NSTableView` of the rows.
    public static let table = "files.table"
    /// The view of a row, the label of its name, the label of its folder
    /// (the list of the filter) and the label of its mark, by the `id` of
    /// the row.
    public static func row(_ id: String) -> String { "files.row.\(id)" }
    public static func name(_ id: String) -> String { "files.name.\(id)" }
    public static func dir(_ id: String) -> String { "files.dir.\(id)" }
    public static func mark(_ id: String) -> String { "files.mark.\(id)" }
    /// The label of `model.note`.
    public static let note = "files.note"
    /// The label of `model.emptyText`.
    public static let empty = "files.empty"
}

/// The body of the Files drawer. The shell draws the drawer around it (the
/// head with "Files" and the name of the project): this view draws nothing
/// behind itself.
///
/// The view is "dumb" except for the text of its filter: that text is the
/// one state that it keeps. A click sends an action through `onAction` and
/// changes nothing: an open folder, the selected row and the rows are in
/// the model. The view lays out with no window on the screen. A label of
/// one line is as wide as its `fittingSize` (its `intrinsicContentSize` is
/// some points too narrow), or it cuts its text with "…".
///
/// **The layout** (card A915, the web's `FilesPanel`, `Theme.Review`), from
/// the top:
/// 1. The filter, `filterInset` from each side: `filterHeight` high,
///    `raised` behind, corners of `filterRadius`. Inside, `filterPaddingX`
///    from the left: the web's search glyph of `filterIcon` in `mute`,
///    `filterGap`, and a text field with the identifier `FilesID.filter`
///    up to `filterPaddingX` from the right: no border, no background, no
///    focus ring, `Theme.Font.ui(filterTextSize)` in `text`, the
///    placeholder "Filter files" in the web's `mute`. Then `filterBottom`.
/// 2. The list, `listInset` from each side: an `NSTableView` with the
///    identifier `FilesID.table` in a scroll view (no border, no
///    background, the vertical scroller of the overlay style), down to the
///    note or to the bottom. One column, no head, no grid, a row height of
///    `treeRowHeight`, no space between rows, no selection highlight of
///    AppKit. It has one row for each entry of `model.rows`: a table of
///    200,000 rows makes only the views of the rows on the screen. Under
///    the last row the scroll view has `treeBottom` of empty space.
/// 3. With a note: a label with the identifier `FilesID.note`, `noteHeight`
///    high, `rowPaddingX` in from the list, `Theme.Font.ui(metaSize)` in
///    the web's `mute`, cut with "…".
///
/// While `model.rows` is empty, the list is hidden and a label with the
/// identifier `FilesID.empty` shows `model.emptyText` as the web's `Quiet`
/// (`quietLabel`, `placeQuiet`), in the room under the filter. With rows
/// that label is hidden.
///
/// **A row** is a view with the identifier `FilesID.row(id)`, as wide as
/// the list, with corners of `rowRadius`. `hover` is behind it when its
/// `id` is `model.selectedPath`, else `hoverWash` while the pointer is over
/// it, else nothing. From the left, each part centered in the height:
/// 1. `treeIndentBase` + `depth` times `treeIndentStep` of space.
/// 2. For a folder, Lucide's chevron of `chevron` (right when closed, down
///    when open); for a file, the web's `FileGlyph` of `glyph`; for a link
///    or a submodule, the SF Symbol `arrow.up.right.square` or
///    `shippingbox`; all in the web's `mute`.
/// 3. `rowGap`, then the name: a label with the identifier
///    `FilesID.name(id)`, `Theme.Font.ui(textSize)`, cut with "…": a
///    folder's in `soft` (`text` under the pointer), a file's in
///    `color(for:)` of its state (`text` when it is the selected one).
/// 4. In the list of the filter (`dir` is not empty): `rowGap`, then the
///    label `FilesID.dir(id)` with `dir`, `Theme.Font.ui(metaSize)`, the
///    web's `mute`, cut with "…". The name is never cut before the folder is.
/// 5. At the right end, `rowPaddingX` from the edge, for a changed file: a
///    dot of `markDot` in `color(for:)` of its state, with the identifier
///    `FilesID.mark(id)` and the state as its tooltip and accessibility
///    label. With an empty mark there is no dot.
///
/// **A click** on a row does what `activate(row:)` does.
///
/// **The filter.** Every change of its text by the owner sends
/// `.filterChanged` with the whole new text, one time for each new text.
/// The view hears a change two ways, and both count: the notification
/// `NSControl.textDidChangeNotification` of the field (each key), and the
/// `action` of the field (Return). The view filters nothing itself: its
/// owner gives a new model.
@MainActor
public final class FilesDrawerView: NSView {
    private var storedModel: FilesDrawerModel
    private var sentFilter = ""
    private var hoveredID: String?

    private let filterBox = FlippedView()
    private let filterField = NSTextField()
    private let scroll = NSScrollView()
    private let table = NSTableView()
    private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("files.column"))
    private let noteLabel = shellLabel("", font: Theme.Font.ui(Theme.Review.metaSize), color: Theme.Color.mute)
    private let emptyLabel = shellLabel("", font: Theme.Font.ui(Theme.Review.quietTitleSize), color: Theme.Color.soft)
    private let searchGlyph = ReviewGlyphView()

    /// What the view shows. A new value never sends an action and never
    /// changes the text of the filter. A new value keeps the place of the
    /// scroll: the table is reloaded, not made again.
    public var model: FilesDrawerModel {
        get { storedModel }
        set { apply(newValue) }
    }

    public var onAction: (@MainActor (FilesDrawerAction) -> Void)?

    public init(model: FilesDrawerModel) {
        storedModel = model
        super.init(frame: .zero)

        filterBox.wantsLayer = true
        filterBox.layer?.backgroundColor = Theme.Color.raised.cgColor
        addSubview(filterBox)

        filterField.identifier = NSUserInterfaceItemIdentifier(FilesID.filter)
        filterField.isBordered = false
        filterField.isBezeled = false
        filterField.drawsBackground = false
        filterField.isEditable = true
        filterField.isSelectable = true
        filterField.focusRingType = .none
        filterField.font = Theme.Font.ui(Theme.Review.filterTextSize)
        filterField.textColor = Theme.Color.text
        filterField.placeholderString = "Filter files"
        filterField.lineBreakMode = .byTruncatingTail
        filterField.cell?.usesSingleLineMode = true
        filterField.target = self
        filterField.action = #selector(filterTextChanged(_:))
        filterBox.addSubview(filterField)
        NotificationCenter.default.addObserver(self, selector: #selector(filterTextChanged(_:)), name: NSControl.textDidChangeNotification, object: filterField)

        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false

        column.resizingMask = .autoresizingMask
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
        table.identifier = NSUserInterfaceItemIdentifier(FilesID.table)
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(tableClicked(_:))
        scroll.documentView = table
        addSubview(scroll)

        noteLabel.identifier = NSUserInterfaceItemIdentifier(FilesID.note)
        addSubview(noteLabel)
        emptyLabel.identifier = NSUserInterfaceItemIdentifier(FilesID.empty)
        emptyLabel.alignment = .center
        addSubview(emptyLabel)

        NotificationCenter.default.addObserver(
            self, selector: #selector(fileLayoutChanged), name: AppearanceSettings.layoutDidChange, object: nil)
        wearTheWebsLook()
        apply(storedModel)
    }

    /// Card A915. The web's `FilesPanel` (913): the filter as its search
    /// field (1113), the rows of `Tree` (`h-7`), the empty text as its `Quiet`.
    private func wearTheWebsLook() {
        let look = Theme.Review.self
        filterBox.layer?.cornerRadius = look.filterRadius
        searchGlyph.glyph = .search
        searchGlyph.size = look.filterIcon
        searchGlyph.stroke = look.iconStroke
        searchGlyph.color = look.mute
        filterBox.addSubview(searchGlyph)
        filterField.placeholderAttributedString = NSAttributedString(
            string: "Filter files", attributes: [.font: Theme.Font.ui(look.textSize), .foregroundColor: look.mute])
        table.rowHeight = look.treeRowHeight
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: look.treeBottom, right: 0)
        noteLabel.font = Theme.Font.ui(look.metaSize)
        noteLabel.textColor = look.mute
        quietLabel(emptyLabel, detail: false)
        // The web's rows answer the pointer (`hover:bg-[var(--tint)]`).
        scroll.addTrackingArea(
            NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    /// Card A915. The row under the pointer takes `tint`, as the web's.
    public override func mouseMoved(with event: NSEvent) {
        let row = table.row(at: table.convert(event.locationInWindow, from: nil))
        setHover(row >= 0 && row < storedModel.rows.count ? storedModel.rows[row].id : nil)
    }

    public override func mouseExited(with event: NSEvent) {
        setHover(nil)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("FilesDrawerView is made in code")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    public override var isFlipped: Bool { true }

    /// Card A915. The filter `px-3 pb-2`, `h-8` with its icon and text
    /// `px-3 gap-2.5`; the tree `px-2` under it; the note at the bottom.
    public override func layout() {
        super.layout()
        let look = Theme.Review.self
        let width = bounds.width
        let height = bounds.height
        let filterWidth = max(0, width - 2 * look.filterInset)
        filterBox.frame = NSRect(x: look.filterInset, y: 0, width: filterWidth, height: look.filterHeight)
        searchGlyph.frame = NSRect(x: look.filterPaddingX, y: (look.filterHeight - look.filterIcon) / 2, width: look.filterIcon, height: look.filterIcon)
        let fieldX = look.filterPaddingX + look.filterIcon + look.filterGap
        let fieldSize = fittedSize(filterField)
        filterField.frame = NSRect(
            x: fieldX, y: ((look.filterHeight - fieldSize.height) / 2).rounded(), width: max(0, filterWidth - fieldX - look.filterPaddingX),
            height: fieldSize.height)

        let contentWidth = max(0, width - 2 * look.listInset)
        let listTop = look.filterHeight + look.filterBottom
        let hasNote = !storedModel.note.isEmpty
        let listBottom = hasNote ? max(listTop, height - Theme.Review.noteHeight) : height
        scroll.frame = NSRect(x: look.listInset, y: listTop, width: contentWidth, height: max(0, listBottom - listTop))
        if contentWidth > 0 {
            column.width = contentWidth
            table.frame.size.width = contentWidth
        }
        noteLabel.frame = NSRect(
            x: look.listInset + look.rowPaddingX, y: height - Theme.Review.noteHeight, width: max(0, contentWidth - look.rowPaddingX),
            height: Theme.Review.noteHeight)
        placeQuiet(title: emptyLabel, in: NSRect(x: 0, y: listTop, width: width, height: max(0, height - listTop)))
    }

    /// Card A915. The color of a name and of its mark in the web's tree:
    /// a file in `text`; a changed one in its state's color (`modified`
    /// and `renamed` in `amber`, `added` and `untracked` in the web's
    /// green, `deleted` and `conflict` in its red, `ignored` in its `mute`).
    public static func color(for state: FileState) -> NSColor {
        switch state {
        case .clean: Theme.Color.text
        case .modified, .renamed: Theme.Color.amber
        case .added, .untracked: Theme.Review.green
        case .deleted, .conflict: Theme.Review.red
        case .ignored: Theme.Review.mute
        }
    }

    /// What a click on the row at this place of `model.rows` does: a
    /// folder sends `.toggleFolder(id)`, any other row `.open(id)`. A
    /// place outside the rows does nothing. The action of the table calls
    /// it with its `clickedRow`.
    public func activate(row: Int) {
        guard row >= 0, row < storedModel.rows.count else { return }
        let target = storedModel.rows[row]
        onAction?(target.kind == .folder ? .toggleFolder(target.id) : .open(target.id))
    }

    /// Card A908. The colors of `Theme.Color` again, after a change of the
    /// theme: the filter and the labels, and the rows, made again (the
    /// place of the scroll stays).
    func applyColors() {
        let look = Theme.Review.self
        filterBox.layer?.backgroundColor = Theme.Color.raised.cgColor
        filterField.textColor = Theme.Color.text
        searchGlyph.color = look.mute
        filterField.placeholderAttributedString = NSAttributedString(
            string: "Filter files", attributes: [.font: Theme.Font.ui(look.textSize), .foregroundColor: look.mute])
        noteLabel.textColor = look.mute
        emptyLabel.textColor = Theme.Color.soft
        table.reloadData()
    }

    @objc private func fileLayoutChanged() {
        table.reloadData()
        fillVisibleRows()
    }

    /// Puts the keyboard in the filter field (the owner calls it when the
    /// drawer opens).
    public func focusFilter() {
        window?.makeFirstResponder(filterField)
    }

    /// The row under the pointer: its `id`, or `nil` when the pointer left
    /// the list. The view draws `hoverWash` behind it and sends nothing.
    public func setHover(_ id: String?) {
        hoveredID = id
        let range = table.rows(in: table.visibleRect)
        guard range.location != NSNotFound else { return }
        for row in range.location..<(range.location + range.length) {
            guard row >= 0, row < storedModel.rows.count else { continue }
            guard let view = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? FileRowView else { continue }
            view.setHovered(storedModel.rows[row].id == id)
        }
    }

    /// Writes the model into the views, reloads the table and keeps the
    /// place of the scroll. Sends no action.
    private func apply(_ newModel: FilesDrawerModel) {
        storedModel = newModel
        noteLabel.stringValue = newModel.note
        emptyLabel.stringValue = newModel.emptyText
        let origin = scroll.contentView.bounds.origin
        table.reloadData()
        scroll.contentView.scroll(to: origin)
        scroll.reflectScrolledClipView(scroll.contentView)
        // A headless table makes the views of its visible rows only when a
        // scroll or a display asks for them. Give the rows on the screen
        // their views now, so the owner sees the new list at once.
        fillVisibleRows()
        applyVisibility()
        needsLayout = true
    }

    /// Gives the rows on the screen their views, and only them: a table of
    /// 200,000 rows never makes 200,000 views.
    private func fillVisibleRows() {
        let range = table.rows(in: table.visibleRect)
        guard range.location != NSNotFound else { return }
        for row in range.location..<(range.location + range.length) {
            guard row >= 0, row < storedModel.rows.count else { continue }
            _ = table.view(atColumn: 0, row: row, makeIfNecessary: true)
        }
    }

    private func applyVisibility() {
        let hasRows = !storedModel.rows.isEmpty
        scroll.isHidden = !hasRows
        emptyLabel.isHidden = hasRows
        noteLabel.isHidden = storedModel.note.isEmpty
    }

    @objc private func filterTextChanged(_ sender: Any?) {
        let text = filterField.stringValue
        guard text != sentFilter else { return }
        sentFilter = text
        onAction?(.filterChanged(text))
    }

    @objc private func tableClicked(_ sender: Any?) {
        activate(row: table.clickedRow)
    }

}

extension FilesDrawerView: NSTableViewDataSource, NSTableViewDelegate {
    public func numberOfRows(in tableView: NSTableView) -> Int {
        storedModel.rows.count
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < storedModel.rows.count else { return nil }
        var target = storedModel.rows[row]
        if target.kind == .folder, let label = storedModel.folderLabels[target.id] { target.name = label }
        let view = FileRowView(frame: NSRect(x: 0, y: 0, width: tableView.bounds.width, height: tableView.rowHeight))
        view.configure(target, selected: target.id == storedModel.selectedPath, hovered: target.id == hoveredID,
                       notion: storedModel.isWorkspaceTree && AppearanceSettings.current.layout == .notion)
        return view
    }
}

/// One row of the list. Its parts are the chevron, the icon, the name, the
/// folder (in the list of the filter) and the mark, centered in the height.
@MainActor
private final class FileRowView: FlippedView {
    private let iconView = NSImageView()
    private let nameField = shellLabel("", font: Theme.Font.ui(Theme.Review.textSize), color: Theme.Color.soft)
    private let dirField = shellLabel("", font: Theme.Font.ui(Theme.Review.metaSize), color: Theme.Color.mute)

    private var depth = 0
    private var isSelected = false
    /// Card A915. The web's row of `Tree` (867): Lucide's chevron and file
    /// glyphs, and the mark of a changed file as a dot.
    private let glyphView = ReviewGlyphView()
    private let markDot = ReviewGlyphView()
    private var notion = false
    private var caret: NSImageView?
    private var kind = FileTreeRow.Kind.file

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = Theme.Review.rowRadius
        iconView.imageScaling = .scaleProportionallyDown
        addSubview(glyphView)
        addSubview(iconView)
        addSubview(nameField)
        addSubview(dirField)
        addSubview(markDot)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("FileRowView is made in code")
    }

    func configure(_ row: FileTreeRow, selected: Bool, hovered: Bool, notion: Bool) {
        self.notion = notion
        depth = row.depth
        isSelected = selected
        identifier = NSUserInterfaceItemIdentifier(FilesID.row(row.id))
        nameField.identifier = NSUserInterfaceItemIdentifier(FilesID.name(row.id))
        dirField.identifier = NSUserInterfaceItemIdentifier(FilesID.dir(row.id))
        configureTheWebsWay(row, hovered: hovered)
    }

    func setHovered(_ hovered: Bool) {
        // The web's: the open file on `press`, another row under the
        // pointer on `tint`, a folder's name in `text` then.
        layer?.backgroundColor = (isSelected ? Theme.Color.hover : (hovered ? Theme.Color.hoverWash : nil))?.cgColor
        if kind == .folder { nameField.textColor = hovered || notion ? Theme.Color.text : Theme.Color.soft }
    }

    /// Card A915. A folder: its chevron (down when open) in `mute`, its
    /// name in `soft`. A file: its glyph in `mute`, its name in
    /// `FilesDrawerView.color(for:)` (`text` when it is the open one), its folder at 12
    /// in `mute` in the list of the filter, and a changed file's dot at the
    /// right in its state's color, which says the state to a reader.
    private func configureTheWebsWay(_ row: FileTreeRow, hovered: Bool) {
        let look = Theme.Review.self
        kind = row.kind
        nameField.stringValue = row.name
        switch row.kind {
        case .folder:
            glyphView.glyph = row.isOpen ? .chevronDown : .chevronRight
            glyphView.size = look.chevron
            glyphView.stroke = look.iconStroke
            nameField.textColor = Theme.Color.soft
        case .file:
            glyphView.glyph = ReviewGlyph.file(row.name)
            glyphView.size = look.glyph
            glyphView.stroke = look.glyphStroke
            nameField.textColor = isSelected ? Theme.Color.text : FilesDrawerView.color(for: row.state)
        case .link, .submodule:
            nameField.textColor = isSelected ? Theme.Color.text : FilesDrawerView.color(for: row.state)
        }
        glyphView.color = look.mute
        let folder = notion && row.kind == .folder
        if notion {
            toolTip = row.id
            if row.state != .deleted && row.state != .conflict && row.state != .ignored {
                nameField.textColor = Theme.Color.text
            }
        }
        glyphView.isHidden = folder || row.kind == .link || row.kind == .submodule
        iconView.isHidden = !glyphView.isHidden
        if folder {
            let disclosure = NSImageView()
            disclosure.image = image(row.isOpen ? "arrowtriangle.down.fill" : "arrowtriangle.right.fill", size: NotionMetrics.caret)
            disclosure.contentTintColor = Theme.Color.soft
            disclosure.setAccessibilityElement(false)
            addSubview(disclosure)
            caret = disclosure
            iconView.image = image(row.isOpen ? "folder.fill" : "folder", size: look.glyph)
            iconView.contentTintColor = Theme.Color.soft
            iconView.setAccessibilityElement(false)
            nameField.setAccessibilityValue(row.name + (row.isOpen ? ", expanded" : ", collapsed"))
        } else if !iconView.isHidden {
            iconView.image = image(row.kind == .link ? "arrow.up.right.square" : "shippingbox", size: look.filterIcon)
            iconView.contentTintColor = look.mute
        }

        dirField.stringValue = row.dir
        dirField.textColor = look.mute
        dirField.isHidden = row.dir.isEmpty

        markDot.glyph = .dot
        markDot.size = look.markDot
        let quiet = notion && (row.state == .modified || row.state == .renamed)
        markDot.color = quiet ? Theme.Color.soft : FilesDrawerView.color(for: row.state)
        markDot.isHidden = row.state.mark.isEmpty
        markDot.identifier = row.state.mark.isEmpty ? nil : NSUserInterfaceItemIdentifier(FilesID.mark(row.id))
        markDot.toolTip = row.state.mark.isEmpty ? nil : row.state.rawValue.capitalized
        markDot.setAccessibilityElement(!row.state.mark.isEmpty)
        markDot.setAccessibilityRole(.image)
        markDot.setAccessibilityLabel(row.state.rawValue.capitalized)

        setHovered(hovered)
        needsLayout = true
    }

    /// Card A915. `12 + depth × 16` from the left, the glyph, `gap-2`, the
    /// name, the folder; the dot `pr-3` from the right.
    override func layout() {
        super.layout()
        let look = Theme.Review.self
        let height = bounds.height
        let width = bounds.width
        var x = look.treeIndentBase + CGFloat(depth) * look.treeIndentStep
        if notion {
            let slot = NotionMetrics.caretBox
            caret?.frame = NSRect(x: x, y: ((height - slot) / 2).rounded(), width: slot, height: slot)
            x += slot
        }
        let side = kind == .folder && !notion ? look.chevron : look.glyph
        glyphView.frame = NSRect(x: x, y: ((height - side) / 2).rounded(), width: side, height: side)
        let iconHeight = notion && kind == .folder ? look.glyph : look.filterIcon
        iconView.frame = NSRect(x: x, y: ((height - iconHeight) / 2).rounded(), width: look.glyph, height: iconHeight)
        x += side + look.rowGap

        let right = width - look.rowPaddingX
        markDot.frame = NSRect(x: right - look.markDot, y: ((height - look.markDot) / 2).rounded(), width: look.markDot, height: look.markDot)
        let end = markDot.isHidden ? right : right - look.markDot - look.rowGap

        let nameSize = fittedSize(nameField)
        nameField.frame = NSRect(x: x, y: ((height - nameSize.height) / 2).rounded(), width: min(nameSize.width, max(0, end - x)), height: nameSize.height)
        if !dirField.isHidden {
            let dirX = nameField.frame.maxX + look.rowGap
            dirField.frame = NSRect(x: dirX, y: nameField.frame.minY + 1, width: max(0, end - dirX), height: fittedSize(dirField).height)
        }
    }

    private func image(_ name: String, size: CGFloat) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        image?.isTemplate = true
        return image
    }
}

import AppKit
import PitwallKit

// Card A25a. The body of the Files drawer: the filter, and the tree of the
// files of the workspace (or the list of the filter). Every size, font and
// color is in `Theme.Review` and `Theme.Color`. The rows come from
// `FileTree` (PitwallKit). CONTRACTS-6.md 3.2 and 3.5,
// `design/reference/v15-drawer-files.png`.

/// What the Files drawer shows. Its owner (card A35) makes it with `make`.
public struct FilesDrawerModel: Equatable, Sendable {
    /// The rows, from the top down: of `FileTree.rows`, or of
    /// `FileTree.filtered` while the filter has text.
    public var rows: [FileTreeRow] = []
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
        notBuilt("A25a")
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
/// **The layout**, from the top, with `bodyPaddingX` at each side:
/// 1. The filter: `filterHeight` high, `raised` behind, corners of
///    `rowRadius`. Inside, `filterPaddingX` from the left: the SF Symbol
///    `magnifyingglass` of `filterIcon` in `mute`, `filterGap`, and a text
///    field with the identifier `FilesID.filter` up to `filterPaddingX`
///    from the right: no border, no background, no focus ring,
///    `Theme.Font.ui(filterTextSize)` in `text`, the placeholder "Filter
///    files" in `mute`. Then `filterBottom`.
/// 2. The list: an `NSTableView` with the identifier `FilesID.table` in a
///    scroll view (no border, no background, the vertical scroller of the
///    overlay style), down to the note or to the bottom. One column, no
///    head, no grid, a row height of `treeRowHeight`, no space between
///    rows, no selection highlight of AppKit. It has one row for each
///    entry of `model.rows`: a table of 200,000 rows makes only the views
///    of the rows on the screen. Under the last row the scroll view has
///    `bodyPaddingBottom` of empty space.
/// 3. With a note: a label with the identifier `FilesID.note`,
///    `noteHeight` high, `Theme.Font.ui(noteSize)` in `mute`, cut with "…".
///
/// While `model.rows` is empty, the list is hidden and a label with the
/// identifier `FilesID.empty` shows `model.emptyText`, centered, `emptyTop`
/// under the filter, in `Theme.Font.ui(emptySize)`, `mute`. With rows that
/// label is hidden.
///
/// **A row** is a view with the identifier `FilesID.row(id)`, as wide as
/// the list, with corners of `rowRadius`. `hover` is behind it when its
/// `id` is `model.selectedPath`, `hoverWash` while the pointer is over it,
/// else nothing. From the left, each part centered in the height:
/// 1. `treeIndentBase` + `depth` times `treeIndentStep` of space.
/// 2. A place of `treeChevron`: for a folder the SF Symbol `chevron.right`
///    (closed) or `chevron.down` (open) in `faint`; empty for the others.
/// 3. `treeGap`, then an icon of `treeIcon`: for a folder the SF Symbol
///    `folder` in `mute`; for a submodule `shippingbox` in `mute`; for a
///    link `arrow.up.right.square` in `soft`; for a file `doc.text` when
///    its name ends in ".md", `curlybraces` when it ends in ".json", else
///    `doc`, in `soft`.
/// 4. `treeGap`, then the name: a label with the identifier
///    `FilesID.name(id)`, `Theme.Font.ui(treeTextSize)`, cut with "…".
/// 5. In the list of the filter (`dir` is not empty): `treeGap`, then the
///    label `FilesID.dir(id)` with `dir`, `Theme.Font.ui(treeDirSize)`,
///    `mute`, cut with "…". The name is never cut before the folder is.
/// 6. At the right end, `treeRowPaddingRight` from the edge: the label
///    `FilesID.mark(id)` with `state.mark`, `Theme.Font.mono(treeMarkSize)`.
///    With an empty mark there is no such label.
///
/// **The color** of the name and of the mark is `color(for:)` of the state
/// of the row. The name of the selected row is `text`.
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
    /// What the view shows. A new value never sends an action and never
    /// changes the text of the filter. A new value keeps the place of the
    /// scroll: the table is reloaded, not made again.
    public var model: FilesDrawerModel {
        get { notBuilt("A25a") }
        set { notBuilt("A25a") }
    }

    public var onAction: (@MainActor (FilesDrawerAction) -> Void)?

    public init(model: FilesDrawerModel) {
        notBuilt("A25a")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("FilesDrawerView is made in code")
    }

    /// The color of a name and of its mark, by the state of the file:
    /// `clean`: `soft`. `modified` and `renamed`: `amber` (design 15,
    /// line 622). `added` and `untracked`: `add`. `deleted` and
    /// `conflict`: `del`. `ignored`: `mute`. A folder is `clean`.
    public static func color(for state: FileState) -> NSColor {
        notBuilt("A25a")
    }

    /// What a click on the row at this place of `model.rows` does: a
    /// folder sends `.toggleFolder(id)`, any other row `.open(id)`. A
    /// place outside the rows does nothing. The action of the table calls
    /// it with its `clickedRow`.
    public func activate(row: Int) {
        notBuilt("A25a")
    }

    /// Puts the keyboard in the filter field (the owner calls it when the
    /// drawer opens).
    public func focusFilter() {
        notBuilt("A25a")
    }
}

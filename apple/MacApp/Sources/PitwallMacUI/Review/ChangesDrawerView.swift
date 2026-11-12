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
        notBuilt("A27")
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
        notBuilt("A27")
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
    public var added: UInt64 {
        get { notBuilt("A27") }
        set { notBuilt("A27") }
    }

    public var removed: UInt64 {
        get { notBuilt("A27") }
        set { notBuilt("A27") }
    }

    public init(added: UInt64, removed: UInt64) {
        notBuilt("A27")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("DiffCountView is made in code")
    }

    /// The size of the two labels with their space. It changes with the
    /// counts, and the view calls `invalidateIntrinsicContentSize()` then.
    public override var intrinsicContentSize: NSSize { notBuilt("A27") }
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
    /// What the view shows. A new value never sends an action. A new
    /// value with the same `selectedPath` keeps the scroll place of the
    /// diff (the diff is read again every `LIST_POLL_INTERVAL` while the
    /// drawer is open); another selected file starts at the top.
    public var model: ChangesDrawerModel {
        get { notBuilt("A27") }
        set { notBuilt("A27") }
    }

    public var onAction: (@MainActor (ChangesDrawerAction) -> Void)?

    public init(model: ChangesDrawerModel) {
        notBuilt("A27")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ChangesDrawerView is made in code")
    }

    /// What a click on the row at this place of `model.diffRows` does.
    /// With a selected file: a hunk row sends `.openLine(path:
    /// selectedPath, line: newStart)`; a line row with a target sends
    /// `.openLine(path: selectedPath, line: target)`. A row with no
    /// target, a place outside the rows, and a model with no selected
    /// file: nothing. The action of the table calls it with its
    /// `clickedRow`.
    public func activateDiffRow(_ index: Int) {
        notBuilt("A27")
    }
}

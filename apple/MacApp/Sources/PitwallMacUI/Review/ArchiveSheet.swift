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
        notBuilt("A30a")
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
///    `isArchiving` is false; while `isArchiving` it reads "Archiving…".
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

    public var model: ArchiveSheetModel {
        get { notBuilt("A30a") }
        set { notBuilt("A30a") }
    }

    public var onAction: (@MainActor (ArchiveSheetAction) -> Void)?

    public init(model: ArchiveSheetModel) {
        notBuilt("A30a")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ArchiveSheet is made in code")
    }
}

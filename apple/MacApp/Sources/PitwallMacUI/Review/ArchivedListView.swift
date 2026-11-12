import AppKit
import PitwallKit

// Card A30b. The archived workspaces in the open rail, with "Restore" and
// "Delete", and the sheet that deletes one after its name was typed.
// Every size, font and color is in `Theme.Review`, `Theme.Sheet` and
// `Theme.Color`. CONTRACTS-6.md 7.5 and 7.6,
// `design/reference/v15-rail-open.png` (the groups of the list).

/// One archived workspace of the list.
public struct ArchivedRow: Equatable, Sendable, Identifiable {
    public enum State: Equatable, Sendable {
        /// Archived. It can be restored and deleted.
        case archived
        /// A restore runs (the workspace state `RESTORING` with no error).
        case restoring
        /// A delete runs.
        case deleting
        /// The last restore or delete failed. The text says why. Both
        /// buttons are on again (a restore that stopped goes on from its step).
        case failed(String)
    }

    /// The workspace ID.
    public var id: String
    public var name: String
    /// When it was archived, as the row writes it (`dateText`).
    public var date: String
    public var state: State

    public init(id: String, name: String, date: String, state: State = .archived) {
        self.id = id
        self.name = name
        self.date = date
        self.state = state
    }

    /// `Workspace.archived_ms` for a row: the day and the short month
    /// ("12 Nov", the format `d MMM` of a `DateFormatter` with this time
    /// zone and this locale); with the year when it is not the year of
    /// `now` ("12 Nov 2025", `d MMM yyyy`). 0: empty.
    public static func dateText(archivedMs: UInt64, now: Date, timeZone: TimeZone, locale: Locale) -> String {
        notBuilt("A30b")
    }
}

public enum ArchivedListAction: Equatable, Sendable {
    /// "Restore": `restore_workspace` of this workspace.
    case restore(String)
    /// "Delete": the owner of the view shows the delete sheet.
    case delete(String)
}

public enum ArchivedListID {
    /// The head of the group and its count.
    public static let head = "archived.head"
    public static let count = "archived.count"
    /// The row of a workspace, its name, its small text and its two
    /// buttons, by the workspace ID.
    public static func row(_ id: String) -> String { "archived.row.\(id)" }
    public static func name(_ id: String) -> String { "archived.name.\(id)" }
    public static func meta(_ id: String) -> String { "archived.meta.\(id)" }
    public static func restore(_ id: String) -> String { "archived.restore.\(id)" }
    public static func delete(_ id: String) -> String { "archived.delete.\(id)" }
}

/// The group "Archived" of the open rail: a head and one row for each
/// archived workspace. Its owner puts it under the list of workspaces, as
/// wide as the list. The view is "dumb", draws nothing behind itself, and
/// lays out with no window on the screen. With no row it is empty and
/// `preferredHeight` is 0.
///
/// From the top:
/// 1. `groupTop`, then **the head**, `groupHeadHeight` high, with
///    `groupHeadPaddingX` at each side: "Archived" (`ArchivedListID.head`)
///    at the left in `Theme.Font.ui(groupHeadSize, .medium)`, `mute`, and
///    the count of rows (`ArchivedListID.count`) at the right in the same
///    size, `faint`. Then `groupHeadBottom`.
/// 2. **The rows**, each `railRowHeight` high, with corners of `rowRadius`
///    and `hoverWash` behind while the pointer is over it. A row
///    (`ArchivedListID.row(id)`) has `railRowPaddingX` at each side and
///    `railRowGap` between its parts. From the left: a round dot of
///    `railRowDot` in `faint`, and the name (`ArchivedListID.name(id)`,
///    empty: "New workspace") in `Theme.Font.ui(railRowSize)`, `soft`, cut
///    with "…". From the right, in `Theme.Font.ui(railRowMetaSize)`:
///    - `.archived`: "Delete" (`ArchivedListID.delete(id)`, medium, `del`),
///      "Restore" (`ArchivedListID.restore(id)`, medium, `text`), and the
///      date (`ArchivedListID.meta(id)`, `mute`; no label for an empty date).
///    - `.restoring`: only the small text "Restoring…" (`mute`).
///    - `.deleting`: only the small text "Deleting…" (`mute`).
///    - `.failed(text)`: the two buttons, and the text of the failure as
///      the small text, in `del`, cut with "…", with the whole text as
///      its tooltip.
///
///    The two buttons are borderless text buttons (`NSControl`). They
///    send `.restore(id)` and `.delete(id)`. The name is never cut before
///    the small text is; the buttons are never cut.
@MainActor
public final class ArchivedListView: NSView {
    public var rows: [ArchivedRow] {
        get { notBuilt("A30b") }
        set { notBuilt("A30b") }
    }

    public var onAction: (@MainActor (ArchivedListAction) -> Void)?

    public init(rows: [ArchivedRow]) {
        notBuilt("A30b")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ArchivedListView is made in code")
    }

    /// With rows: `groupTop` + `groupHeadHeight` + `groupHeadBottom` + the
    /// count of rows times `railRowHeight`. With none: 0. The view calls
    /// `invalidateIntrinsicContentSize()` when it changes, and
    /// `intrinsicContentSize.height` is this value.
    public var preferredHeight: CGFloat { notBuilt("A30b") }
}

// MARK: - The delete sheet

/// What the delete sheet shows.
public struct DeleteWorkspaceModel: Equatable, Sendable {
    /// The name that the owner must type.
    public var workspaceName = ""
    /// `delete_workspace` is on its way.
    public var isDeleting = false
    /// Why the host refused. Empty: it did not.
    public var error = ""

    public init() {}
}

public enum DeleteWorkspaceAction: Equatable, Sendable {
    /// "Delete": the name as it was typed, for `delete_workspace`.
    case delete(name: String)
    case cancel
}

public enum DeleteWorkspaceID {
    public static let heading = "delete.heading"
    public static let text = "delete.text"
    public static let label = "delete.label"
    /// The text field of the name.
    public static let name = "delete.name"
    public static let problem = "delete.problem"
    public static let delete = "delete.delete"
    public static let cancel = "delete.cancel"
}

/// The delete sheet: a view of `DeleteWorkspaceSheet.size`, on `surface`,
/// with `Theme.Sheet.padding` around. Delete is only for an archived
/// workspace, with its name typed (CONTRACTS-6.md decision 16). From the top:
/// 1. The heading (`DeleteWorkspaceID.heading`): "Delete <workspaceName>?",
///    as the title of a sheet, cut in its middle. Then `titleBottom`.
/// 2. The text (`DeleteWorkspaceID.text`): `DeleteWorkspaceSheet.warning`,
///    in `Theme.Font.ui(textSize)`, `body`, the line height
///    `textLineHeight`, on as many lines as it needs.
/// 3. `gap`, the label (`DeleteWorkspaceID.label`): "Type the name of the
///    workspace to delete it" (`Theme.Font.ui(textSize)`, `soft`,
///    `labelHeight` high), `labelGap`, and a field as the fields of the
///    sheets (`fieldHeight`, `raised`, corners of `fieldRadius`) with the
///    text field `DeleteWorkspaceID.name` inside it, `fieldPaddingX` from
///    each side: empty at the start, its placeholder is the name of the
///    workspace.
/// 4. When `error` is not empty: `gap`, and the problem
///    (`DeleteWorkspaceID.problem`) in `Theme.Font.ui(problemSize)`,
///    `del`, cut with "…".
/// 5. At the bottom right: "Delete" (`DeleteWorkspaceID.delete`, a button
///    that destroys) and, `buttonGap` to its left, "Cancel"
///    (`DeleteWorkspaceID.cancel`).
///
/// "Delete" is enabled only while the text of the field is exactly
/// `workspaceName` (every character, with no trimming and with regard to
/// case), the name is not empty, and `isDeleting` is false. While
/// `isDeleting` it reads "Deleting…". A click on it sends `.delete(name:)`
/// with the typed text. "Cancel" sends `.cancel`; it is not enabled while
/// `isDeleting`. A change of the field is heard by its notification
/// `NSControl.textDidChangeNotification` and by its action; both only
/// look at the button again, and send nothing (Return deletes nothing).
@MainActor
public final class DeleteWorkspaceSheet: NSView {
    public static let size = NSSize(width: 440, height: 280)

    /// What a delete removes (CONTRACTS-6.md 7.6).
    public static let warning =
        "This removes the workspace, its chats, its checkpoints and the files that were kept with its archive. Its branch stays. This cannot be undone."

    /// A new value never sends an action and keeps what the owner typed.
    public var model: DeleteWorkspaceModel {
        get { notBuilt("A30b") }
        set { notBuilt("A30b") }
    }

    public var onAction: (@MainActor (DeleteWorkspaceAction) -> Void)?

    public init(model: DeleteWorkspaceModel) {
        notBuilt("A30b")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("DeleteWorkspaceSheet is made in code")
    }
}

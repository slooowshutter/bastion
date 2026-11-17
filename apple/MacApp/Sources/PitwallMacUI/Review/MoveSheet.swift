import AppKit
import PitwallKit

// Card A804. The sheet of a move (CONTRACTS-8.md section 9, 7.2, 7.7,
// 8.2): what travels and its size, the shared folders with a box each (off
// by default), what stays in the old copy, the chats and terminals that the
// move stops, the queued chats and the chats that start a new session, each
// lack of the target, the pickers of an organization and a project of the
// target, then "Move" with the bar of the bytes and "Cancel". It is made
// from `preview_move` and the check-only `move_in_begin` (`MoveCheck`,
// card A803). `MoveController.swift` runs it.
//
// Every text of a host (a name, a path, a lack) is shown as text, never as
// Markdown or a link.

/// One shared folder of the project, with its box (9: off by default).
public struct MoveSharedRow: Equatable, Sendable, Identifiable {
    /// `MoveSharedFolder.path`.
    public var id: String
    /// "<ArchivePlan.bytesText(bytes)> · <files> files".
    public var detail: String
    public var checked: Bool
    /// False for a folder that is `too_large`: its box cannot be checked.
    public var enabled: Bool

    public init(id: String, detail: String, checked: Bool, enabled: Bool) {
        self.id = id
        self.detail = detail
        self.checked = checked
        self.enabled = enabled
    }
}

/// What the sheet shows. Its owner (`MoveController`) makes it.
public struct MoveSheetModel: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// The preview and the check of the target are on their way.
        case looking
        /// The check answered: the owner chooses.
        case ready
        /// The move runs (`progress`).
        case moving
        /// The move ended: `doneText`.
        case done
        /// A host refused or could not be reached: `error`.
        case failed
    }

    public var workspaceName = ""
    /// The names of the two host records.
    public var sourceName = ""
    public var targetName = ""
    /// The preview of the source and the check-only answer of the target.
    /// `nil`: not there yet.
    public var check: MoveCheck?
    /// The shared folders that the owner checked, by path. Empty at the
    /// start (9).
    public var checkedShared: Set<String> = []
    /// The organizations of the target, for the picker (8.2).
    public var organizations: [PWOrganization] = []
    /// The organization chosen for the target; empty: none yet.
    public var organizationID = ""
    /// The projects of kind `GIT` of the target, for the picker (7.7).
    public var projects: [PWProject] = []
    /// The project chosen on the target; empty: the order of 7.7.
    public var projectID = ""
    public var phase = Phase.looking
    public var progress: MoveProgress?
    /// Why it failed, for people. Empty: it did not.
    public var error = ""

    public init() {}

    /// What travels, for its line: the work, the chats, `.context/` and the
    /// kept files, with `ArchivePlan.bytesText(preview.bytes)`. Empty before
    /// the preview.
    public var travelText: String {
        notBuilt("A804")
    }

    /// One row for each shared folder of the preview, in its order,
    /// `checked` from `checkedShared`.
    public var sharedRows: [MoveSharedRow] {
        notBuilt("A804")
    }

    /// "Stays in the old copy on <sourceName>" (9), the head of the folded
    /// list `stays`. Empty when nothing stays.
    public var staysTitle: String {
        notBuilt("A804")
    }

    /// The entries of `preview.stays`, as `ArchivePlan.name(of:)` names a
    /// lost entry ("…" as "<n> more entries"), each with its size.
    public var stays: [String] {
        notBuilt("A804")
    }

    /// The chats of `preview.running_chats` with "stopped now", and the
    /// terminals of `preview.live_terminals` with "closed" (9). Empty when
    /// the move stops nothing.
    public var stopsText: String {
        notBuilt("A804")
    }

    /// The queued chats (Move is off until they are empty), and the chats
    /// whose next prompt starts a new session on the target (8.5): one line
    /// each, empty when there are none.
    public var queuedText: String {
        notBuilt("A804")
    }

    public var newSessionText: String {
        notBuilt("A804")
    }

    /// The text of each lack of the check, in its order (7.7).
    public var lackTexts: [String] {
        notBuilt("A804")
    }

    /// The picker of the organizations of the target shows when the move
    /// needs `organization_id` (8.2): the check says `will_clone`, or it has
    /// the lack `ORGANIZATION`.
    public var showsOrganizationPicker: Bool {
        notBuilt("A804")
    }

    /// The picker of the projects of kind `GIT` of the target shows when the
    /// lack `PROJECT` names a folder that exists (7.7): its text is "A
    /// folder <name> is in the projects folder of <host>: choose its
    /// project, or move it away."
    public var showsProjectPicker: Bool {
        notBuilt("A804")
    }

    /// A line when a checked shared folder may go to `kept-shared/` on the
    /// target (7.8 step 11): a shared folder is checked and the project is
    /// one of the target already (no `will_clone`). Empty otherwise.
    public var keptSharedText: String {
        notBuilt("A804")
    }

    /// "Move" is on: the check is there, `MoveCheck.canMove`, an
    /// organization chosen when the picker shows, and the sheet is
    /// `ready` (9).
    public var canMove: Bool {
        notBuilt("A804")
    }

    /// "Cancel the move" is on while the move runs and has not sent
    /// `move_in_finish` (`progress.phase` before `.finishing`, 7.9). Before
    /// "Move" the button closes the sheet instead.
    public var canCancel: Bool {
        notBuilt("A804")
    }

    /// The bar: `progress.sent` over `progress.total`, 0 to 1; `nil` when
    /// no move runs.
    public var fraction: Double? {
        notBuilt("A804")
    }

    /// After the move: "Moved. The old copy stays on <sourceName> until you
    /// remove it." (9). Empty before.
    public var doneText: String {
        notBuilt("A804")
    }

    /// The organization that the picker starts with (8.2): the organization
    /// of the target with the ID of `head.organization_id`, else the one
    /// whose name is `head.organization_name` without regard to case, else
    /// `nil` (the owner picks).
    public static func defaultOrganization(for head: PWMoveManifest, in organizations: [PWOrganization]) -> String? {
        notBuilt("A804")
    }
}

/// What the owner did in the sheet. The view sends it and changes nothing.
public enum MoveSheetAction: Equatable, Sendable {
    /// The box of a shared folder, by its path.
    case toggleShared(String)
    case pickOrganization(String)
    case pickProject(String)
    case move
    /// "Cancel the move" while it runs; before "Move", or after its end,
    /// it closes the sheet.
    case cancel
    case close
}

public enum MoveSheetID {
    public static let heading = "move.heading"
    public static let travel = "move.travel"
    public static func shared(_ path: String) -> String { "move.shared.\(path)" }
    public static let staysTitle = "move.staysTitle"
    public static let stays = "move.stays"
    public static let stops = "move.stops"
    public static let queued = "move.queued"
    public static let newSession = "move.newSession"
    public static func lack(_ index: Int) -> String { "move.lack.\(index)" }
    public static let organization = "move.organization"
    public static let project = "move.project"
    public static let keptShared = "move.keptShared"
    public static let bar = "move.bar"
    public static let problem = "move.problem"
    public static let done = "move.done"
    public static let move = "move.move"
    public static let cancel = "move.cancel"
}

/// The sheet: a view of `MoveSheet.size` in the look of the archive sheet
/// (`Theme.Sheet`, `Theme.Color`). "Dumb": a click, a box or a pick sends
/// an action through `onAction`; the model decides. Every control is an
/// `NSControl` with its identifier of `MoveSheetID`; a box of a shared
/// folder is an `NSButton` of the check box type, on as `checked` says and
/// enabled as `enabled` says; the two pickers are `NSPopUpButton`s whose
/// items carry the ID as `representedObject`. "Move" is enabled as
/// `canMove`, "Cancel" always (its action decides). The view lays out with
/// no window.
@MainActor
public final class MoveSheet: NSView {
    public static var size: NSSize {
        notBuilt("A804")
    }

    public var model: MoveSheetModel
    public var onAction: ((MoveSheetAction) -> Void)?

    public init(model: MoveSheetModel) {
        notBuilt("A804")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("this view is made in code")
    }
}

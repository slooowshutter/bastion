import AppKit
import PitwallKit

// Card A804. The sheet of a move joined to its two hosts (CONTRACTS-8.md
// section 9, 7.1, 7.9): it asks for the check when it opens and again when
// the owner picks an organization or a project, runs the move through
// `MoveRunner` (card A803) when the owner presses "Move", shows the bar, and
// cancels the target first. The wiring (card A806) opens it from the menu of
// the workspace header (card A805) and gives it the hosts.

/// One end of a move, as the app knows it.
public struct MoveEnd: Equatable, Sendable {
    /// The ID of the host record of the app.
    public var recordID: String
    /// Its `Welcome.host_id` (`HostRecord.firstHostID`).
    public var hostID: String
    /// Its name, for the texts.
    public var name: String

    public init(recordID: String, hostID: String, name: String) {
        self.recordID = recordID
        self.hostID = hostID
        self.name = name
    }
}

@MainActor
public final class MoveController {
    /// The connection of a host record, or `nil` when it is not connected.
    public var host: @MainActor (_ recordID: String) -> (any MoveHost)? = { _ in nil }
    /// The work of a host record: the organizations and the projects of the
    /// target, for the pickers.
    public var work: @MainActor (_ recordID: String) -> WorkState? = { _ in nil }
    /// Called after each change of `sheet`.
    public var changed: @MainActor () -> Void = {}
    /// Shows the workspace on the target after the move.
    public var showWorkspace: @MainActor (_ workspaceID: String, _ recordID: String) -> Void = { _, _ in }

    /// The sheet, or `nil` when it is closed.
    public private(set) var sheet: MoveSheetModel?

    /// `runner`: the one runner of the app (one move at a time, 9).
    public init(runner: MoveRunner) {
        notBuilt("A804")
    }

    /// Opens the sheet for `workspaceID` of `source`, to `target`, and asks
    /// for the check (`MoveRunner.check`) with the default organization of
    /// `MoveSheetModel.defaultOrganization` and no project. A sheet that is
    /// open already stays as it is. A host that is not connected: the sheet
    /// shows `failed` with "No connection to <name>.".
    public func open(workspaceID: String, workspaceName: String, source: MoveEnd, target: MoveEnd) {
        notBuilt("A804")
    }

    /// The actions of the view: a box changes `checkedShared` (only for an
    /// enabled row); a pick of an organization or a project changes the
    /// model and asks for the check again with it (an older answer changes
    /// nothing); "Move" runs `MoveRunner.move` with a `MovePlan` of the
    /// checked folders, the organization and the project, and follows its
    /// progress; "Cancel" during the move runs `MoveRunner.cancel` (the
    /// target first, 7.9) while `canCancel`, else closes the sheet.
    public func send(_ action: MoveSheetAction) {
        notBuilt("A804")
    }

    /// Closes the sheet. A move that runs goes on; its row shows the bar
    /// (card A805).
    public func close() {
        notBuilt("A804")
    }
}

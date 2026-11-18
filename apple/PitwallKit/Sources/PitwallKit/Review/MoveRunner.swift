import Foundation

// Card A803. The path of a move through the app (CONTRACTS-8.md 7.1, 7.6,
// 7.9, D6): the app reads the package from the source and writes it to the
// target, one chunk at a time; engines never connect to each other. The
// sheet (card A804) and the wiring (card A806) call this; nothing here
// draws.
//
// The bytes of a chunk pass through the memory of the app only: they are
// never written to its disk and never logged (7.6). One move runs at a time
// in the app (section 9).

/// The eight commands of a move as one host answers them: the calls of
/// `MoveCommands.swift`, which `Connection` has. A test drives the runner
/// with scripted hosts of its own.
public protocol MoveHost: Sendable {
    func previewMove(workspaceID: String) async throws -> PWMovePreview
    func moveOutPrepare(workspaceID: String, targetHostID: String, includeShared: [String], fullBundle: Bool) async throws -> PWMoveManifest
    func moveRead(moveID: String, file: String, offset: UInt64) async throws -> PWMoveChunk
    func moveOutFinish(moveID: String) async throws -> PWWorkspace
    func moveCancel(moveID: String) async throws
    func moveInBegin(manifest: PWMoveManifest, organizationID: String, projectID: String, checkOnly: Bool) async throws -> PWMoveInStatus
    func moveWrite(moveID: String, file: String, offset: UInt64, data: Data) async throws -> PWMoveWritten
    func moveInFinish(moveID: String) async throws -> PWWorkspace
}

extension Connection: MoveHost {}

/// What the sheet shows before "Move" (7.1, section 9): the preview of the
/// source and the check-only answer of the target.
public struct MoveCheck: Equatable, Sendable {
    public var preview: PWMovePreview
    /// The answer of `move_in_begin` with `check_only` and the head of the
    /// preview: its `lacks`, `will_clone`, `replaces_old_copy`,
    /// `free_bytes`. Nothing was stored on the target.
    public var status: PWMoveInStatus

    public init(preview: PWMovePreview, status: PWMoveInStatus) {
        self.preview = preview
        self.status = status
    }

    /// True when "Move" may run: no lack and no queued chat (section 9:
    /// "Move is off while one is there"; 7.3 refuses queued prompts).
    public var canMove: Bool {
        notBuilt("A803")
    }
}

/// What the owner chose for one move.
public struct MovePlan: Equatable, Sendable {
    public var workspaceID: String
    /// The `Welcome.host_id` of the target: `move_out_prepare.target_host_id`.
    public var targetHostID: String
    /// The name of the target record, for the texts ("Connect to <target>
    /// to cancel this move.").
    public var targetName: String
    /// The paths of the shared folders that the owner checked (off by
    /// default, section 9).
    public var includeShared: [String]
    /// The bundle holds the whole history (7.8 step 4: the app offers it
    /// when origin lacks commits).
    public var fullBundle: Bool
    /// `move_in_begin.organization_id` (8.2); empty when the target needs none.
    public var organizationID: String
    /// `move_in_begin.project_id`: a project of kind `GIT` of the target
    /// that the owner chose, or empty.
    public var projectID: String

    public init(
        workspaceID: String, targetHostID: String, targetName: String, includeShared: [String] = [], fullBundle: Bool = false,
        organizationID: String = "", projectID: String = ""
    ) {
        self.workspaceID = workspaceID
        self.targetHostID = targetHostID
        self.targetName = targetName
        self.includeShared = includeShared
        self.fullBundle = fullBundle
        self.organizationID = organizationID
        self.projectID = projectID
    }
}

/// Where a move that runs in this app stands.
public enum MovePhase: Equatable, Sendable {
    /// The check-only `move_in_begin` before the prepare.
    case checking
    /// `move_out_prepare` on the source.
    case preparing
    /// The chunks, with `move_in_begin` before them.
    case carrying
    /// `move_in_finish` on the target. From here the app no longer offers
    /// "Cancel" (section 9: until `move_in_finish` reaches step 5; the app
    /// cannot see the step, so it stops offering it at the send).
    case finishing
    /// `move_out_finish` on the source, after the target answered `READY`.
    case finishingSource
    /// A cancel runs: the target first, then the source (7.9).
    case cancelling
}

/// The bar of the bytes (section 9).
public struct MoveProgress: Equatable, Sendable {
    /// Empty until the prepare answered.
    public var moveID: String
    public var phase: MovePhase
    /// The bytes that the target holds of the package (the sum of its
    /// `received`).
    public var sent: UInt64
    /// `manifest.bytes`; 0 until the prepare answered.
    public var total: UInt64

    public init(moveID: String, phase: MovePhase, sent: UInt64, total: UInt64) {
        self.moveID = moveID
        self.phase = phase
        self.sent = sent
        self.total = total
    }
}

/// How a move, a go on or a cancel ended.
public enum MoveOutcome: Equatable, Sendable {
    /// The target answered `READY` and the source `MOVED`.
    case moved
    /// The target (when it had the move) and then the source answered `done`.
    case cancelled
}

public enum MoveRunnerError: Error, Equatable, Sendable {
    /// Another move runs in this app (section 9: one move at a time).
    case busy
    /// The check-only answer of the target lacks these: nothing was
    /// prepared on the source (7.1).
    case lacks([PWMoveLack])
    /// These chats of the source have prompts in their queue: nothing was
    /// prepared (7.3, 8.6).
    case queued([String])
    /// The target cannot be reached and it opened the move: the source is
    /// not cancelled alone (7.9). The text: "Connect to <target> to cancel
    /// this move."
    case unreachable(String)
    /// The source gave an empty chunk before the size of the file in the
    /// manifest.
    case shortFile(file: String, offset: UInt64)
    /// `move_in_finish` answered a workspace that is not `READY`: the
    /// source is not finished (7.8: `move_out_finish` only after `READY`).
    case notReady(PWWorkspaceState)
}

/// Runs the moves of the app. One object for the whole app: it holds the
/// one move that runs, and the moves whose target opened them.
public actor MoveRunner {
    /// `log` gets one line for each command sent and each answer, with the
    /// move ID, the file name, the offset and the size: never the bytes of
    /// a chunk, never a token. `opened`: the move IDs that an earlier run
    /// of the app saw a target open (the wiring may keep them).
    public init(opened: Set<String> = [], log: @escaping @Sendable (String) -> Void = { _ in }) {
        notBuilt("A803")
    }

    /// The workspace ID of the move that runs in this app now (from
    /// `move` or `goOn` to its end, a cancel included), or `nil`.
    public var running: String? {
        notBuilt("A803")
    }

    /// The move IDs for which a `move_in_begin` that this runner sent
    /// answered a `move_id` (7.9: the app keeps that for each move it
    /// runs). A cancel of the source alone is allowed only for a move that
    /// is not here.
    public var openedMoves: Set<String> {
        notBuilt("A803")
    }

    /// The look before "Move" (7.1): `preview_move` to the source, then
    /// `move_in_begin` to the target with `preview.head`, `organizationID`,
    /// `projectID` and `check_only` true. Nothing changes on either host.
    /// An error of either host is thrown as it came (`CommandError`).
    public func check(
        workspaceID: String, organizationID: String, projectID: String, source: any MoveHost, target: any MoveHost
    ) async throws -> MoveCheck {
        notBuilt("A803")
    }

    /// The whole path of 7.1 after the owner pressed "Move", in this order:
    ///
    /// 1. `MoveRunnerError.busy` when a move runs already: nothing is sent.
    /// 2. The look of `check` again; a lack throws `.lacks`, a queued chat
    ///    `.queued`, and `move_out_prepare` is never sent.
    /// 3. `move_out_prepare` (the workspace is `MOVING` on the source).
    /// 4. `move_in_begin` with the whole manifest: its `move_id` goes into
    ///    `openedMoves`. A lack now throws `.lacks` (the source stays
    ///    prepared: the owner cancels or goes on). A known move answers
    ///    its `state`, which is followed as `goOn` follows it.
    /// 5. For each file of the manifest, in its order, from its
    ///    `files[].received`: `move_read` at that offset, then `move_write`
    ///    of those bytes at the same offset, and the next `move_read` only
    ///    after the `move_written` came (7.6). `written` false: go on from
    ///    its `received`. A file is done at its size in the manifest.
    /// 6. `move_in_finish`. The answer `FAILED_PRECONDITION` "a file of the
    ///    package was damaged on the way: it is sent again" (7.8 step 1):
    ///    `move_in_begin` again with the same manifest, the files from
    ///    their `received` (the damaged one from 0), then `move_in_finish`
    ///    again, for as long as the target answers so.
    /// 7. `move_out_finish` to the source, only when `move_in_finish`
    ///    answered a workspace in `READY` (else `.notReady`).
    ///
    /// `progress` gets each phase and each new `sent`. A `cancel` while
    /// this runs ends it before its next command, with `CancellationError`.
    /// An error of a host is thrown as it came; the move stays where it
    /// is, and `goOn` or `cancel` take it from there.
    public func move(
        _ plan: MovePlan, source: any MoveHost, target: any MoveHost, progress: @escaping @Sendable (MoveProgress) -> Void
    ) async throws -> MoveOutcome {
        notBuilt("A803")
    }

    /// "Go on" for a workspace in `MOVING` (7.1): `.busy` as `move`; then
    /// `move_out_prepare` (it answers the manifest of the prepared move
    /// again), then `move_in_begin` with it, and what the target's `state`
    /// says: `OPEN` (or a new move), carry the bytes from `received` and
    /// finish as `move` does; `FINISHING`, `move_in_finish` again;
    /// `FINISHED`, `move_out_finish`; `CANCELLED`, `move_cancel` to the
    /// source and `.cancelled`.
    public func goOn(
        _ plan: MovePlan, source: any MoveHost, target: any MoveHost, progress: @escaping @Sendable (MoveProgress) -> Void
    ) async throws -> MoveOutcome {
        notBuilt("A803")
    }

    /// "Cancel" (7.9): the target first, the source only after the target
    /// answered `done`. A move that runs in this app (`move` or `goOn`)
    /// sends nothing more: it throws `CancellationError` when the command on
    /// its way answers. The cancel does not wait for that answer.
    ///
    /// - `target` is `nil` (not connected), or its call failed with no
    ///   answer of the host (a cut, not a `CommandError`): the source is
    ///   cancelled alone only when `moveID` is not in `openedMoves`; else
    ///   nothing is sent to the source and the error is
    ///   `.unreachable("Connect to <targetName> to cancel this move.")`.
    /// - The target refuses with `FAILED_PRECONDITION`: the runner asks it
    ///   where the move stands (`move_out_prepare` to the source for the
    ///   manifest, then `move_in_begin` to the target). `FINISHED`: the move
    ///   went through, so the source gets `move_out_finish`, never a cancel
    ///   (no two live copies), and the answer is `.moved`. Any other state:
    ///   the refusal of the target is thrown, and the source is not cancelled.
    /// - Else `move_cancel` to the source, and `.cancelled`.
    public func cancel(moveID: String, source: any MoveHost, target: (any MoveHost)?, targetName: String) async throws -> MoveOutcome {
        notBuilt("A803")
    }
}

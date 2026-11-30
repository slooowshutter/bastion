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
    func previewMove(workspaceID: String) async throws -> BNMovePreview
    func moveOutPrepare(workspaceID: String, targetHostID: String, includeShared: [String], fullBundle: Bool) async throws -> BNMoveManifest
    func moveRead(moveID: String, file: String, offset: UInt64) async throws -> BNMoveChunk
    func moveOutFinish(moveID: String) async throws -> BNWorkspace
    func moveCancel(moveID: String) async throws
    func moveInBegin(manifest: BNMoveManifest, organizationID: String, projectID: String, checkOnly: Bool) async throws -> BNMoveInStatus
    func moveWrite(moveID: String, file: String, offset: UInt64, data: Data) async throws -> BNMoveWritten
    func moveInFinish(moveID: String) async throws -> BNWorkspace
}

extension Connection: MoveHost {}

/// What the sheet shows before "Move" (7.1, section 9): the preview of the
/// source and the check-only answer of the target.
public struct MoveCheck: Equatable, Sendable {
    public var preview: BNMovePreview
    /// The answer of `move_in_begin` with `check_only` and the head of the
    /// preview: its `lacks`, `will_clone`, `replaces_old_copy`,
    /// `free_bytes`. Nothing was stored on the target.
    public var status: BNMoveInStatus

    public init(preview: BNMovePreview, status: BNMoveInStatus) {
        self.preview = preview
        self.status = status
    }

    /// True when "Move" may run: no lack and no queued chat (section 9:
    /// "Move is off while one is there"; 7.3 refuses queued prompts).
    public var canMove: Bool {
        status.lacks.isEmpty && preview.queuedChats.isEmpty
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
    case lacks([BNMoveLack])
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
    case notReady(BNWorkspaceState)
}

/// Runs the moves of the app. One object for the whole app: it holds the
/// one move that runs, and the moves whose target opened them.
public actor MoveRunner {
    /// The move that runs in this app now.
    private struct Run {
        /// Tells this run from a later one after an `await`.
        let token: Int
        let workspaceID: String
        let progress: @Sendable (MoveProgress) -> Void
        /// Empty until the prepare answered.
        var moveID = ""
        /// What `progress` got last.
        var shown: MoveProgress
        /// A cancel stopped it: it sends nothing more to the target.
        var cancelled = false
        /// The cancel came before the move had an ID and sent nothing: the
        /// run cancels the move when its prepare answers.
        var cancelOwed = false
        /// The run itself and each cancel of it that runs: `running` stays
        /// until all of them ended (section 9, one move at a time).
        var holders = 1
    }

    /// A source that answered the manifest of another move than the one
    /// asked about.
    private struct OtherMove: Error {
        let moveID: String
    }

    /// 7.8 step 1: the one text of a host that the runner reads.
    private static let damaged = "a file of the package was damaged on the way: it is sent again"

    private let log: @Sendable (String) -> Void
    private var opened: Set<String>
    private var run: Run?
    private var lastToken = 0
    /// The moves whose `move_out_finish` this runner sent: a run and a
    /// cancel of it may both come to it, and a source takes it once.
    private var finishedOut: Set<String> = []

    /// `log` gets one line for each command sent and each answer, with the
    /// move ID, the file name, the offset and the size: never the bytes of
    /// a chunk, never a token. `opened`: the move IDs that an earlier run
    /// of the app saw a target open (the wiring may keep them).
    public init(opened: Set<String> = [], log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.opened = opened
        self.log = log
    }

    /// The workspace ID of the move that runs in this app now (from
    /// `move` or `goOn` to its end, a cancel included), or `nil`.
    public var running: String? {
        run?.workspaceID
    }

    /// The move IDs for which a `move_in_begin` that this runner sent
    /// answered a `move_id` (7.9: the app keeps that for each move it
    /// runs). A cancel of the source alone is allowed only for a move that
    /// is not here.
    public var openedMoves: Set<String> {
        opened
    }

    /// The look before "Move" (7.1): `preview_move` to the source, then
    /// `move_in_begin` to the target with `preview.head`, `organizationID`,
    /// `projectID` and `check_only` true. Nothing changes on either host.
    /// An error of either host is thrown as it came (`CommandError`).
    public func check(
        workspaceID: String, organizationID: String, projectID: String, source: any MoveHost, target: any MoveHost
    ) async throws -> MoveCheck {
        let preview = try await send("workspace \(workspaceID): source preview_move") {
            try await source.previewMove(workspaceID: workspaceID)
        } answer: {
            "move_preview of \($0.bytes) bytes, \($0.queuedChats.count) queued chats"
        }
        let status = try await send("workspace \(workspaceID): target move_in_begin check_only") {
            try await target.moveInBegin(manifest: preview.head, organizationID: organizationID, projectID: projectID, checkOnly: true)
        } answer: {
            "move_in_status with \($0.lacks.count) lacks"
        }
        return MoveCheck(preview: preview, status: status)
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
        let token = try start(plan.workspaceID, phase: .checking, progress: progress)
        defer { release(token) }
        let look = try await check(
            workspaceID: plan.workspaceID, organizationID: plan.organizationID, projectID: plan.projectID, source: source, target: target
        )
        try live(token)
        guard look.status.lacks.isEmpty else { throw MoveRunnerError.lacks(look.status.lacks) }
        guard look.preview.queuedChats.isEmpty else { throw MoveRunnerError.queued(look.preview.queuedChats) }
        return try await prepareAndFollow(token, plan, fresh: true, source: source, target: target)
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
        let token = try start(plan.workspaceID, phase: .preparing, progress: progress)
        defer { release(token) }
        return try await prepareAndFollow(token, plan, fresh: false, source: source, target: target)
    }

    /// "Cancel" (7.9): the target first, the source only after the target
    /// answered `done`. A move that runs in this app (`move` or `goOn`) of
    /// this workspace sends nothing more to the target: it throws
    /// `CancellationError` when the command on its way answers. The cancel
    /// does not wait for that answer. Before that move's prepare answered,
    /// `moveID` may be empty: nothing is sent now, and when the prepare
    /// answers, the run cancels the move itself (a new move on the source
    /// alone, as no target heard of it; one that `goOn` found, as below)
    /// and never sends `move_in_begin`. A target that answered `READY` or
    /// `FINISHED` is past every cancel: the run finishes the source.
    /// `workspaceID`: the workspace of the move (its `Workspace.move_id`),
    /// for the `move_out_prepare` below, also for a move that this runner
    /// never prepared (after a restart, or from another app). Pass `target`
    /// `nil` when its record is not connected: a connection keeps a command
    /// over a reconnect, so a cut shows only once it is stopped.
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
    public func cancel(
        moveID: String, workspaceID: String, source: any MoveHost, target: (any MoveHost)?, targetName: String
    ) async throws -> MoveOutcome {
        let stopped = stop(moveID: moveID, workspaceID: workspaceID)
        defer { if let stopped { release(stopped.token) } }
        // The move that runs for this workspace is the one to cancel.
        let moveID = stopped.map(\.moveID).flatMap { $0.isEmpty ? nil : $0 } ?? moveID
        guard !moveID.isEmpty else {
            log("workspace \(workspaceID): cancelled before its prepare answered: the run cancels the move then")
            return .cancelled
        }
        return try await cancelSteps(moveID, workspaceID: workspaceID, source: source, target: target, targetName: targetName)
    }

    /// The steps of `cancel` for a move with an ID.
    private func cancelSteps(
        _ moveID: String, workspaceID: String, source: any MoveHost, target: (any MoveHost)?, targetName: String
    ) async throws -> MoveOutcome {
        guard let target else {
            return try await cancelSourceAlone(moveID, source: source, targetName: targetName)
        }
        do {
            try await send("move \(moveID): target move_cancel") {
                try await target.moveCancel(moveID: moveID)
            } answer: { _ in
                "done"
            }
        } catch let refusal as CommandError {
            // 7.9: the source only after the target answered `done`.
            guard refusal.code == .failedPrecondition else { throw refusal }
            return try await finishIfFinished(moveID, workspaceID: workspaceID, refusal: refusal, source: source, target: target)
        } catch {
            // A cut, not a refusal: the target cannot be reached.
            return try await cancelSourceAlone(moveID, source: source, targetName: targetName)
        }
        try await send("move \(moveID): source move_cancel") {
            try await source.moveCancel(moveID: moveID)
        } answer: { _ in
            "done"
        }
        return .cancelled
    }

    // MARK: The path

    /// `move_out_prepare`, then what the target says (`follow`). `fresh`:
    /// the source was `READY`, so the prepare makes a move no target heard of.
    private func prepareAndFollow(
        _ token: Int, _ plan: MovePlan, fresh: Bool, source: any MoveHost, target: any MoveHost
    ) async throws -> MoveOutcome {
        show(token) { $0.phase = .preparing }
        let manifest = try await send("workspace \(plan.workspaceID): source move_out_prepare to host \(plan.targetHostID)") {
            try await source.moveOutPrepare(
                workspaceID: plan.workspaceID, targetHostID: plan.targetHostID, includeShared: plan.includeShared, fullBundle: plan.fullBundle
            )
        } answer: {
            "move_manifest of move \($0.moveID): \($0.files.count) files, \($0.bytes) bytes"
        }
        if let current = run, current.token == token, current.cancelled {
            let outcome = try await cancelPrepared(manifest.moveID, plan, owed: current.cancelOwed, fresh: fresh, source: source, target: target)
            if outcome == .moved { return .moved }
            throw CancellationError()
        }
        try live(token)
        run?.moveID = manifest.moveID
        // `sent` waits for the target: it says what it holds (Go on).
        show(token) {
            $0.moveID = manifest.moveID
            $0.total = manifest.bytes
        }
        return try await follow(token, plan, manifest, source: source, target: target)
    }

    /// From `move_in_begin` on (7.1, "Go on"): what the target's `state`
    /// says, the bytes from `received`, then the finish of both sides. A
    /// damaged file (7.8 step 1) begins again, for as long as the target
    /// answers so.
    private func follow(
        _ token: Int, _ plan: MovePlan, _ manifest: BNMoveManifest, source: any MoveHost, target: any MoveHost
    ) async throws -> MoveOutcome {
        let moveID = manifest.moveID
        while true {
            let status = try await send("move \(moveID): target move_in_begin") {
                try await target.moveInBegin(manifest: manifest, organizationID: plan.organizationID, projectID: plan.projectID, checkOnly: false)
            } answer: {
                "move_in_status of move \($0.moveID), state \($0.state), \($0.lacks.count) lacks"
            }
            // Before anything else: a cancel looks at this (7.9).
            if !status.moveID.isEmpty { opened.insert(status.moveID) }
            // A target that finished the move is past every cancel.
            if status.state != .finished { try live(token) }
            guard status.lacks.isEmpty else { throw MoveRunnerError.lacks(status.lacks) }
            switch status.state {
            case .unspecified, .open:
                try await carry(token, manifest, from: status.files, source: source, target: target)
                show(token) { $0.phase = .finishing }
            case .finishing:
                show(token) { $0 = MoveProgress(moveID: moveID, phase: .finishing, sent: manifest.bytes, total: manifest.bytes) }
            case .finished:
                return try await finishSource(token, manifest, source: source)
            case .cancelled:
                show(token) { $0 = MoveProgress(moveID: moveID, phase: .cancelling, sent: 0, total: manifest.bytes) }
                try await send("move \(moveID): source move_cancel, the target cancelled the move") {
                    try await source.moveCancel(moveID: moveID)
                } answer: { _ in
                    "done"
                }
                return .cancelled
            case .UNRECOGNIZED(let value):
                throw CommandError(code: .internal, message: "the target answered a state of a move that this app does not know: \(value)")
            }
            let workspace: BNWorkspace
            do {
                workspace = try await send("move \(moveID): target move_in_finish") {
                    try await target.moveInFinish(moveID: moveID)
                } answer: {
                    "workspace in state \($0.state)"
                }
            } catch let refusal as CommandError where refusal.code == .failedPrecondition && refusal.message == Self.damaged {
                try live(token)
                continue
            }
            // A target in `READY` is past every cancel: the source is
            // finished whatever came meanwhile (no two live copies).
            guard workspace.state == .ready else {
                try live(token)
                throw MoveRunnerError.notReady(workspace.state)
            }
            return try await finishSource(token, manifest, source: source)
        }
    }

    /// The bytes (7.6): each file in the order of the manifest from its
    /// `received`; a read, then the write of those bytes at the same
    /// offset, and the next read only after the write answered. The bytes
    /// of a chunk live in one turn of this loop: never on the disk of the
    /// app, never in a log line.
    private func carry(
        _ token: Int, _ manifest: BNMoveManifest, from files: [BNMoveFileStatus], source: any MoveHost, target: any MoveHost
    ) async throws {
        let moveID = manifest.moveID
        var received = Dictionary(files.map { ($0.name, $0.received) }, uniquingKeysWith: { _, last in last })
        show(token) { $0 = MoveProgress(moveID: moveID, phase: .carrying, sent: Self.held(received, of: manifest), total: manifest.bytes) }
        for file in manifest.files {
            var offset = received[file.name] ?? 0
            while offset < file.bytes {
                let chunk = try await send("move \(moveID): source move_read \(file.name) at \(offset)") {
                    try await source.moveRead(moveID: moveID, file: file.name, offset: offset)
                } answer: {
                    "move_chunk of \($0.data.count) bytes"
                }
                try live(token)
                guard !chunk.data.isEmpty else { throw MoveRunnerError.shortFile(file: file.name, offset: offset) }
                guard chunk.file == file.name, chunk.offset == offset,
                    UInt64(chunk.data.count) <= min(UInt64(Limits.moveChunkBytes), file.bytes - offset)
                else {
                    throw CommandError(code: .internal, message: "the source answered another chunk than \(file.name) at \(offset)")
                }
                let written = try await send("move \(moveID): target move_write \(file.name) at \(offset), \(chunk.data.count) bytes") {
                    try await target.moveWrite(moveID: moveID, file: file.name, offset: offset, data: chunk.data)
                } answer: {
                    "move_written: received \($0.received), written \($0.written)"
                }
                try live(token)
                // Else the same chunk would go again and again.
                guard written.written ? written.received > offset : written.received != offset else {
                    throw CommandError(code: .internal, message: "the target takes no bytes of \(file.name) at \(offset)")
                }
                // Written or not, `received` is where the file stands on the target.
                offset = written.received
                received[file.name] = offset
                show(token) { $0.sent = Self.held(received, of: manifest) }
            }
        }
    }

    /// `move_out_finish`, only once the target answered `READY` (7.8). The
    /// last command: a cancel that came meanwhile does not change its answer.
    private func finishSource(_ token: Int, _ manifest: BNMoveManifest, source: any MoveHost) async throws -> MoveOutcome {
        show(token) { $0 = MoveProgress(moveID: manifest.moveID, phase: .finishingSource, sent: manifest.bytes, total: manifest.bytes) }
        try await finishOut(manifest.moveID, source: source)
        return .moved
    }

    /// `move_out_finish`, once for each move.
    private func finishOut(_ moveID: String, source: any MoveHost) async throws {
        guard finishedOut.insert(moveID).inserted else {
            log("move \(moveID): move_out_finish went to the source already")
            return
        }
        do {
            try await send("move \(moveID): source move_out_finish") {
                try await source.moveOutFinish(moveID: moveID)
            } answer: {
                "workspace in state \($0.state)"
            }
        } catch {
            finishedOut.remove(moveID)
            throw error
        }
    }

    /// The bytes of the package that the target holds, as it said last.
    private static func held(_ received: [String: UInt64], of manifest: BNMoveManifest) -> UInt64 {
        manifest.files.reduce(0) { $0 + min(received[$1.name] ?? 0, $1.bytes) }
    }

    // MARK: The cancel

    /// The target cannot be reached (7.9): the source alone only for a move
    /// that no `move_in_begin` of this app saw opened.
    private func cancelSourceAlone(_ moveID: String, source: any MoveHost, targetName: String) async throws -> MoveOutcome {
        guard !opened.contains(moveID) else {
            log("move \(moveID): the target opened the move and cannot be reached: the source is not cancelled alone")
            throw MoveRunnerError.unreachable("Connect to \(targetName) to cancel this move.")
        }
        try await send("move \(moveID): source move_cancel, the target never opened the move") {
            try await source.moveCancel(moveID: moveID)
        } answer: { _ in
            "done"
        }
        return .cancelled
    }

    /// The target refused the cancel: it holds the move past its point, or
    /// it finished it. `FINISHED` finishes the source (never two live
    /// copies); anything else throws the refusal and leaves the source as
    /// it is.
    private func finishIfFinished(
        _ moveID: String, workspaceID: String, refusal: CommandError, source: any MoveHost, target: any MoveHost
    ) async throws -> MoveOutcome {
        let status: BNMoveInStatus
        do {
            status = try await whereItStands(moveID, workspaceID: workspaceID, source: source, target: target)
        } catch {
            log("move \(moveID): where the move stands is not known (\(error)): the source is left as it is")
            throw refusal
        }
        if !status.moveID.isEmpty { opened.insert(status.moveID) }
        guard status.state == .finished else { throw refusal }
        try await finishOut(moveID, source: source)
        return .moved
    }

    /// `move_out_prepare` for the manifest (7.3: a prepared move answers it
    /// again), then `move_in_begin` with it: a target that knows the move
    /// answers its `state` (7.7 step 1).
    private func whereItStands(_ moveID: String, workspaceID: String, source: any MoveHost, target: any MoveHost) async throws -> BNMoveInStatus {
        // A prepared move answers its manifest whatever the other fields
        // hold (7.3). A source that is not prepared refuses the empty target
        // host ID before any change: a cancel never starts a move.
        let manifest = try await send("move \(moveID): source move_out_prepare of workspace \(workspaceID), for where it stands") {
            try await source.moveOutPrepare(workspaceID: workspaceID, targetHostID: "", includeShared: [], fullBundle: false)
        } answer: {
            "move_manifest of move \($0.moveID)"
        }
        // Never the manifest of another move to the target: that would open it there.
        guard manifest.moveID == moveID else { throw OtherMove(moveID: manifest.moveID) }
        // A target that knows the move answers its state before it reads
        // the organization or the project (7.7 step 1).
        return try await send("move \(moveID): target move_in_begin, for where it stands") {
            try await target.moveInBegin(manifest: manifest, organizationID: "", projectID: "", checkOnly: false)
        } answer: {
            "move_in_status of move \($0.moveID), state \($0.state)"
        }
    }

    /// Stops the move that runs here when it is of this workspace or this
    /// move: it sends nothing more to the target, shows `.cancelling`, and
    /// stays `running` until this cancel ended. With no ID on either side,
    /// the run owes the cancel. The token and the move ID of that run
    /// (empty before its prepare answered), or `nil`.
    private func stop(moveID: String, workspaceID: String) -> (token: Int, moveID: String)? {
        guard var current = run, current.workspaceID == workspaceID || (!moveID.isEmpty && current.moveID == moveID) else { return nil }
        current.cancelled = true
        current.holders += 1
        if moveID.isEmpty, current.moveID.isEmpty { current.cancelOwed = true }
        run = current
        show(current.token) { $0.phase = .cancelling }
        return (current.token, current.moveID)
    }

    /// A cancel came while the prepare was on its way, so no begin goes to
    /// the target. A fresh move is cancelled on the source alone: no target
    /// heard of it (7.9). A move that `goOn` found is cancelled as `cancel`
    /// does, when that cancel had no ID to send.
    private func cancelPrepared(
        _ moveID: String, _ plan: MovePlan, owed: Bool, fresh: Bool, source: any MoveHost, target: any MoveHost
    ) async throws -> MoveOutcome {
        if fresh {
            try await send("move \(moveID): source move_cancel, cancelled while it was prepared") {
                try await source.moveCancel(moveID: moveID)
            } answer: { _ in
                "done"
            }
            return .cancelled
        }
        guard owed else { return .cancelled }
        return try await cancelSteps(moveID, workspaceID: plan.workspaceID, source: source, target: target, targetName: plan.targetName)
    }

    // MARK: The state of the run

    private func start(_ workspaceID: String, phase: MovePhase, progress: @escaping @Sendable (MoveProgress) -> Void) throws -> Int {
        if let current = run {
            log("workspace \(workspaceID): not moved, the move of workspace \(current.workspaceID) runs")
            throw MoveRunnerError.busy
        }
        lastToken += 1
        let shown = MoveProgress(moveID: "", phase: phase, sent: 0, total: 0)
        run = Run(token: lastToken, workspaceID: workspaceID, progress: progress, shown: shown)
        progress(shown)
        return lastToken
    }

    private func release(_ token: Int) {
        guard var current = run, current.token == token else { return }
        current.holders -= 1
        run = current.holders > 0 ? current : nil
    }

    /// After every `await` of a run: a cancel, or a later run, stops it.
    private func live(_ token: Int) throws {
        guard let run, run.token == token, !run.cancelled else { throw CancellationError() }
    }

    /// Gives `progress` a new value, and only a new one.
    private func show(_ token: Int, _ change: (inout MoveProgress) -> Void) {
        guard var current = run, current.token == token else { return }
        let before = current.shown
        change(&current.shown)
        guard current.shown != before else { return }
        run = current
        current.progress(current.shown)
    }

    /// One command, with a log line for it and one for its answer or its
    /// error. A line names the move, the file, the offset and the size,
    /// never the bytes of a chunk (7.6).
    @discardableResult
    private func send<T: Sendable>(_ what: String, _ call: () async throws -> T, answer: (T) -> String) async throws -> T {
        log(what)
        do {
            let value = try await call()
            log("\(what): \(answer(value))")
            return value
        } catch {
            log("\(what): failed: \(error)")
            throw error
        }
    }
}

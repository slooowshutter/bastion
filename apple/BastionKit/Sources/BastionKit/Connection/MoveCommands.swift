import Foundation

// Shared change S8 of part 8 (lead). The commands of a move (CONTRACTS-8.md
// section 3), as calls of a connection, as `DeviceCommands.swift` does. Each
// needs a connection of version 2 and a host with the feature `move`: the
// host answers `INVALID_ARGUMENT` on version 1 (3.3), and the caller does
// not send them there. Every command but `preview_move` is the Mac app's: a
// keyed device gets "Move a workspace from a Mac." (3.2). An error of the
// host is thrown as `CommandError`.

extension Connection {
    /// What a move of the workspace would carry, what stays, and the head of
    /// its manifest for the target (7.2). Nothing changes.
    public func previewMove(workspaceID: String) async throws -> BNMovePreview {
        var preview = BNPreviewMove()
        preview.workspaceID = workspaceID
        guard case .movePreview(let answer) = try await result(of: .previewMove(preview)) else { throw Self.otherKind }
        return answer
    }

    /// Starts the move on the source (7.3): the workspace is `MOVING` from
    /// here, and the answer is the manifest of the package. For a move that
    /// is prepared already, its manifest again. `includeShared`: the paths
    /// of the shared folders that the owner checked. `fullBundle`: the
    /// bundle holds the whole history.
    public func moveOutPrepare(
        workspaceID: String, targetHostID: String, includeShared: [String] = [], fullBundle: Bool = false
    ) async throws -> BNMoveManifest {
        var prepare = BNMoveOutPrepare()
        prepare.workspaceID = workspaceID
        prepare.includeShared = includeShared
        prepare.targetHostID = targetHostID
        prepare.fullBundle = fullBundle
        guard case .moveManifest(let manifest) = try await result(of: .moveOutPrepare(prepare)) else { throw Self.otherKind }
        return manifest
    }

    /// One chunk of a file of the package, from the source (7.6): at most
    /// `Limits.moveChunkBytes`, empty at or past the end. Never log its data.
    public func moveRead(moveID: String, file: String, offset: UInt64) async throws -> BNMoveChunk {
        var read = BNMoveRead()
        read.moveID = moveID
        read.file = file
        read.offset = offset
        guard case .moveChunk(let chunk) = try await result(of: .moveRead(read)) else { throw Self.otherKind }
        return chunk
    }

    /// The source becomes `MOVED`, once the target answered `READY` (7.8).
    @discardableResult
    public func moveOutFinish(moveID: String) async throws -> BNWorkspace {
        var finish = BNMoveOutFinish()
        finish.moveID = moveID
        guard case .workspace(let workspace) = try await result(of: .moveOutFinish(finish)) else { throw Self.otherKind }
        return workspace
    }

    /// Ends a move that did not finish, on the host of this connection
    /// (7.9). `done` also for an unknown or cancelled move. The target first,
    /// the source only after the target answered.
    public func moveCancel(moveID: String) async throws {
        var cancel = BNMoveCancel()
        cancel.moveID = moveID
        try await moveDone(.moveCancel(cancel))
    }

    /// The checks of the target, and, with a whole manifest, no lack and not
    /// `checkOnly`, the start of the move there (7.7). Sent again, it says
    /// how far each file came, or where a known move stands (`state`).
    /// `organizationID`: counts only for a clone or a project made from the
    /// bundle (8.2). `projectID`: a project of kind `GIT` of the target that
    /// the owner chose, or empty.
    public func moveInBegin(
        manifest: BNMoveManifest, organizationID: String, projectID: String = "", checkOnly: Bool = false
    ) async throws -> BNMoveInStatus {
        var begin = BNMoveInBegin()
        begin.manifest = manifest
        begin.organizationID = organizationID
        begin.projectID = projectID
        begin.checkOnly = checkOnly
        guard case .moveInStatus(let status) = try await result(of: .moveInBegin(begin)) else { throw Self.otherKind }
        return status
    }

    /// One chunk of a file of the package, to the target (7.6). `offset`
    /// must be what the target holds of that file: else nothing is written,
    /// `written` is false, and `received` says where to go on. Never log the
    /// data.
    public func moveWrite(moveID: String, file: String, offset: UInt64, data: Data) async throws -> BNMoveWritten {
        var write = BNMoveWrite()
        write.moveID = moveID
        write.file = file
        write.offset = offset
        write.data = data
        guard case .moveWritten(let written) = try await result(of: .moveWrite(write)) else { throw Self.otherKind }
        return written
    }

    /// Builds the workspace on the target from the package (7.8). The answer
    /// is the workspace, `READY`. Sent again after a failed step, with a new
    /// command, it goes on from that step.
    @discardableResult
    public func moveInFinish(moveID: String) async throws -> BNWorkspace {
        var finish = BNMoveInFinish()
        finish.moveID = moveID
        guard case .workspace(let workspace) = try await result(of: .moveInFinish(finish)) else { throw Self.otherKind }
        return workspace
    }

    /// `delete_workspace` of the old copy of a `MOVED` workspace, or of the
    /// half-made copy of a target, with its name as the owner typed it
    /// (7.9, 7.12). `evenIfChanged`: the second typed confirmation, for an
    /// old copy that changed after its move.
    public func removeCopy(workspaceID: String, name: String, evenIfChanged: Bool) async throws {
        var delete = BNDeleteWorkspace()
        delete.workspaceID = workspaceID
        delete.name = name
        delete.evenIfChanged = evenIfChanged
        try await moveDone(.deleteWorkspace(delete))
    }

    private func moveDone(_ command: BNCommand.OneOf_Body) async throws {
        guard case .done = try await result(of: command) else { throw Self.otherKind }
    }
}

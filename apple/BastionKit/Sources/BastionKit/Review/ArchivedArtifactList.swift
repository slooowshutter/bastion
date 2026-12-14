import Foundation

/// A list belongs to one explicit visit to one archive on a verified Mac.
/// A restore followed by another archive invalidates the first visit.
public struct ArchivedArtifactList: Sendable, CustomReflectable {
    let connection: Connection
    let generation: Int
    let host: String
    let visit = UUID()
    private let archive: BNListArchivedArtifacts
    private let project: Data
    public let paths: [String]
    public let incomplete: Bool

    public var customMirror: Mirror {
        Mirror(self, children: ["count": paths.count, "incomplete": incomplete], displayStyle: .struct)
    }

    static var changed: CommandError {
        CommandError(code: .failedPrecondition, message: "The archived pages changed. Reopen the archive and choose again.")
    }

    static func target(_ workspace: BNWorkspace) -> BNListArchivedArtifacts? {
        guard workspace.state == .archived, BastionID.isValid(workspace.workspaceID),
              workspace.createdMs > 0, workspace.archivedMs > 0,
              workspace.movedMs == 0, workspace.moveID.isEmpty, workspace.movedToHostID.isEmpty else { return nil }
        var target = BNListArchivedArtifacts()
        target.workspaceID = workspace.workspaceID
        target.workspaceCreatedMs = workspace.createdMs
        target.archivedMs = workspace.archivedMs
        return target
    }

    init(_ list: BNArchivedArtifacts, workspace: BNWorkspace, connection: Connection, generation: Int, host: String) throws {
        guard list.hasArchive, Self.target(workspace) == list.archive,
              list.paths.count <= Limits.fileListPage, try list.serializedData().count <= Limits.fileListPageBytes else {
            throw Self.changed
        }
        var last = ""
        for path in list.paths {
            guard WorkspaceArtifact.accepts(path: path), last.utf8.lexicographicallyPrecedes(path.utf8) else { throw Self.changed }
            last = path
        }
        archive = list.archive
        project = Data(workspace.projectID.utf8)
        self.connection = connection
        self.generation = generation
        self.host = host
        paths = list.paths
        incomplete = list.incomplete
    }

    public func belongs(to workspace: BNWorkspace) -> Bool {
        Self.target(workspace) == archive && project.elementsEqual(workspace.projectID.utf8)
    }

    func check(_ path: String, in workspace: BNWorkspace) throws {
        guard belongs(to: workspace), paths.contains(where: { $0.utf8.elementsEqual(path.utf8) }) else { throw Self.changed }
    }
}

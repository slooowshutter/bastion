import CryptoKit
import Foundation

/// A saved copy belongs to a single verified Mac. Do not retain this list
/// across reconnects or merge responses from different visits.
public struct SavedArtifactList: Sendable, CustomReflectable {
    public struct Entry: Identifiable, Sendable, CustomReflectable {
        let wire: BNSavedArtifact
        fileprivate let visit: UUID

        public var id: String { wire.savedID }
        public var workspaceID: String { wire.source.workspaceID }
        public var createdMs: UInt64 { wire.source.workspaceCreatedMs }
        public var savedMs: UInt64 { wire.savedMs }
        public var path: String { wire.source.path }
        public var revision: String { wire.revision }

        public var customMirror: Mirror {
            Mirror(self, children: ["page": "<hidden>"], displayStyle: .struct)
        }

        func matches(_ other: Entry) -> Bool {
            wire == other.wire && path.utf8.elementsEqual(other.path.utf8)
        }

        public func belongs(to workspace: BNWorkspace) -> Bool {
            guard workspace.workspaceID == workspaceID, workspace.createdMs == createdMs,
                  workspace.movedMs == 0, workspace.moveID.isEmpty, workspace.movedToHostID.isEmpty else { return false }
            return (workspace.state == .ready && workspace.archivedMs == 0)
                || (workspace.state == .archived && workspace.archivedMs > 0)
        }
    }

    let connection: Connection
    let generation: Int
    let host: String
    let revision: String
    private let visit = UUID()
    public let entries: [Entry]

    public var customMirror: Mirror {
        Mirror(self, children: ["count": entries.count], displayStyle: .struct)
    }

    static var changed: CommandError {
        CommandError(code: .failedPrecondition, message: "The saved pages changed. Refresh and choose again.")
    }

    init(_ list: BNSavedArtifacts, connection: Connection, generation: Int, host: String) throws {
        guard (list.entries.isEmpty && list.revision.isEmpty) || BastionID.isValid(list.revision),
              list.entries.count <= Limits.fileListPage, try list.serializedData().count <= Limits.fileListPageBytes else {
            throw Self.changed
        }
        var entries = [Entry]()
        var ids = Set<String>()
        var paths = [String: Set<Data>]()
        for saved in list.entries {
            let item = Entry(wire: saved, visit: visit)
            guard BastionID.isValid(item.id), saved.hasSource, BastionID.isValid(item.workspaceID),
                  item.createdMs > 0, item.savedMs > 0, saved.bytes > 0, saved.bytes <= UInt64(Limits.fileReadMaxBytes),
                  item.revision.utf8.count == SHA256.Digest.byteCount * 2,
                  item.revision.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                  WorkspaceArtifact.accepts(path: item.path), ids.insert(item.id).inserted,
                  paths[item.workspaceID, default: []].insert(Data(item.path.utf8)).inserted else { throw Self.changed }
            if let prior = entries.last {
                guard prior.savedMs > item.savedMs || (prior.savedMs == item.savedMs && prior.id < item.id) else {
                    throw Self.changed
                }
            }
            entries.append(item)
        }
        self.connection = connection
        self.generation = generation
        self.host = host
        self.revision = list.revision
        self.entries = entries
    }

    public func entry(for workspace: BNWorkspace, path: String) -> Entry? {
        entries.first { $0.belongs(to: workspace) && $0.path.utf8.elementsEqual(path.utf8) }
    }

    func check(_ entry: Entry, in workspace: BNWorkspace) throws {
        guard entry.visit == visit, entry.belongs(to: workspace), entries.contains(where: { $0.matches(entry) }) else { throw Self.changed }
    }

    func checkChange(from old: SavedArtifactList, removing: Entry? = nil, adding: Entry? = nil) throws {
        guard connection === old.connection, generation == old.generation, host.utf8.elementsEqual(old.host.utf8),
              revision != old.revision, !revision.isEmpty,
              (adding == nil) != (removing == nil),
              old.entries.allSatisfy({ $0.id != adding?.id }), entries.allSatisfy({ $0.id != removing?.id }),
              old.entries.filter({ $0.id != removing?.id }).elementsEqual(
                entries.filter { $0.id != adding?.id }, by: { $0.matches($1) }
              ) else { throw Self.changed }
    }
}

import BastionKit

/// Keep the file list tied to the workspace totals the owner tapped. A
/// replacement connection can still have the same record and workspace IDs.
struct PhoneShipChanges: Equatable, Sendable {
    let target: PhoneArchiveTarget
    let connection: ObjectIdentifier
    let generation: Int
    let epoch: UInt32?
    let origin: String
    let base: String
    let git: BNGitState

    @MainActor
    private static func current(_ model: PhoneModel, _ key: PhoneGitKey) -> Self? {
        guard model.gitWatchers[key] != nil, let connection = model.connection(ofRecord: key.recordID),
              let target = PhoneShip.target(on: model.hosts, key), target.hostID?.isEmpty == false,
              model.hosts.count(where: { $0.id == key.recordID }) == 1,
              let host = model.hosts.first(where: { $0.id == key.recordID }), host.state == .ready,
              host.work.workspaces.count(where: { $0.workspaceID == key.workspaceID }) == 1,
              host.work.projects.count(where: { $0.projectID == target.projectID }) == 1,
              let project = host.work.projects.first(where: { $0.projectID == target.projectID }),
              let values = PhoneRoot.shipValues(of: model, key), PhoneShipTrack(values)?.changes != nil,
              var git = values.git, git.branch.utf8.elementsEqual(target.branch.utf8)
        else { return nil }
        // A periodic fetch and a check finishing don't change the workspace diff.
        git.fetchedMs = 0
        git.clearPullRequest()
        git.checkTimings = []
        return Self(target: target, connection: ObjectIdentifier(connection),
                    generation: model.modelListsConnection[key.recordID, default: 0], epoch: host.host.epoch,
                    origin: project.originURL, base: values.base, git: git)
    }

    @MainActor
    static func entry(_ model: PhoneModel, _ key: PhoneGitKey) -> PhoneChangesEntry? {
        guard let shown = current(model, key), let entry = PhoneChangesEntry.live(model, key) else { return nil }
        return PhoneChangesEntry(id: key) {
            guard shown == current(model, key), let source = entry.source(), source.connectionID == shown.connection
            else { return nil }
            return PhoneChangesSource(
                key: key, connectionID: source.connectionID, machine: source.machine,
                history: source.history,
                list: {
                    let diff = try await shown.read(on: model, source.list)
                    guard diff.base.utf8.elementsEqual(shown.base.utf8)
                            || diff.base.utf8.elementsEqual(("origin/" + shown.base).utf8) else {
                        throw PhoneCreateError(message: "The workspace base changed. Reopen Changes from Ship.")
                    }
                    return diff
                },
                file: { path, oldPath in
                    try await shown.read(on: model) { try await source.file(path, oldPath) }
                })
        }
    }

    @MainActor
    private func read<Value: Sendable>(on model: PhoneModel, _ operation: @Sendable () async throws -> Value) async throws -> Value {
        func check() throws {
            try Task.checkCancellation()
            guard self == Self.current(model, target.id) else {
                throw PhoneCreateError(message: "The workspace changed. Reopen Changes from Ship.")
            }
        }
        try check()
        let value = try await operation()
        try check()
        return value
    }
}

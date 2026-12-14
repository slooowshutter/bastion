import Combine
import Foundation

/// Supplied only by an active viewer. The host resolves workspaces from
/// this visit's current state, including workspaces which are archived.
@MainActor public struct SavedArtifactAccess {
    let workspace: BNWorkspace
    let connection: Connection
    let host: String
    let resolve: @MainActor (String) -> BNWorkspace?
    let ready: @MainActor () async throws -> Int

    public init(workspace: BNWorkspace, connection: Connection, host: String,
                resolve: @escaping @MainActor (String) -> BNWorkspace?,
                ready: @escaping @MainActor () async throws -> Int) {
        self.workspace = workspace
        self.connection = connection
        self.host = host
        self.resolve = resolve
        self.ready = ready
    }

    func lookup(_ entry: SavedArtifactList.Entry) -> BNWorkspace? {
        guard let space = resolve(entry.workspaceID), entry.belongs(to: space) else { return nil }
        return space
    }

    func check(_ space: BNWorkspace, list: SavedArtifactList? = nil) async throws -> Int {
        try Task.checkCancellation()
        let generation = try await ready()
        try Task.checkCancellation()
        guard let latest = resolve(space.workspaceID), Self.same(latest, space) else { throw ConnectionError.stopped }
        if let list {
            guard list.connection === connection, list.host.utf8.elementsEqual(host.utf8),
                  list.generation == generation else { throw ConnectionError.stopped }
        }
        return generation
    }

    static func same(_ latest: BNWorkspace, _ expected: BNWorkspace) -> Bool {
        latest.workspaceID == expected.workspaceID && latest.createdMs == expected.createdMs
            && latest.projectID.utf8.elementsEqual(expected.projectID.utf8) && latest.state == expected.state
            && latest.archivedMs == expected.archivedMs && latest.moveID.isEmpty && latest.movedMs == 0
            && latest.movedToHostID.isEmpty
    }
}

@MainActor final class SavedArtifactLibrary: ObservableObject {
    struct Choice: Identifiable {
        let item: SavedArtifactList.Entry
        let space: BNWorkspace
        let list: SavedArtifactList
        var id: String { item.id }

        @MainActor func valid(_ access: SavedArtifactAccess) -> Bool {
            guard let current = access.lookup(item) else { return false }
            return SavedArtifactAccess.same(current, space)
        }
    }

    let access: SavedArtifactAccess?
    private let current: @MainActor () -> Bool
    @Published private(set) var list: SavedArtifactList?
    @Published private(set) var browsing = false
    @Published private(set) var selection: Choice?
    @Published private(set) var message: String?
    @Published private(set) var busy = false
    @Published var confirmation: Choice?
    private(set) var task: Task<Void, Never>?

    init(access: SavedArtifactAccess?, current: @escaping @MainActor () -> Bool) {
        self.access = access
        self.current = current
    }

    var active: Bool {
        guard current() else { return false }
        guard let access, let selection else { return true }
        return selection.valid(access)
    }

    func dismiss() {
        cancel()
        list = nil
        browsing = false
    }

    func cancel() {
        task?.cancel()
        task = nil
        busy = false
        confirmation = nil
        selection = nil
        message = nil
    }

    func open() {
        guard !busy, selection == nil, active, let access else { return }
        browsing = true
        list = nil
        perform { try await Self.fetch(access) }
    }

    func choose(_ entry: SavedArtifactList.Entry, reader: WorkspaceArtifactReader) {
        guard browsing, selection == nil, !busy, active, let list, let access,
              let space = access.lookup(entry), reader.path == nil else { return }
        let choice = Choice(item: entry, space: space, list: list)
        selection = choice
        message = nil
        reader.openSaved(entry.path) { [weak self] in
            guard self?.selection?.id == entry.id, self?.active == true else { throw ConnectionError.stopped }
            _ = try await access.check(space, list: list)
            let page = try await access.connection.savedArtifact(entry, workspace: space, in: list)
            _ = try await access.check(space, list: list)
            guard self?.selection?.id == entry.id, self?.active == true else { throw ConnectionError.stopped }
            return page
        }
    }

    func saved(_ page: WorkspaceArtifact) -> Choice? {
        guard let access, let list else { return nil }
        if let selection { return selection }
        guard let entry = list.entry(for: access.workspace, path: page.path) else { return nil }
        return Choice(item: entry, space: access.workspace, list: list)
    }

    func save(_ page: WorkspaceArtifact) {
        guard active, !browsing, selection == nil, !busy, let access, saved(page) == nil else { return }
        let workspace = access.workspace
        // Saving is the first point at which the person asked to read the
        // library. An already saved path must not silently toggle or overwrite.
        let prior = list
        perform { [weak self] in
            let snapshot: SavedArtifactList
            if let prior { snapshot = prior } else { snapshot = try await Self.fetch(access) }
            if snapshot.entry(for: workspace, path: page.path) != nil { return snapshot }
            _ = try await access.check(workspace, list: snapshot)
            guard self?.active == true else { throw ConnectionError.stopped }
            let updated = try await access.connection.saveArtifact(page, workspace: workspace, in: snapshot)
            _ = try await access.check(workspace, list: updated)
            return updated
        }
    }

    func requestRemoval(_ choice: Choice) {
        guard !busy, active, let access, choice.valid(access), let list, list.revision == choice.list.revision,
              selection?.id == (browsing ? choice.id : nil) else { return }
        confirmation = choice
    }

    func remove(_ choice: Choice, reader: WorkspaceArtifactReader) {
        guard !busy, active, let access, choice.valid(access), confirmation?.id == choice.id,
              list?.revision == choice.list.revision, reader.path?.utf8.elementsEqual(choice.item.path.utf8) == true,
              selection?.id == (browsing ? choice.id : nil) else { return }
        confirmation = nil
        perform(onRemoval: reader) { [weak self] in
            _ = try await access.check(choice.space, list: choice.list)
            guard self?.active == true else { throw ConnectionError.stopped }
            let updated = try await access.connection.removeSavedArtifact(choice.item, workspace: choice.space, in: choice.list)
            _ = try await access.check(choice.space, list: updated)
            return updated
        }
    }

    private static func fetch(_ access: SavedArtifactAccess) async throws -> SavedArtifactList {
        let generation = try await access.check(access.workspace)
        let list = try await access.connection.savedArtifacts(generation: generation, expectedHostID: access.host)
        _ = try await access.check(access.workspace, list: list)
        return list
    }

    private func perform(onRemoval reader: WorkspaceArtifactReader? = nil,
                         _ work: @escaping @MainActor () async throws -> SavedArtifactList) {
        busy = true
        message = nil
        task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            guard self?.active == true else { self?.dismiss(); return }
            do {
                let updated = try await work()
                guard !Task.isCancelled, let self else { return }
                guard active else { return dismiss() }
                list = updated
                if let reader {
                    if browsing {
                        reader.back()
                        selection = nil
                    }
                    message = "Copy removed from Saved. The original file is unchanged."
                }
                busy = false
                task = nil
            } catch {
                guard !Task.isCancelled, let self else { return }
                guard active else { return dismiss() }
                if let error = error as? CommandError, error.code == .limitExceeded {
                    message = "Saved pages are full on this Mac."
                } else if error is ConnectionError || error is CancellationError {
                    message = "The Mac disconnected. Reopen Saved to check what changed."
                } else if browsing && selection == nil {
                    message = "Couldn’t verify the list of saved pages."
                } else {
                    message = "The Mac didn’t confirm the change. Reopen Saved to check the latest copy."
                }
                busy = false
                task = nil
            }
        }
    }
}

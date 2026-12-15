import Combine
import Foundation

/// Supplied only by an active viewer. The host resolves workspaces from
/// this visit's current state, including workspaces which are archived.
@MainActor public struct SavedArtifactAccess {
    let workspace: BNWorkspace?
    let connection: Connection
    let host: String
    private let candidates: (@MainActor () -> [ArchivedArtifactWorkspace])?
    let resolve: @MainActor (String) -> BNWorkspace?
    let ready: @MainActor () async throws -> Int

    public init(workspace: BNWorkspace, connection: Connection, host: String,
                archives: (@MainActor () -> [ArchivedArtifactWorkspace])? = nil,
                resolve: @escaping @MainActor (String) -> BNWorkspace?,
                ready: @escaping @MainActor () async throws -> Int) {
        self.workspace = workspace
        self.connection = connection
        self.host = host
        self.candidates = archives
        self.resolve = resolve
        self.ready = ready
    }

    /// A library opened from a Mac, with no live workspace to read or save.
    public init(connection: Connection, host: String,
                archives: @escaping @MainActor () -> [ArchivedArtifactWorkspace],
                resolve: @escaping @MainActor (String) -> BNWorkspace?,
                ready: @escaping @MainActor () async throws -> Int) {
        workspace = nil
        self.connection = connection
        self.host = host
        candidates = archives
        self.resolve = resolve
        self.ready = ready
    }

    var supportsArchives: Bool { candidates != nil }

    public func archives() -> [ArchivedArtifactWorkspace] { candidates?() ?? [] }

    func lookup(_ entry: SavedArtifactList.Entry) -> BNWorkspace? {
        guard let space = resolve(entry.workspaceID), entry.belongs(to: space) else { return nil }
        return space
    }

    func check(_ space: BNWorkspace, list: SavedArtifactList? = nil) async throws -> Int {
        let generation = try await checkVisit(list)
        guard let latest = resolve(space.workspaceID), Self.same(latest, space) else { throw ConnectionError.stopped }
        return generation
    }

    func checkLibrary(_ list: SavedArtifactList? = nil) async throws -> Int {
        if let workspace { return try await check(workspace, list: list) }
        return try await checkVisit(list)
    }

    private func checkVisit(_ list: SavedArtifactList?) async throws -> Int {
        try Task.checkCancellation()
        let generation = try await ready()
        try Task.checkCancellation()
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
    @Published private(set) var search = ArtifactLibrarySearch()
    @Published private(set) var browsing = false
    @Published private(set) var showingArchives = false
    @Published private(set) var archive: ArchivedArtifactBrowser?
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
        guard current(), archive?.current != false else { return false }
        if archive != nil, let catalog, let access, !catalog.matches(access.archives()) { return false }
        guard let access, let selection else { return true }
        return selection.valid(access)
    }

    func filter(_ text: String, visit: UUID) {
        guard visit == search.visit, active, !busy, selection == nil, archive == nil, list != nil,
              browsing || (showingArchives && catalog != nil) else { return }
        search.update(text)
    }

    func dismiss() {
        cancel()
        search = ArtifactLibrarySearch()
        list = nil
        browsing = false
        showingArchives = false
        catalog = nil
        archive = nil
    }

    func showArchives() {
        guard active, !showingArchives, selection == nil, !busy, access?.supportsArchives == true else { return }
        if browsing { dismiss() }
        showingArchives = true
    }

    @Published private(set) var catalog: ArchivedArtifactCatalog?
    @Published private(set) var scanned = 0

    func scan(_ sources: [ArchivedArtifactWorkspace]) {
        guard active, !busy, showingArchives, archive == nil, selection == nil, let access,
              access.workspace == nil, access.supportsArchives else { return }
        busy = true
        scanned = 0
        message = nil
        catalog = nil
        list = nil
        task = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do {
                var results = try ArchivedArtifactCatalog(sources)
                guard results.matches(access.archives()) else { throw ConnectionError.stopped }
                let saved = try await Self.fetch(access)
                for source in sources {
                    try Task.checkCancellation()
                    guard active, showingArchives else { throw ConnectionError.stopped }
                    let visit = ArchivedArtifactBrowser(source: source, access: access)
                    _ = try await visit.load(expectedGeneration: saved.generation)
                    try Task.checkCancellation()
                    guard visit.list?.generation == saved.generation else { throw ConnectionError.stopped }
                    try results.append(visit)
                    scanned += 1
                }
                _ = try await access.checkLibrary(saved)
                guard active, showingArchives, results.matches(access.archives()) else { throw ConnectionError.stopped }
                list = saved
                catalog = results
            } catch {
                guard !Task.isCancelled else { return }
                if error is ConnectionError || error is CancellationError {
                    message = "The Mac or its archives changed. Reopen Artifacts to check again."
                } else if let problem = error as? CommandError, problem.code == .limitExceeded {
                    message = "Too many pages to list together. Choose one workspace."
                } else {
                    message = "Couldn’t verify all the archived pages together. Try again or choose one workspace."
                }
            }
            busy = false
            task = nil
        }
    }

    func choosePage(_ id: UUID, visit: ArchivedArtifactBrowser, index: Int, path: String, reader: WorkspaceArtifactReader) {
        guard active, !busy, showingArchives, archive == nil, reader.libraryOnly, reader.atList, reader.active,
              let access, let catalog, catalog.id == id, catalog.visits.contains(where: { $0 === visit }),
              catalog.matches(access.archives()), visit.current, let names = visit.list,
              names.generation == list?.generation, names.paths.indices.contains(index),
              names.paths[index].utf8.elementsEqual(path.utf8),
              search.matches(path, workspace: visit.source.workspace.name, project: visit.source.project.name)
        else { return }
        archive = visit
        reader.enter(visit, selected: index)
    }

    func chooseArchive(_ item: ArchivedArtifactWorkspace, reader: WorkspaceArtifactReader) {
        guard showingArchives, !busy, archive == nil, active, let access, reader.atList, reader.active,
              catalog?.matches(access.archives()) != true, item.current(in: access) else { return }
        catalog = nil
        message = nil
        let visit = ArchivedArtifactBrowser(source: item, access: access)
        archive = visit
        reader.enter(visit)
    }

    func leaveArchive(reader: WorkspaceArtifactReader) {
        guard let archive, reader.path == nil else { return }
        cancel()
        if catalog == nil { list = nil }
        reader.leave(archive)
        self.archive = nil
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
        guard !showingArchives, !busy, selection == nil, active, let access else { return }
        browsing = true
        list = nil
        perform { (try await Self.fetch(access), nil) }
    }

    func choose(_ entry: SavedArtifactList.Entry, reader: WorkspaceArtifactReader) {
        guard browsing, selection == nil, !busy, active, let list, let access,
              let space = access.lookup(entry), reader.atList, reader.active,
              search.matches(entry.path, workspace: space.name) else { return }
        do { try list.check(entry, in: space) }
        catch {
            message = SavedArtifactList.changed.message
            return
        }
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
        guard let workspace = archive?.source.workspace ?? access.workspace,
              let entry = list.entry(for: workspace, path: page.path) else { return nil }
        return Choice(item: entry, space: workspace, list: list)
    }

    static let differentVersion = "A different version is saved. Open Saved to review it."

    func save(_ page: WorkspaceArtifact) {
        guard active, !browsing, selection == nil, !busy, let access, saved(page) == nil else { return }
        let visit = archive
        guard !showingArchives || visit != nil else { return }
        if let visit {
            guard let names = visit.list, page.origin == .archived(names.visit) else { return }
        } else if page.origin != .workspace { return }
        guard let workspace = visit?.source.workspace ?? access.workspace else { return }
        // Saving is the first point at which the person asked to read the
        // library. An already saved path must not silently toggle or overwrite.
        let prior = list
        perform { [weak self] in
            let snapshot: SavedArtifactList
            if let prior { snapshot = prior } else { snapshot = try await Self.fetch(access) }
            _ = try await access.check(workspace, list: snapshot)
            guard self?.active == true else { throw ConnectionError.stopped }
            if let entry = snapshot.entry(for: workspace, path: page.path) {
                guard entry.revision == page.revision else { return (snapshot, Self.differentVersion) }
                guard entry.wire.bytes == UInt64(page.html.utf8.count) else { throw SavedArtifactList.changed }
                return (snapshot, "This version was already saved.")
            }
            let updated: SavedArtifactList
            if let visit {
                guard self?.archive === visit, let names = visit.list else { throw ArchivedArtifactList.changed }
                updated = try await access.connection.saveArchivedArtifact(page, workspace: workspace, archive: names, in: snapshot)
            } else {
                updated = try await access.connection.saveArtifact(page, workspace: workspace, in: snapshot)
            }
            _ = try await access.check(workspace, list: updated)
            // Both save commands verify the exact added entry before returning.
            return (updated, visit == nil
                ? "Saved. This copy stays available after you archive the workspace."
                : "Saved a copy from the archived workspace.")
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
            return (updated, "Copy removed from Saved. The original file is unchanged.")
        }
    }

    private static func fetch(_ access: SavedArtifactAccess) async throws -> SavedArtifactList {
        let generation = try await access.checkLibrary()
        let list = try await access.connection.savedArtifacts(generation: generation, expectedHostID: access.host)
        _ = try await access.checkLibrary(list)
        return list
    }

    private func perform(onRemoval reader: WorkspaceArtifactReader? = nil,
                         _ work: @escaping @MainActor () async throws -> (SavedArtifactList, String?)) {
        busy = true
        message = nil
        task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            guard self?.active == true else { self?.dismiss(); return }
            do {
                let (updated, notice) = try await work()
                guard !Task.isCancelled, let self else { return }
                guard active else { return dismiss() }
                list = updated
                if let reader, browsing {
                    reader.back()
                    selection = nil
                }
                message = notice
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

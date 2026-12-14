import BastionKit
import Combine
import Foundation

/// A visit belongs to one workspace incarnation and one protocol connection.
/// Neither source selection nor a filter edit starts an operation.
@MainActor
final class RedisBrowserModel: ObservableObject {
    static let kinds = ["", "string", "hash", "list", "set", "zset", "stream"]

    private let workspace: BNWorkspace
    private let connection: Connection
    private let expectedHostID: String
    private let current: @MainActor () -> Bool
    private var generation: Int?
    private var closed = false
    private enum Read { case sources, first, more, key }
    private var reading: Read?
    private var pending: Task<Void, Never>?

    @Published private(set) var revision = UUID()
    @Published private(set) var pattern = ""
    private(set) var kind = ""
    private(set) var discovered = false
    private(set) var sources: [BNRedisSource] = []
    private(set) var cut = false
    private(set) var selected: BNRedisSource?
    private(set) var keys: [Data] = []
    private var seen = Set<Data>()
    private var bytes = 0
    private var cursors = Set<UInt64>()
    private var cursor: UInt64?
    private var halted: String?
    private(set) var databaseSize: UInt64?
    private(set) var detail: BNRedisKey?
    private(set) var detailReadAt: Date?
    private(set) var error: String?

    init(workspace: BNWorkspace, connection: Connection, expectedHostID: String, current: @escaping @MainActor () -> Bool) {
        self.workspace = workspace
        self.connection = connection
        self.expectedHostID = expectedHostID
        self.current = current
    }

    var busy: Bool { reading != nil }
    var canRun: Bool { !closed && !busy && selected != nil && errorForFilter == nil }
    var canNext: Bool { canRun && halted == nil && (cursor ?? 0) != 0 }
    func canOpen(_ key: Data) -> Bool {
        !closed && !busy && selected != nil && key.count <= Limits.dataCellMaxBytes && seen.contains(key)
    }

    var match: String {
        let text = pattern.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return "*" }
        return text.contains(where: { "*?[".contains($0) }) ? text : "*\(text)*"
    }

    private var errorForFilter: String? {
        guard Self.kinds.contains(kind) else { return "Choose a supported Redis type." }
        guard !pattern.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
            return "Remove control characters from the filter."
        }
        guard match.utf8.count <= Limits.dataFilterValueMaxBytes else {
            return "The pattern sent to Redis can use at most \(Limits.dataFilterValueMaxBytes.formatted()) bytes."
        }
        return nil
    }

    var progress: String? {
        switch reading {
        case .sources: return "Finding Redis sources…"
        case .first: return "Reading the first batch…"
        case .more: return "Reading the next batch…"
        case .key: return "Reading the selected key…"
        case nil: break
        }
        guard discovered else { return nil }
        guard selected != nil else {
            return sources.isEmpty ? "No Redis sources found." : "Choose a Redis source."
        }
        guard cursor != nil else { return "No keys read yet." }
        let count = keys.count == 1 ? "1 unique key" : "\(keys.count.formatted()) unique keys"
        let size = databaseSize.map { " · About \($0.formatted()) in the database" } ?? ""
        let status = halted ?? (cursor == 0 ? "Scan complete." : "More batches available.")
        return count + size + " · " + status
    }

    private var active: Bool {
        !closed && !expectedHostID.isEmpty && BastionID.isValid(workspace.workspaceID)
            && workspace.createdMs > 0 && workspace.state == .ready && workspace.archivedMs == 0
            && workspace.moveID.isEmpty && workspace.movedToHostID.isEmpty && workspace.movedMs == 0 && current()
    }

    private func accepts(_ expected: UUID) -> Bool {
        guard !closed, revision == expected else { return false }
        guard active else { retire(); return false }
        return true
    }

    /// The owner already follows changes to this Mac. Checking the local
    /// generation here sends no command and never rebinds a lost visit.
    func validate() {
        guard accepts(revision), let generation else { return }
        Task { [weak self, connection] in
            let ready = await connection.chatActionGeneration
            guard let self, !closed, self.generation == generation else { return }
            if ready != generation || !active { retire() }
        }
    }

    private func cancelRead() {
        pending?.cancel()
        pending = nil
        reading = nil
    }

    private func clearDetail() {
        detail = nil
        detailReadAt = nil
    }

    private func clearScan() {
        cancelRead()
        clearDetail()
        cursor = nil
        cursors.removeAll()
        seen.removeAll()
        keys.removeAll()
        bytes = 0
        databaseSize = nil
        halted = nil
        error = nil
    }

    private func clearSources() {
        clearScan()
        selected = nil
        kind = ""
        pattern = ""
        sources.removeAll()
        discovered = false
        cut = false
    }

    func close() {
        closed = true
        clearSources()
        revision = UUID()
    }

    private func retire() {
        close()
        error = "The Mac or workspace changed. Reopen Redis to continue."
    }

    func discover(revision: UUID) {
        guard accepts(revision), !busy else { return }
        clearSources()
        let request = BNListRedisSources.with {
            $0.workspaceID = workspace.workspaceID
            $0.workspaceCreatedMs = workspace.createdMs
        }
        start(.sources) { connection, generation, host in
            try await connection.listRedisSources(request, generation: generation, expectedHostID: host)
        } receive: { model, result in
            model.discovered = true
            model.sources = result.sources
            model.cut = result.cut
        }
    }

    func select(_ id: String, revision: UUID) {
        guard accepts(revision), discovered, selected?.sourceID != id else { return }
        clearScan()
        kind = ""
        pattern = ""
        let choices = sources.filter { $0.sourceID.utf8.elementsEqual(id.utf8) }
        selected = choices.count == 1 ? choices.first : nil
        if selected == nil, !id.isEmpty { error = "Choose a source from the current list." }
        self.revision = UUID()
    }

    func setPattern(_ value: String, revision: UUID) {
        guard accepts(revision), selected != nil, !pattern.utf8.elementsEqual(value.utf8) else { return }
        let interrupted = busy
        clearScan()
        // Keep the text field's binding live across consecutive keystrokes.
        pattern = value
        error = errorForFilter
        if interrupted { self.revision = UUID() }
    }

    func setKind(_ value: String, revision: UUID) {
        guard accepts(revision), selected != nil, value != kind else { return }
        clearScan()
        kind = value
        error = errorForFilter
        self.revision = UUID()
    }

    func run(revision: UUID) {
        guard accepts(revision), canRun else { return }
        clearScan()
        scan(0)
    }

    func next(revision: UUID) {
        guard accepts(revision), canNext, let cursor, !cursors.contains(cursor) else { return }
        scan(cursor)
    }

    private func target(_ source: BNRedisSource) -> BNRedisTarget {
        .with {
            $0.workspaceID = workspace.workspaceID
            $0.workspaceCreatedMs = workspace.createdMs
            $0.sourceID = source.sourceID
        }
    }

    private func scan(_ position: UInt64) {
        guard let selected else { return }
        let request = BNScanRedis.with {
            $0.target = target(selected)
            $0.cursor = position
            $0.pattern = match
            $0.kind = kind
        }
        start(position == 0 ? .first : .more) { connection, generation, host in
            try await connection.scanRedis(request, generation: generation, expectedHostID: host)
        } receive: { model, batch in
            model.append(batch)
        }
    }

    private func append(_ batch: BNRedisBatch) {
        let start = batch.request.cursor
        guard batch.nextCursor == 0 || (batch.nextCursor != start && !cursors.contains(batch.nextCursor)) else {
            halted = "Scan stopped."
            error = "Redis returned a repeated cursor. Start a new scan."
            return
        }
        // An entire batch fits or the previous cursor stays put. Repeated
        // raw keys, including empty and non-UTF8 names, consume no new space.
        var fresh: [Data] = []
        var unique = Set<Data>()
        var total = bytes
        let countLimit = "Stopped at the limit of \(Limits.dataSchemaObjectsMax.formatted()) keys. Narrow the filter."
        let byteLimit = "Stopped at the limit of \(Limits.dataResultBytes.formatted()) key bytes. Narrow the filter."
        for key in batch.keys where !seen.contains(key) && unique.insert(key).inserted {
            guard keys.count + fresh.count < Limits.dataSchemaObjectsMax else { halted = countLimit; return }
            guard key.count <= Limits.dataResultBytes - total else { halted = byteLimit; return }
            fresh.append(key)
            total += key.count
        }
        if start == 0, batch.hasDatabaseSize { databaseSize = batch.databaseSize }
        seen.formUnion(unique)
        keys.append(contentsOf: fresh)
        bytes = total
        cursors.insert(start)
        cursor = batch.nextCursor
        if batch.nextCursor != 0 {
            if keys.count == Limits.dataSchemaObjectsMax { halted = countLimit }
            if bytes == Limits.dataResultBytes { halted = byteLimit }
        }
    }

    func open(_ key: Data, revision: UUID) {
        guard accepts(revision), canOpen(key), let selected else { return }
        clearDetail()
        let request = BNReadRedisKey.with { $0.target = target(selected); $0.key = key }
        start(.key) { connection, generation, host in
            try await connection.readRedisKey(request, generation: generation, expectedHostID: host)
        } receive: { model, reply in
            model.detail = reply
            model.detailReadAt = Date()
        }
    }

    func closeDetail(revision: UUID) {
        guard accepts(revision) else { return }
        if reading == .key { stop(revision: revision); return }
        guard !busy, detail != nil else { return }
        clearDetail()
        self.revision = UUID()
    }

    func stop(revision: UUID) {
        guard accepts(revision), busy else { return }
        clearScan()
        error = "Stopped waiting. The server may finish the read."
        self.revision = UUID()
    }

    private func start<Value: Sendable>(
        _ operation: Read,
        read: @escaping @Sendable (Connection, Int, String) async throws -> Value,
        receive: @escaping @MainActor (RedisBrowserModel, Value) -> Void
    ) {
        let attempt = UUID()
        error = nil
        reading = operation
        revision = attempt
        pending = Task { [weak self, connection, expectedHostID] in
            let ready = await connection.chatActionGeneration
            guard self?.accepts(attempt) == true, !Task.isCancelled else { return }
            guard let ready, self?.generation == ready || (operation == .sources && self?.generation == nil) else {
                self?.retire()
                return
            }
            self?.generation = ready
            do {
                let value = try await read(connection, ready, expectedHostID)
                let stillReady = await connection.chatActionGeneration
                guard let self, accepts(attempt), !Task.isCancelled else { return }
                guard stillReady == ready else { retire(); return }
                pending = nil
                reading = nil
                receive(self, value)
                revision = UUID()
            } catch {
                let stillReady = await connection.chatActionGeneration
                guard let self, accepts(attempt), !Task.isCancelled else { return }
                guard stillReady == ready else { retire(); return }
                pending = nil
                clearSources()
                // Neither server diagnostics nor host-supplied command errors
                // are safe to display. The source might also have been replaced.
                if error is CancellationError {
                    self.error = "The Redis read was cancelled."
                } else if (error as? CommandError)?.code == .invalidArgument {
                    self.error = "The host refused this Redis request. Check that the engine is up to date."
                } else if operation == .sources {
                    self.error = "Couldn’t verify Redis sources in this workspace."
                } else {
                    self.error = "Couldn’t verify the Redis source or response. Find sources again."
                }
                revision = UUID()
            }
        }
    }
}

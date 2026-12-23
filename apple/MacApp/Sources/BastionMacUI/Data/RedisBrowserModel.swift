import BastionKit
import Combine
import Foundation

/// A visit belongs to one workspace incarnation and one protocol connection.
/// Neither source selection nor a filter edit starts an operation.
@MainActor
final class RedisBrowserModel: ObservableObject {
    static let kinds = ["", "string", "hash", "list", "set", "zset", "stream", "ReJSON-RL"]

    private let workspace: BNWorkspace
    private let connection: Connection
    private let expectedHostID: String
    private let current: @MainActor () -> Bool
    private var generation: Int?
    private var closed = false
    private enum Read { case sources, first, more, metadata, key, entries, stream, server, slowLog }
    private var reading: Read?
    private var pending: Task<Void, Never>?

    @Published private(set) var revision = UUID()
    @Published private(set) var pattern = ""
    private(set) var kind = ""
    private(set) var separator = RedisKeySeparator()
    private(set) var groupingID = UUID()
    private(set) var discovered = false
    private(set) var sources: [BNRedisSource] = []
    private(set) var cut = false
    private(set) var selected: BNRedisSource?
    private(set) var showingServer = false
    private(set) var serverFacts: BNRedisServerFacts?
    private(set) var serverReadAt: Date?
    enum SlowLog {
        case reading
        case failed(String)
        case snapshot(BNRedisSlowLog, Date, expanded: UInt64?)
    }
    private(set) var slowLog: SlowLog?
    private(set) var keys: [Data] = []
    private(set) var firstSeen: [Data: Date] = [:]
    private(set) var missingKeys = Set<Data>()
    private(set) var measurements: [Data: BNRedisMeasurement] = [:]
    private(set) var measuredAt: [Data: Date] = [:]
    private var measurementSizes: [Data: Int] = [:]
    private var measureRequest: BNReadRedisMetadata?
    private var measurementHalt: String?
    private var bytes = 0
    private var cursors = Set<UInt64>()
    private var cursor: UInt64?
    private var noNewKeys = false
    private var halted: String?
    private(set) var databaseSize: UInt64?
    private(set) var detail: BNRedisKey?
    private(set) var detailReadAt: Date?
    private(set) var error: String?

    private(set) var entries: [BNRedisEntry] = []
    private(set) var entryCount: UInt64?
    private(set) var reverse = false
    private var entryCursor: UInt64?
    private var entryCursors = Set<UInt64>()
    private var entryIDs = Set<Data>()
    private var entryBytes = 0
    private var repeated = false
    private var entryHalt: String?
    private(set) var streamGroups: [BNRedisStreamGroup] = []
    private(set) var streamEntries: [BNRedisStreamEntry] = []
    private(set) var streamRead = false
    private var streamCursor: BNRedisStreamId?
    private var streamFields = 0
    private var streamBytes = 0
    private var streamHalt: String?

    init(workspace: BNWorkspace, connection: Connection, expectedHostID: String, current: @escaping @MainActor () -> Bool) {
        self.workspace = workspace
        self.connection = connection
        self.expectedHostID = expectedHostID
        self.current = current
    }

    var busy: Bool { reading != nil }
    var canRun: Bool { !closed && !showingServer && !busy && selected != nil && errorForFilter == nil }
    var canNext: Bool { canRun && halted == nil && (cursor ?? 0) != 0 }
    var oversizedCount: Int { keys.count { $0.count > Limits.dataCellMaxBytes } }
    var measureCount: Int {
        // Resolving the current window here can re-enter SwiftUI layout.
        // measure(revision:) verifies the active visit again before starting any read.
        guard !closed, !busy, !showingServer, detail == nil, let measureRequest else { return 0 }
        return measureRequest.keys.count
    }

    func canOpen(_ key: Data) -> Bool {
        !closed && !showingServer && !busy && selected != nil && key.count <= Limits.dataCellMaxBytes && firstSeen[key] != nil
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
        case .server: return "Reading server figures…"
        case .slowLog: return "Reading slow log timings…"
        case .first: return "Reading the first batch…"
        case .more: return "Reading the next batch…"
        case .metadata: return "Measuring loaded keys…"
        case .key: return "Reading the selected key…"
        case .entries: return "Reading entries…"
        case .stream: return "Reading stream…"
        case nil: break
        }
        guard discovered, !showingServer else { return nil }
        guard selected != nil else {
            return sources.isEmpty ? "No Redis sources found." : "Choose a Redis source."
        }
        guard let cursor else { return halted ?? "No keys read yet." }
        let filtered = !kind.isEmpty || match != "*"
        let count: String
        if keys.isEmpty && cursor == 0 {
            count = filtered ? "No matching keys" : "No keys returned"
        } else if filtered {
            count = keys.count == 1 ? "1 unique match" : "\(keys.count.formatted()) unique matches"
        } else {
            count = keys.count == 1 ? "1 unique key" : "\(keys.count.formatted()) unique keys"
        }
        let size = databaseSize.map { " · Database estimate \($0.formatted())" } ?? ""
        let more = noNewKeys ? "No new keys in this batch. More batches available." : "More batches available."
        let status = halted ?? (cursor == 0 ? "Scan complete." : more)
        return count + size + " · " + status + (measurementHalt.map { " " + $0 } ?? "")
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
        clearEntries()
        clearStream()
        reverse = false
        detail = nil
        detailReadAt = nil
    }

    private func clearScan() {
        cancelRead()
        showingServer = false
        serverFacts = nil
        serverReadAt = nil
        slowLog = nil
        clearDetail()
        cursor = nil
        noNewKeys = false
        cursors.removeAll()
        firstSeen.removeAll()
        missingKeys.removeAll()
        measurements.removeAll()
        measuredAt.removeAll()
        measurementSizes.removeAll()
        measureRequest = nil
        measurementHalt = nil
        keys.removeAll()
        bytes = 0
        databaseSize = nil
        halted = nil
        error = nil
    }

    private func clearSources() {
        clearScan()
        separator = RedisKeySeparator()
        groupingID = UUID()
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
        separator = RedisKeySeparator()
        groupingID = UUID()
        kind = ""
        pattern = ""
        let choices = sources.filter { $0.sourceID.utf8.elementsEqual(id.utf8) }
        selected = choices.count == 1 ? choices.first : nil
        if selected == nil, !id.isEmpty { error = "Choose a source from the current list." }
        self.revision = UUID()
    }

    func setSeparator(_ value: String, revision: UUID) {
        guard accepts(revision), selected != nil, !showingServer else { return }
        let next = RedisKeySeparator(value)
        guard next != separator else { return }
        // Keep the walk and completed measurements. A pending read may belong
        // to a folder or key that no longer exists in the new grouping.
        if busy {
            cancelRead()
            error = "Stopped waiting. The server may finish the read."
        }
        if detail != nil { clearDetail() }
        separator = next
        groupingID = UUID()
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
        for key in batch.keys where firstSeen[key] == nil && unique.insert(key).inserted {
            guard keys.count + fresh.count < Limits.dataSchemaObjectsMax else { halted = countLimit; return }
            guard key.count <= Limits.dataResultBytes - total else { halted = byteLimit; return }
            fresh.append(key)
            total += key.count
        }
        if start == 0, batch.hasDatabaseSize { databaseSize = batch.databaseSize }
        let received = Date()
        for key in fresh { firstSeen[key] = received }
        keys.append(contentsOf: fresh)
        noNewKeys = fresh.isEmpty
        bytes = total
        cursors.insert(start)
        cursor = batch.nextCursor
        if batch.nextCursor != 0 {
            if keys.count == Limits.dataSchemaObjectsMax { halted = countLimit }
            if bytes == Limits.dataResultBytes { halted = byteLimit }
        }
        prepareMeasurement()
    }

    private func prepareMeasurement() {
        do {
            measureRequest = try measurementBatch(prefix: Data())
        } catch {
            measureRequest = nil
            measurementHalt = "Couldn’t prepare this selection for measurement. Start a new scan."
        }
    }

    // Each repeated key contributes independently to the wire size. A folder
    // narrows the walk before applying the budget, regardless of grid sort.
    private func measurementBatch(prefix: Data) throws -> BNReadRedisMetadata? {
        guard measurementHalt == nil, let selected else { return nil }
        var request = BNReadRedisMetadata.with { $0.target = target(selected) }
        var remaining = Limits.dataResultBytes - (try request.serializedData().count)
        for key in keys where key.starts(with: prefix) && measurements[key] == nil && canOpen(key) {
            let size = try BNReadRedisMetadata.with { $0.keys = [key] }.serializedData().count
            guard size <= remaining else { break }
            request.keys.append(key)
            remaining -= size
            if request.keys.count == Limits.dataPageRows { break }
        }
        return request.keys.isEmpty ? nil : request
    }

    func measure(revision: UUID) {
        guard accepts(revision), measureCount > 0, let request = measureRequest else { return }
        measure(request)
    }

    func measureFolder(prefix: Data, revision: UUID, inScope: @escaping @MainActor () -> Bool) {
        guard accepts(revision), measureCount > 0, separator.isFolder(prefix), inScope() else { return }
        do {
            if let request = try measurementBatch(prefix: prefix) {
                measure(request, inScope: inScope)
            }
        } catch {
            self.error = "Couldn’t prepare this folder for measurement. Start a new scan."
            self.revision = UUID()
        }
    }

    private func measure(_ request: BNReadRedisMetadata, inScope: @escaping @MainActor () -> Bool = { true }) {
        start(.metadata, inScope: inScope) { connection, generation, host in
            let reply = try await connection.readRedisMetadata(request, generation: generation, expectedHostID: host)
            // Count the repeated row framing too. Individual sizes let a newer
            // key read release its old row without serializing the walk again.
            let sizes = try reply.rows.map { row in
                try BNRedisMetadata.with { $0.rows = [row] }.serializedData().count
            }
            return (reply.rows, sizes)
        } receive: { model, result in
            let (rows, sizes) = result
            guard sizes.reduce(0, +) <= Limits.dataResultBytes - model.measurementSizes.values.reduce(0, +) else {
                model.measureRequest = nil
                model.measurementHalt = "Measurements stopped at the retained data limit. Narrow the filter."
                return
            }
            let received = Date()
            for (index, key) in request.keys.enumerated() {
                model.measurements[key] = rows[index]
                model.measuredAt[key] = received
                model.measurementSizes[key] = sizes[index]
                if rows[index].kind == "none" { model.missingKeys.insert(key) }
                else { model.missingKeys.remove(key) }
            }
            model.prepareMeasurement()
        }
    }

    func readServer(revision: UUID) {
        guard accepts(revision), !busy, detail == nil, let selected else { return }
        showingServer = true
        slowLog = nil
        serverFacts = nil
        serverReadAt = nil
        let request = target(selected)
        start(.server) { connection, generation, host in
            try await connection.readRedisServer(request, generation: generation, expectedHostID: host)
        } receive: { model, facts in
            model.serverFacts = facts
            model.serverReadAt = Date()
        }
    }

    func closeServer(revision: UUID) {
        guard accepts(revision), showingServer else { return }
        cancelRead()
        showingServer = false
        serverFacts = nil
        serverReadAt = nil
        slowLog = nil
        error = errorForFilter
        self.revision = UUID()
    }

    func readSlowLog(revision: UUID) {
        guard accepts(revision), showingServer, !busy, let selected else { return }
        let request = target(selected)
        slowLog = .reading
        start(.slowLog) { connection, generation, host in
            try await connection.readRedisSlowLog(request, generation: generation, expectedHostID: host)
        } receive: { model, report in
            model.slowLog = .snapshot(report, Date(), expanded: nil)
        }
    }

    func toggleSlowEntry(_ id: UInt64, revision: UUID) async {
        guard await acceptsServerAction(revision), let selected,
              case .snapshot(let report, let date, let expanded) = slowLog,
              report.target == target(selected), report.entries.contains(where: { $0.id == id }) else { return }
        slowLog = .snapshot(report, date, expanded: expanded == id ? nil : id)
        self.revision = UUID()
    }

    func closeSlowLog(revision: UUID) {
        guard slowLog != nil, accepts(revision), showingServer else { return }
        cancelRead()
        slowLog = nil
        self.revision = UUID()
    }

    var serverSources: [BNRedisSource] {
        guard showingServer, slowLog == nil, !busy, error == nil, let selected, let facts = serverFacts,
              serverReadAt != nil, facts.target == target(selected) else { return [] }
        let reported = Set(facts.databases.map(\.database))
        let matches = sources.filter {
            reported.contains(UInt64($0.database)) && $0.host.utf8.elementsEqual(selected.host.utf8)
                && $0.port == selected.port && $0.tls == selected.tls
        }
        // Different files can have canonically equivalent names. Never offer
        // two indistinguishable origins as an implicit credential choice.
        let origins = Dictionary(grouping: matches) { [$0.source.path, $0.source.key] }
        return matches.filter {
            $0.sourceID != selected.sourceID && origins[[$0.source.path, $0.source.key]]?.count == 1
        }
    }

    func selectServerSource(_ source: BNRedisSource, revision: UUID) async {
        // Refresh and discovery each replace the revision, even for identical facts.
        guard await acceptsServerAction(revision), serverSources.contains(where: {
            $0 == source && $0.source.path.utf8.elementsEqual(source.source.path.utf8)
        }) else { return }
        select(source.sourceID, revision: revision)
    }

    private func acceptsServerAction(_ revision: UUID) async -> Bool {
        guard accepts(revision), showingServer, !busy, let generation else { return false }
        let ready = await connection.chatActionGeneration
        guard accepts(revision), showingServer, !Task.isCancelled else { return false }
        guard ready == generation else { retire(); return false }
        return true
    }

    func returnToMeasurements(for source: BNRedisSource, revision: UUID) async -> Bool {
        guard await acceptsServerAction(revision), slowLog == nil, selected == source, !measurements.isEmpty else { return false }
        closeServer(revision: revision)
        return true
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
            if model.measurements.removeValue(forKey: key) != nil {
                model.measuredAt.removeValue(forKey: key)
                model.measurementSizes.removeValue(forKey: key)
                model.prepareMeasurement()
            }
            if reply.kind == "none" || (reply.hasTtlMs && reply.ttlMs == -2) {
                model.missingKeys.insert(key)
            } else {
                model.missingKeys.remove(key)
            }
        }
    }

    func closeDetail(revision: UUID) {
        guard accepts(revision) else { return }
        if reading == .key { stop(revision: revision); return }
        if reading == .entries || reading == .stream { cancelRead() }
        guard !busy, detail != nil else { return }
        clearDetail()
        self.revision = UUID()
    }

    func stop(revision: UUID) {
        guard accepts(revision), busy else { return }
        if reading == .slowLog {
            cancelRead()
            slowLog = .failed("Stopped waiting. The server may finish the read.")
            self.revision = UUID()
            return
        }
        if reading == .server || reading == .metadata {
            cancelRead()
        } else if reading == .entries || reading == .stream {
            cancelRead()
            clearEntries()
            clearStream()
        } else {
            clearScan()
        }
        error = "Stopped waiting. The server may finish the read."
        self.revision = UUID()
    }

    /// A delayed clipboard action must still belong to the key on screen.
    func copyName(_ key: BNRedisKey, revision: UUID, write: (String) -> Bool) async -> String {
        guard let generation, accepts(revision), !busy, detail == key,
              let name = RedisKeyDetail.copyableName(key.request.key) else { return "Can’t copy this key name." }
        guard await connection.chatActionGeneration == generation, !Task.isCancelled,
              accepts(revision), !busy, detail == key, let selected,
              key.request.target == target(selected), firstSeen[key.request.key] != nil
        else { return "The Redis connection or key changed." }
        return write(name) ? "Name copied." : "Couldn’t write to the clipboard."
    }

    func keyUpload(_ expected: UUID, workspaceID: String, connection link: Connection) -> Int? {
        guard active, !busy, error == nil, entryHalt == nil, streamHalt == nil, revision == expected, connection === link,
              workspace.workspaceID == workspaceID, let selected, let detail, currentLifetime,
              detail.request.target == target(selected), firstSeen[detail.request.key] != nil,
              detail.kind != "none" else { return nil }
        return generation
    }

    private var currentLifetime: Bool {
        guard let detail, let detailReadAt, detail.hasTtlMs else { return false }
        let elapsed = Date().timeIntervalSince(detailReadAt)
        return detail.ttlMs == -1 || (elapsed >= 0 && elapsed < Double(detail.ttlMs) / 1_000)
    }

    private var streamKey: BNRedisKey? {
        guard !closed, let selected, let detail, detail.kind == "stream",
              detail.request.target == target(selected), firstSeen[detail.request.key] != nil else { return nil }
        return detail
    }

    var canReadStream: Bool { !busy && streamKey != nil && currentLifetime }
    var canReadMoreStream: Bool { canReadStream && streamHalt == nil && streamCursor != nil }

    var streamProgress: String? {
        guard streamKey != nil else { return nil }
        var words: [String] = []
        if streamRead {
            let groups = streamGroups.count == 1 ? "1 group" : "\(streamGroups.count.formatted()) groups"
            let entries = streamEntries.count == 1 ? "1 entry" : "\(streamEntries.count.formatted()) entries"
            words.append("\(groups) and \(entries) loaded.")
        }
        if !currentLifetime {
            words.append("The key may have expired. Reopen it to check.")
        } else if reading == .stream {
            words.append("Reading stream…")
        } else if let streamHalt {
            words.append(streamHalt)
        } else if !streamRead {
            words.append("Stream not yet read.")
        } else if streamCursor != nil {
            words.append("Older entries may be available.")
        }
        words.append("Live data can change between reads.")
        return words.joined(separator: " ")
    }

    private func clearStream() {
        streamGroups.removeAll()
        streamEntries.removeAll()
        streamCursor = nil
        streamRead = false
        streamFields = 0
        streamBytes = 0
        streamHalt = nil
    }

    private func checkStreamTime() -> Bool {
        if currentLifetime { return true }
        cancelRead()
        clearDetail()
        error = "The key may have expired. Reopen it to check."
        revision = UUID()
        return false
    }

    func readStream(revision: UUID) {
        guard accepts(revision), !busy, let key = streamKey, checkStreamTime() else { return }
        clearStream()
        loadStream(key, before: nil)
    }

    func moreStream(revision: UUID) {
        guard accepts(revision), !busy, let key = streamKey, streamHalt == nil, let streamCursor,
              checkStreamTime() else { return }
        loadStream(key, before: streamCursor)
    }

    private func loadStream(_ key: BNRedisKey, before: BNRedisStreamId?) {
        let request = BNReadRedisStream.with {
            $0.source = key.request
            if let before { $0.before = before }
        }
        start(.stream) { connection, generation, host in
            let page = try await connection.readRedisStream(request, generation: generation, expectedHostID: host)
            // Measure only retained groups and messages, including IDs, fields
            // and metadata. The repeated request is discarded after each page.
            var retained = page
            retained.clearRequest()
            return (page, try retained.serializedData().count)
        } receive: { model, result in
            model.appendStream(result.0, bytes: result.1)
        }
    }

    private func appendStream(_ page: BNRedisStreamPage, bytes: Int) {
        // The verified page is strictly decreasing below its own cursor.
        // Match it to the last retained row before extending that sequence.
        guard let key = streamKey, page.request.source == key.request,
              (page.request.hasBefore ? page.request.before : nil) == streamCursor else {
            clearDetail()
            error = "The stream selection changed. Open the key again."
            return
        }
        let fields = page.entries.reduce(0) { $0 + $1.fields.count }
        let fieldLimit = "Incomplete. Reached the \(Limits.dataSchemaObjectsMax.formatted()) field limit."
        let byteLimit = "Incomplete. Reached the \(Limits.dataResultBytes.formatted()) byte limit."
        guard fields <= Limits.dataSchemaObjectsMax - streamFields else { streamHalt = fieldLimit; return }
        guard bytes <= Limits.dataResultBytes - streamBytes else { streamHalt = byteLimit; return }
        if !streamRead { streamGroups = page.groups }
        streamEntries.append(contentsOf: page.entries)
        streamRead = true
        streamBytes += bytes
        streamFields += fields
        streamCursor = page.entries.count == Limits.dataPageRows ? page.entries.last?.id : nil
        if streamCursor != nil {
            if streamFields == Limits.dataSchemaObjectsMax { streamHalt = fieldLimit }
            if streamBytes == Limits.dataResultBytes { streamHalt = byteLimit }
        }
    }

    private var collection: BNRedisKey? {
        guard !closed, let detail, let selected, ["hash", "set", "list", "zset"].contains(detail.kind),
              detail.request.target == target(selected), firstSeen[detail.request.key] != nil else { return nil }
        return detail
    }

    var canReadEntries: Bool { !busy && collection != nil }
    var canReadMoreEntries: Bool {
        canReadEntries && entryHalt == nil && (entryCursor ?? 0) != 0
    }

    var entryProgress: String? {
        guard collection != nil else { return nil }
        var words: [String] = []
        if let entryCount {
            words.append("\(entries.count.formatted()) of \(entryCount.formatted()) items.")
        }
        if reading == .entries {
            words.append("Reading entries…")
        } else if let entryHalt {
            words.append(entryHalt)
        } else if entryCount == nil {
            words.append("No entries read yet.")
        } else if entryCursor != 0 {
            words.append("More pages available.")
        }
        if repeated { words.append("Repeated entries shown once, as first read.") }
        words.append("Live data can change between reads.")
        return words.joined(separator: " ")
    }

    private func clearEntries() {
        entries.removeAll()
        entryCount = nil
        entryCursor = nil
        entryCursors.removeAll()
        entryIDs.removeAll()
        entryBytes = 0
        repeated = false
        entryHalt = nil
        error = nil
    }

    func setReverse(_ value: Bool, revision: UUID) {
        guard accepts(revision), value != reverse, let key = collection,
              key.kind == "list" || key.kind == "zset", !busy || reading == .entries else { return }
        cancelRead()
        clearEntries()
        reverse = value
        self.revision = UUID()
    }

    func readEntries(revision: UUID) {
        guard accepts(revision), canReadEntries else { return }
        clearEntries()
        loadEntries(0)
    }

    func moreEntries(revision: UUID) {
        guard accepts(revision), canReadMoreEntries, let entryCursor, !entryCursors.contains(entryCursor) else { return }
        loadEntries(entryCursor)
    }

    private func loadEntries(_ position: UInt64) {
        guard let key = collection else { return }
        let request = BNReadRedisEntries.with {
            $0.source = key.request
            $0.kind = key.kind
            $0.cursor = position
            $0.reverse = reverse
        }
        start(.entries) { connection, generation, host in
            try await connection.readRedisEntries(request, generation: generation, expectedHostID: host)
        } receive: { model, page in
            model.appendEntries(page)
        }
    }

    private func restartEntries() {
        clearEntries()
        error = "The collection changed between reads. Start again from the first page."
    }

    private func appendEntries(_ page: BNRedisEntries) {
        let request = page.request
        guard let key = collection, key.request == request.source, key.kind == request.kind,
              request.reverse == reverse, request.cursor == (entryCursor ?? 0),
              entryCount == nil || entryCount == page.count else { restartEntries(); return }
        guard page.nextCursor == 0 || (page.nextCursor != request.cursor && !entryCursors.contains(page.nextCursor)) else {
            entryHalt = "Incomplete. Redis repeated a cursor. Start again from the first page."
            return
        }

        // A whole page must fit. Hash and set scans may repeat keys, but a
        // repeated ranked member would make all subsequent ranks misleading.
        let countLimit = "Incomplete. Reached the \(Limits.dataSchemaObjectsMax.formatted()) item limit."
        let byteLimit = "Incomplete. Reached the \(Limits.dataResultBytes.formatted()) byte limit."
        var fresh: [BNRedisEntry] = []
        var ids = Set<Data>()
        var duplicate = false
        var total = entryBytes
        for item in page.entries {
            if key.kind != "list" {
                let id = key.kind == "hash" ? item.field : item.value
                if entryIDs.contains(id) || !ids.insert(id).inserted {
                    guard key.kind != "zset" else { restartEntries(); return }
                    duplicate = true
                    continue
                }
            }
            if key.kind == "zset", let last = fresh.last ?? entries.last {
                guard let a = Double(last.score), let b = Double(item.score) else { restartEntries(); return }
                let ordered = a == b ? last.value.lexicographicallyPrecedes(item.value) : a < b
                guard ordered != reverse else { restartEntries(); return }
            }
            let size = item.field.count + item.value.count + item.score.utf8.count
            guard entries.count + fresh.count < Limits.dataSchemaObjectsMax else { entryHalt = countLimit; return }
            guard size <= Limits.dataResultBytes - total else { entryHalt = byteLimit; return }
            total += size
            fresh.append(item)
        }

        guard UInt64(entries.count + fresh.count) <= page.count else { restartEntries(); return }
        entries.append(contentsOf: fresh)
        entryIDs.formUnion(ids)
        entryBytes = total
        repeated = repeated || duplicate
        entryCount = page.count
        entryCursors.insert(request.cursor)
        entryCursor = page.nextCursor
        if page.nextCursor == 0 {
            if UInt64(entries.count) != page.count { entryHalt = "Incomplete. The scan ended before the reported count." }
        } else if entries.count == Limits.dataSchemaObjectsMax {
            entryHalt = countLimit
        } else if total == Limits.dataResultBytes {
            entryHalt = byteLimit
        } else if entryCursors.count == Limits.dataSchemaObjectsMax {
            // Even a long sequence of empty scan pages retains cursors.
            entryHalt = "Incomplete. Reached the limit of \(Limits.dataSchemaObjectsMax.formatted()) saved cursors."
        }
    }

    private func start<Value: Sendable>(
        _ operation: Read,
        inScope: @escaping @MainActor () -> Bool = { true },
        read: @escaping @Sendable (Connection, Int, String) async throws -> Value,
        receive: @escaping @MainActor (RedisBrowserModel, Value) -> Void
    ) {
        let attempt = UUID()
        // Closing the slow log restores the previous INFO snapshot or its own refusal.
        if operation != .slowLog { error = nil }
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
            guard inScope() else { self?.stop(revision: attempt); return }
            if operation == .stream, self?.checkStreamTime() != true { return }
            do {
                let value = try await read(connection, ready, expectedHostID)
                let stillReady = await connection.chatActionGeneration
                guard let self, accepts(attempt), !Task.isCancelled else { return }
                guard stillReady == ready else { retire(); return }
                guard inScope() else { stop(revision: attempt); return }
                if operation == .stream, !checkStreamTime() { return }
                pending = nil
                reading = nil
                receive(self, value)
                revision = UUID()
            } catch {
                let stillReady = await connection.chatActionGeneration
                guard let self, accepts(attempt), !Task.isCancelled else { return }
                guard stillReady == ready else { retire(); return }
                guard inScope() else { stop(revision: attempt); return }
                if operation == .stream, !checkStreamTime() { return }
                pending = nil
                if operation == .metadata, let code = (error as? CommandError)?.code,
                   code == .toolFailed || code == .limitExceeded {
                    reading = nil
                    if code == .limitExceeded {
                        measureRequest = nil
                        measurementHalt = "The measurement batch exceeded the data limit. Narrow the filter."
                    } else {
                        self.error = "Couldn’t measure these keys. Try again."
                    }
                    revision = UUID()
                    return
                }
                if operation == .slowLog, let code = (error as? CommandError)?.code,
                   code == .toolFailed || code == .limitExceeded {
                    reading = nil
                    slowLog = .failed(code == .toolFailed
                        ? "Couldn’t read the slow log. Check the server’s permissions."
                        : "The slow log exceeded the data limit.")
                    revision = UUID()
                    return
                }
                if operation == .server, let code = (error as? CommandError)?.code,
                   code == .toolFailed || code == .limitExceeded {
                    reading = nil
                    self.error = code == .toolFailed
                        ? "Couldn’t read server figures. Check INFO permissions and try again."
                        : "The server reply exceeded the data limit."
                    revision = UUID()
                    return
                }
                // A failed page can be retried at the same cursor. An expired
                // key or changed source requires fresh discovery instead.
                if operation == .entries || operation == .stream, let code = (error as? CommandError)?.code,
                   code == .toolFailed || code == .limitExceeded {
                    reading = nil
                    if code == .limitExceeded {
                        let limit = "Incomplete. The page exceeds the data limit."
                        if operation == .stream { streamHalt = limit }
                        else { entryHalt = limit }
                    } else {
                        self.error = operation == .stream ? "Couldn’t read this stream page. Try again." : "Couldn’t read this collection page. Try again."
                    }
                    revision = UUID()
                    return
                }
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

import Foundation
import Observation

/// One open Memory page. Resolve the visible machine again after every await.
@MainActor @Observable
public final class OwnerMemoryBook {
    public struct Target: Equatable, Sendable {
        public let recordID: String
        public let connection: Connection
        public let expectedHostID: String?
        public let epoch: UInt32

        public init(recordID: String, connection: Connection, expectedHostID: String?, epoch: UInt32) {
            self.recordID = recordID
            self.connection = connection
            self.expectedHostID = expectedHostID
            self.epoch = epoch
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.recordID.utf8.elementsEqual(rhs.recordID.utf8) && lhs.connection === rhs.connection
                && lhs.expectedHostID.map { Array($0.utf8) } == rhs.expectedHostID.map { Array($0.utf8) }
                && lhs.epoch == rhs.epoch
        }
    }

    public nonisolated static let kinds: [BNOwnerMemoryKind] = [.rule, .fact, .decision, .brief, .idea]

    public nonisolated static func title(_ kind: BNOwnerMemoryKind) -> String {
        switch kind {
        case .rule: "Rules"
        case .fact: "Facts"
        case .decision: "Decisions"
        case .brief: "Briefs"
        case .idea: "Ideas"
        default: "Unknown"
        }
    }

    public nonisolated static func normalized(_ words: String) -> String? {
        guard words.utf8.count <= Limits.ideaTextMaxBytes else { return nil }
        let line = words.map { character -> Character in
            switch character {
            case "\n", "\r", "\r\n", "\u{2028}", "\u{2029}": " "
            default: character
            }
        }
        let text = String(line)
        guard !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    nonisolated static func valid(_ book: BNOwnerMemories) throws -> Bool {
        // An edit or Undo would recreate only the fields this app understands.
        guard book.unknownFields.data.isEmpty,
              BastionID.isValid(book.revision) || (book.entries.isEmpty && book.revision.isEmpty),
              book.entries.count <= Limits.ideaListMax,
              Set(book.entries.map(\.memoryID)).count == book.entries.count,
              try book.serializedData().count <= Limits.ideaListBytes else { return false }
        return book.entries.allSatisfy {
            $0.unknownFields.data.isEmpty && BastionID.isValid($0.memoryID) && kinds.contains($0.kind) && $0.learnedMs > 0
                && normalized($0.words)?.utf8.elementsEqual($0.words.utf8) == true
        }
    }

    /// A match on the owner source shows all notes but still expands folded groups.
    public struct Search: Sendable {
        private let term: String
        public var active: Bool { !term.isEmpty }

        public init(_ query: String) {
            term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        public func groups(in entries: [BNOwnerMemory]) -> [(kind: BNOwnerMemoryKind, entries: [BNOwnerMemory])] {
            let showAll = !active || "You said it".localizedStandardContains(term)
            return OwnerMemoryBook.kinds.compactMap { kind in
                let all = showAll || OwnerMemoryBook.title(kind).localizedStandardContains(term)
                let group = entries.filter { $0.kind == kind && (all || $0.words.localizedStandardContains(term)) }
                return group.isEmpty ? nil : (kind, group)
            }
        }
    }

    public func groups(matching query: String) -> [(kind: BNOwnerMemoryKind, entries: [BNOwnerMemory])] {
        Search(query).groups(in: entries)
    }

    public private(set) var target: Target?
    public private(set) var entries: [BNOwnerMemory] = []
    public private(set) var loaded = false
    public private(set) var busy = false
    public private(set) var problem: String?
    public private(set) var notice: String?
    public var selectedID: String?
    public var canUndo: Bool { restore != nil }

    private struct Restore {
        let entry: BNOwnerMemory
        let after: String
        let deadline: ContinuousClock.Instant
    }

    private var revision = ""
    private var generation: Int?
    private var restore: Restore?
    private var resolve: (@MainActor () -> Target?)?
    private var operation: Task<Void, Never>?
    private var timer: Task<Void, Never>?

    public init() {}

    public func show(_ resolve: @escaping @MainActor () -> Target?) {
        let candidate = resolve()
        if let candidate, candidate == target {
            self.resolve = resolve
            return
        }
        close()
        guard let candidate, !candidate.recordID.isEmpty else { return }
        self.resolve = resolve
        target = candidate
        reload()
    }

    public func close() {
        operation?.cancel()
        operation = nil
        resolve = nil
        target = nil
        clear()
        busy = false
        problem = nil
    }

    private func clear() {
        generation = nil
        revision = ""
        selectedID = nil
        entries = []
        loaded = false
        clearOffer()
    }

    private func clearOffer() {
        timer?.cancel()
        timer = nil
        restore = nil
        notice = nil
    }

    public func reload() {
        guard !busy, let target else { return }
        clearOffer()
        run(target, change: nil)
    }

    public func remember(_ words: String, kind: BNOwnerMemoryKind) {
        save(id: BastionID.make(), words: words, kind: kind, new: true)
    }

    public func revise(_ entry: BNOwnerMemory, words: String, kind: BNOwnerMemoryKind) {
        guard accepts(entry) else { return }
        save(id: entry.memoryID, words: words, kind: kind, new: false)
    }

    private func accepts(_ entry: BNOwnerMemory) -> Bool {
        guard !busy, loaded else { return false }
        guard let row = entries.first(where: { $0.memoryID == entry.memoryID }),
              row == entry, row.words.utf8.elementsEqual(entry.words.utf8) else {
            problem = "This memory changed. Review it before editing."
            return false
        }
        return true
    }

    public func forget(_ entry: BNOwnerMemory) {
        guard accepts(entry), let target else { return }
        run(target, change: .with {
            $0.expectedRevision = revision
            $0.forgetID = entry.memoryID
        })
    }

    public func undo() {
        guard let restore, !busy else { return }
        guard ContinuousClock.now < restore.deadline else { return clearOffer() }
        let note = restore.entry
        save(id: note.memoryID, words: note.words, kind: note.kind, new: true, after: restore.after)
    }

    private func save(id: String, words: String, kind: BNOwnerMemoryKind, new: Bool, after: String = "") {
        guard !busy, loaded, let target else { return }
        guard let line = Self.normalized(words), Self.kinds.contains(kind) else {
            problem = "Enter a shorter, nonempty memory and choose a kind."
            return
        }
        let note = BNOwnerMemory.with {
            $0.memoryID = id
            $0.words = line
            $0.kind = kind
        }
        run(target, change: .with {
            $0.expectedRevision = revision
            $0.afterID = after
            $0.action = new ? .remember(note) : .revise(note)
        })
    }

    private func current(_ host: Target) -> Bool {
        guard !Task.isCancelled else { return false }
        guard target == host, resolve?() == host else {
            close()
            return false
        }
        return true
    }

    private func run(_ host: Target, change: BNChangeOwnerMemory?) {
        guard current(host) else { return }
        let undoing = change?.remember.memoryID == restore?.entry.memoryID && restore != nil
        clearOffer()
        busy = true
        problem = nil
        operation = Task { [weak self] in
            guard let self, self.current(host) else { return }
            defer {
                if !Task.isCancelled {
                    self.busy = false
                    self.operation = nil
                }
            }
            let connection = host.connection
            do {
                guard let ready = await connection.chatActionGeneration,
                      self.generation == nil || self.generation == ready else { throw ConnectionError.stopped }
                guard self.current(host) else { return }
                var unconfirmed: String?
                if let change {
                    do {
                        try await connection.changeOwnerMemory(change, generation: ready, expectedHostID: host.expectedHostID)
                    } catch {
                        guard await connection.chatActionGeneration == ready else { throw ConnectionError.stopped }
                        unconfirmed = (error as? CommandError)?.message ?? "The save could not be verified. Review the current list."
                    }
                    guard self.current(host) else { return }
                }
                let list = try await connection.ownerMemories(generation: ready, expectedHostID: host.expectedHostID)
                guard self.current(host) else { return }
                if let unconfirmed {
                    self.problem = unconfirmed
                    if !list.entries.contains(where: { $0.memoryID == self.selectedID }) { self.selectedID = nil }
                } else if let change {
                    self.confirm(change, in: list, undoing: undoing)
                } else if !list.entries.contains(where: { $0.memoryID == self.selectedID }) {
                    self.selectedID = list.entries.first?.memoryID
                }
                self.generation = ready
                self.entries = list.entries
                self.revision = list.revision
                self.loaded = true
            } catch {
                guard self.current(host) else { return }
                self.clear()
                if let refusal = error as? CommandError {
                    self.problem = refusal.message
                } else {
                    self.problem = "Memory could not be verified. Reconnect and reload before trying again."
                }
            }
        }
    }

    private func confirm(_ change: BNChangeOwnerMemory, in list: BNOwnerMemories, undoing: Bool) {
        var expected = entries
        var offer: Restore?
        var next: String?
        var message: String
        switch change.action {
        case .remember(var note):
            let index = expected.firstIndex { $0.memoryID == change.afterID }.map { $0 + 1 } ?? 0
            note.learnedMs = list.entries.first { $0.memoryID == note.memoryID }?.learnedMs ?? 0
            expected.insert(note, at: index)
            next = note.memoryID
            message = undoing ? "Restored" : "Remembered"
        case .revise(var note):
            guard let index = expected.firstIndex(where: { $0.memoryID == note.memoryID }) else { return }
            message = expected[index].kind == note.kind ? "Saved your words" : "Moved to \(Self.title(note.kind))"
            note.learnedMs = expected[index].learnedMs
            expected[index] = note
            next = note.memoryID
        case .forgetID(let id):
            guard let index = expected.firstIndex(where: { $0.memoryID == id }) else { return }
            let removed = expected.remove(at: index)
            let after = index > 0 ? expected[index - 1].memoryID : ""
            offer = Restore(entry: removed, after: after, deadline: .now.advanced(by: .seconds(Limits.chiefUndoWait)))
            next = expected.indices.contains(index) ? expected[index].memoryID : expected.last?.memoryID
            message = "Forgotten"
        case nil: return
        }
        guard list.revision != change.expectedRevision, !list.revision.isEmpty,
              expected.elementsEqual(list.entries, by: { $0 == $1 && $0.words.utf8.elementsEqual($1.words.utf8) }) else {
            selectedID = nil
            problem = "Memory changed again. Review the latest list."
            return
        }
        selectedID = next
        notice = message
        if let offer {
            restore = offer
            let deadline = offer.deadline
            timer = Task { [weak self] in
                do { try await Task.sleep(until: deadline, clock: .continuous) }
                catch is CancellationError { return }
                catch { self?.problem = "The Undo timer stopped." }
                guard self?.restore?.deadline == deadline else { return }
                self?.clearOffer()
            }
        }
    }
}

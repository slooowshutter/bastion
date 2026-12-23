import BastionKit
import Observation
import SwiftUI

/// A visit belongs to one visible Dashboard and one verified Mac. Replacing
/// even the socket of that Mac retires the editor and all of its callbacks.
@MainActor @Observable
final class DashboardMemory {
    struct Mac: Identifiable, Equatable {
        let id: String
        let name: String
    }

    private struct Visit: Equatable {
        let machine: LiveMachineTarget
        let epoch: UInt32
        let forward: Int
    }

    // The app registers a weak follower once per Dashboard, not once per visit.
    private static var sources: [ObjectIdentifier: DashboardMemory] = [:]
    @ObservationIgnored private weak var owner: DashboardModel?

    static func of(_ model: DashboardModel) -> DashboardMemory {
        sources = sources.filter { $0.value.owner != nil }
        let key = ObjectIdentifier(model)
        if let source = sources[key] { return source }
        let source = DashboardMemory()
        source.owner = model
        sources[key] = source
        return source
    }

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private weak var model: DashboardModel?
    @ObservationIgnored private var visit: Visit?
    private(set) var macs: [Mac] = []
    private(set) var selected: String?
    private(set) var reading: DashboardMemoryReading?

    func show(_ model: DashboardModel) {
        guard model.page == .memory, !model.isFixture, let app = model.registeredApp() else { close(); return }
        if self.app !== app {
            close()
            self.app = app
            app.followChanges { [weak self, weak app] in
                guard let self, self.model != nil, self.app === app else { return }
                self.refresh()
            }
        }
        self.model = model
        refresh()
    }

    func close() {
        model = nil
        selected = nil
        macs = []
        retire()
    }

    private func retire() {
        visit = nil
        reading?.close()
        reading = nil
    }

    func choose(_ id: String) {
        guard macs.contains(where: { $0.id.utf8.elementsEqual(id.utf8) }) else { return }
        selected = id
        refresh()
    }

    private func live() -> Visit? {
        guard let app, let model, model.page == .memory, !model.isFixture, model.registeredApp() === app,
              let id = selected, let machine = LiveMachineTarget.resolve(id, in: app),
              let epoch = app.hosts[id]?.state.epoch else { return nil }
        if let window = model.owner {
            guard window.work === app.work, let board = window.dashboard,
                  board.isInHome || board.isInFront else { return nil }
        }
        return Visit(machine: machine, epoch: epoch, forward: model.forward)
    }

    func refresh() {
        guard let app, let model, model.page == .memory, model.registeredApp() === app else { close(); return }
        let rows = app.order.compactMap { id -> Mac? in
            guard let record = app.hosts[id]?.record, record.id.utf8.elementsEqual(id.utf8),
                  app.order.filter({ $0 == id }).count == 1 else { return nil }
            let name = record.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return Mac(id: id, name: PairSheetModel.shown(name.isEmpty ? record.shortName : name))
        }
        let choices = rows.map { mac in
            guard !mac.name.isEmpty, !rows.contains(where: { $0.id != mac.id && $0.name == mac.name }) else {
                return Mac(id: mac.id, name: "\(mac.name) (\(PairSheetModel.shown(mac.id)))")
            }
            return mac
        }
        if macs != choices { macs = choices }
        if selected == nil { selected = macs.first(where: { $0.id == app.work.currentHostID })?.id ?? macs.first?.id }
        let next = live()
        guard next != visit || (next != nil && reading?.book.target == nil) else { return }
        retire()
        guard let next else { return }
        visit = next
        let reading = DashboardMemoryReading()
        reading.machineName = macs.first { $0.id.utf8.elementsEqual(next.machine.record.id.utf8) }?.name
        self.reading = reading
        reading.book.show { [weak self, weak reading] in
            guard let self, let reading, self.reading === reading, let visit = self.visit,
                  self.live() == visit else { return nil }
            let record = visit.machine.record
            return .init(recordID: record.id, connection: visit.machine.connection,
                         expectedHostID: record.isLocal ? nil : record.firstHostID, epoch: visit.epoch)
        }
    }
}

@MainActor @Observable
final class DashboardMemoryReading {
    enum Row: Hashable {
        case group(BNOwnerMemoryKind), note(String)
    }

    struct Draft {
        let entry: BNOwnerMemory?
        var words: String
        var kind: BNOwnerMemoryKind
    }

    let book = OwnerMemoryBook()
    var guessed = false
    var machineName: String?
    var query = "" {
        didSet { search = OwnerMemoryBook.Search(query) }
    }
    private(set) var search = OwnerMemoryBook.Search("")
    var folded = Set<BNOwnerMemoryKind>()
    var cursor: Row?
    var sheet = false
    var draft: Draft?
    private var submitted = false

    var groups: [(kind: BNOwnerMemoryKind, entries: [BNOwnerMemory])] {
        search.groups(in: book.entries)
    }

    func enterList() -> Bool {
        let visible = groups
        if let first = visible.first(where: { !collapsed($0.kind) })?.entries.first {
            cursor = .note(first.memoryID)
        } else if let first = visible.first {
            cursor = .group(first.kind)
        } else {
            return false
        }
        return true
    }

    var selected: BNOwnerMemory? {
        guard !guessed else { return nil }
        for group in groups where !collapsed(group.kind) {
            if let entry = group.entries.first(where: { $0.memoryID == book.selectedID }) { return entry }
        }
        return nil
    }

    func collapsed(_ kind: BNOwnerMemoryKind) -> Bool {
        !search.active && folded.contains(kind)
    }

    func close() {
        machineName = nil
        draft = nil
        submitted = false
        query = ""
        sheet = false
        cursor = nil
        folded = []
        book.close()
    }

    func begin(_ entry: BNOwnerMemory? = nil) {
        guard book.loaded, !book.busy, draft == nil else { return }
        if let entry, !matches(entry) { return }
        let kind = entry?.kind ?? selected?.kind ?? .rule
        guessed = false
        draft = Draft(entry: entry, words: entry?.words ?? "", kind: kind)
    }

    func matches(_ entry: BNOwnerMemory) -> Bool {
        guard let note = selected else { return false }
        return note == entry && note.words.utf8.elementsEqual(entry.words.utf8)
    }

    func save() {
        guard let draft, !book.busy, book.loaded, let words = OwnerMemoryBook.normalized(draft.words) else { return }
        if let entry = draft.entry {
            guard matches(entry) else { return }
            if entry.kind == draft.kind && words.utf8.elementsEqual(entry.words.utf8) {
                self.draft = nil
                return
            }
            book.revise(entry, words: draft.words, kind: draft.kind)
        } else {
            book.remember(draft.words, kind: draft.kind)
        }
        submitted = book.busy
    }

    func finished() {
        guard !book.busy else { return }
        defer { submitted = false }
        guard book.loaded else {
            draft = nil
            sheet = false
            query = ""
            cursor = nil
            return
        }
        guard let chosen = book.entries.first(where: { $0.memoryID == book.selectedID }) else {
            sheet = false
            if draft?.entry != nil { draft = nil }
            cursor = nil
            return
        }
        if book.problem != nil {
            // A refused write also refreshes this list. A paired device may
            // have changed the same ID, even moving it outside the search.
            if let original = draft?.entry, !matches(original) { draft = nil }
            if selected == nil { sheet = false; cursor = nil }
            return
        }
        if submitted, book.notice != nil, let draft, OwnerMemoryBook.normalized(draft.words)?.utf8.elementsEqual(chosen.words.utf8) == true,
           chosen.kind == draft.kind, draft.entry == nil || draft.entry?.memoryID == chosen.memoryID {
            self.draft = nil
        }
        if book.notice != nil {
            guessed = false
            query = ""
            folded.remove(chosen.kind)
        }
        cursor = .note(chosen.memoryID)
    }

    func pick(_ row: Row, compact: Bool) {
        guard draft == nil, !book.busy, !guessed else { return }
        switch row {
        case .group(let kind):
            guard !search.active else { return }
            if !folded.insert(kind).inserted { folded.remove(kind) }
        case .note(let id):
            guard groups.contains(where: { !collapsed($0.kind) && $0.entries.contains { $0.memoryID == id } }) else { return }
            book.selectedID = id
            sheet = compact
        }
        cursor = row
    }

    /// The caller is a focused SwiftUI list. Nothing installs a window or
    /// application key monitor, and typing in either field stays local to it.
    func navigate(_ key: KeyEquivalent, compact: Bool) -> Bool {
        guard draft == nil, !book.busy, book.loaded, !guessed else { return false }
        let rows = groups.flatMap { group -> [Row] in
            [Row.group(group.kind)] + (collapsed(group.kind) ? [] : group.entries.map { Row.note($0.memoryID) })
        }
        let current = cursor ?? selected.map { .note($0.memoryID) }
        let notesOnly = key == "j" || key == "k"
        let available = notesOnly ? rows.filter { if case .note = $0 { true } else { false } } : rows
        guard !available.isEmpty else { return false }
        let index = current.flatMap { available.firstIndex(of: $0) }
        switch key {
        case .upArrow, .downArrow, .home, .end, "j", "k":
            let forward = key == .downArrow || key == "j"
            let next: Int
            if key == .home { next = 0 }
            else if key == .end { next = available.count - 1 }
            else if let index { next = min(max(0, index + (forward ? 1 : -1)), available.count - 1) }
            else { next = forward ? 0 : available.count - 1 }
            cursor = available[next]
            if notesOnly { pick(available[next], compact: compact) }
        case .space, .return:
            guard let index else { return false }
            pick(available[index], compact: compact)
        case .leftArrow, .rightArrow:
            guard let index, case .group(let kind)? = available[...index].last(where: {
                if case .group = $0 { true } else { false }
            }) else { return false }
            if collapsed(kind) == (key == .rightArrow) { pick(.group(kind), compact: compact) }
        case .delete, .deleteForward:
            guard let index, case .note(let id) = available[index],
                  let entry = book.entries.first(where: { $0.memoryID == id }) else { return false }
            book.forget(entry)
        default: return false
        }
        return true
    }
}

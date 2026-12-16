import AppKit
import Foundation
import Combine
import ImageIO
import BastionKit

// Card A1002. What the Dashboard's Ideas page knows (CONTRACTS-10.md 7.1): the
// ideas of every connected host (`list_ideas`, each without its transcript),
// newest first, and the whole idea in front (`read_idea`). It reads them when
// the page comes forward and on Refresh, never on a clock. Each row is keyed
// by its host and its ID; the idea in front is the one picked, kept by its
// key through a refresh. A read of the idea in front belongs to the selection
// it was made for: its answer is dropped once another idea is picked or read.
// Card A1102: an idea said in a talk (`talk_id`) opens its talk on the Talks
// page, and an idea of a talk there opens here, in front.
// Card A1503 (CONTRACTS-15.md 6): an idea can change (`edited_ms`), so a whole
// idea older than the list's is read again. The photos of the idea in front
// are read with `read_idea_photo`, each once while the page lives, whatever
// the selection is when its answer comes; one that fails stays failed until
// Refresh, so a host that cannot give it is not asked again and again.
// Card A1802 (CONTRACTS-18.md 6.2): the page lists the ideas and the posts
// bookmarked on X together (`DashboardX`), newest first, each by when it came
// (an idea when it was saved, a post when it was bookmarked), filtered by
// kind (All, Ideas, X), by a folder of X, and by a search. One item is in
// front, an idea or a post; a link opens either.
// Card A1804 (CONTRACTS-18.md 11.4): Unread and a category filter the posts
// as a folder does: the list then shows posts only.

/// One idea of the list.
struct DashboardIdeaRow: Equatable, Identifiable {
    let id: DashboardRowKey
    /// As `list_ideas` gave it: its transcript is empty.
    let idea: BNIdea

    var isVoice: Bool { idea.source == "voice" }

    /// Card A1503. Sent from the share sheet of the phone (CONTRACTS-15.md 5.2).
    var isShared: Bool { idea.source == "shared" }

    /// Card A1503. Its link: nil when it has none, or one that is not a web link.
    var link: DashboardIdeaLink? { DashboardIdeaLink(idea.url) }

    /// Card A1102. The talk it was said in, on its own host; nil for an idea typed, or of version 1.
    var talk: DashboardRowKey? { idea.talkID.isEmpty ? nil : DashboardRowKey(hostID: id.hostID, id: idea.talkID) }

    /// The title on one line, never a control or a line break.
    var title: String {
        let title = PairSheetModel.shown(idea.title)
        return title.isEmpty ? "Untitled idea" : title
    }

    /// The first line of its summary, else of its body: what the row says under the title.
    var firstLine: String {
        for text in [idea.summary, idea.body] {
            if let line = text.split(whereSeparator: \.isNewline).lazy.map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) {
                return PairSheetModel.shown(Self.bare(line))
            }
        }
        return ""
    }

    /// Card A1802. The search finds an idea by its title, its body and its summary. `query` is folded already.
    func matches(_ query: String) -> Bool {
        query.isEmpty || [idea.title, idea.body, idea.summary].contains { DashboardIdeas.folded($0).contains(query) }
    }

    /// A line without the marks of a list that the agent may write ("- ", "• ", "1. ").
    static func bare(_ line: String) -> String {
        for mark in ["- ", "• ", "* "] where line.hasPrefix(mark) { return String(line.dropFirst(mark.count)) }
        if let dot = line.firstIndex(of: "."), line[..<dot].allSatisfy(\.isNumber), !line[..<dot].isEmpty {
            return line[line.index(after: dot)...].trimmingCharacters(in: .whitespaces)
        }
        return line
    }
}

/// Card A1503. The link of an idea as the page shows it: its site, then its path, each on one line.
struct DashboardIdeaLink: Equatable {
    let url: URL
    /// The host without "www.": "x.com".
    let site: String
    /// The path and the query: "/status/1859?lang=en"; empty for the site itself.
    let path: String

    /// Nil for an empty link, and for anything but an `http` or `https` link with a host: the page opens only those.
    init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = parts.host, !host.isEmpty, let url = parts.url
        else { return nil }
        self.url = url
        let lower = host.lowercased()
        site = PairSheetModel.shown(lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower)
        var path = parts.percentEncodedPath == "/" ? "" : parts.percentEncodedPath
        if let query = parts.percentEncodedQuery, !query.isEmpty { path += "?" + query }
        self.path = PairSheetModel.shown(path.removingPercentEncoding ?? path)
    }
}

/// Card A1503. One photo of an idea, as the page holds it while it lives.
enum DashboardIdeaPhotoState: Equatable {
    /// Its `read_idea_photo` is on its way.
    case reading
    case shown(DashboardIdeaPhotoImage)
    /// Why it could not be read or drawn.
    case failed(String)
}

/// Card A1503. A photo that came: a small image for its thumbnail, made once, and its bytes for the sheet.
final class DashboardIdeaPhotoImage: Equatable {
    let thumbnail: CGImage
    let data: Data

    /// The long edge of a thumbnail, in pixels: a square of 120 points at 2x, from a photo as tall as a screenshot.
    static let thumbnailEdge = 640

    /// Nil when `data` is not an image.
    init?(_ data: Data) {
        guard let thumbnail = Self.image(data, edge: Self.thumbnailEdge) else { return nil }
        self.thumbnail = thumbnail
        self.data = data
    }

    /// The photo whole, at most `edge` pixels long, turned as it was taken.
    var large: CGImage? { Self.image(data, edge: Limits.ideaPhotoMaxEdge) }

    /// `data` decoded with its long edge at most `edge`: ImageIO reads a JPEG at a fraction of its size, so a
    /// thumbnail never holds the whole photo in memory.
    private static func image(_ data: Data, edge: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: edge, kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func == (lhs: DashboardIdeaPhotoImage, rhs: DashboardIdeaPhotoImage) -> Bool { lhs === rhs }
}

/// One turn of a talk: "Owner: …" is the owner's, "Agent: …" the voice agent's.
struct DashboardTranscriptTurn: Equatable, Identifiable {
    enum Speaker: Equatable {
        case owner, agent
    }

    let id: Int
    /// Nil: a line with no speaker before it.
    let speaker: Speaker?
    let text: String

    /// The turns of a transcript, one "Owner: …" or "Agent: …" line for each (CONTRACTS-10.md, `SaveIdea`). A line
    /// with no speaker goes on the turn before it; a hidden character shows as its mark.
    static func turns(_ transcript: String) -> [DashboardTranscriptTurn] {
        var turns: [(speaker: Speaker?, text: String)] = []
        for line in transcript.split(separator: "\n", omittingEmptySubsequences: false) {
            let text = String(line)
            if let said = said(text, by: "Owner:") {
                turns.append((.owner, said))
            } else if let said = said(text, by: "Agent:") {
                turns.append((.agent, said))
            } else if text.trimmingCharacters(in: .whitespaces).isEmpty {
                continue
            } else if let last = turns.indices.last {
                turns[last].text += "\n" + text
            } else {
                turns.append((nil, text))
            }
        }
        return turns.enumerated().map { DashboardTranscriptTurn(id: $0.offset, speaker: $0.element.speaker, text: ChatRows.mark($0.element.text)) }
    }

    private static func said(_ line: String, by speaker: String) -> String? {
        guard line.hasPrefix(speaker) else { return nil }
        return line.dropFirst(speaker.count).trimmingCharacters(in: .whitespaces)
    }
}

/// The idea in front as `read_idea` gave it: its texts as the page shows them, and its talk in turns.
struct DashboardIdeaWhole: Equatable {
    let idea: BNIdea
    let body: String
    let summary: String
    let turns: [DashboardTranscriptTurn]

    init(_ idea: BNIdea) {
        self.idea = idea
        body = ChatRows.mark(idea.body.trimmingCharacters(in: .whitespacesAndNewlines))
        summary = ChatRows.mark(idea.summary.trimmingCharacters(in: .whitespacesAndNewlines))
        turns = DashboardTranscriptTurn.turns(idea.transcript)
    }
}

/// The ideas of a time, as the list groups them: today, yesterday, the week, the month, then each month.
struct DashboardIdeaSection: Equatable, Identifiable {
    var id: String { title }
    let title: String
    let rows: [DashboardIdeaRow]
}

/// Card A1802. What the list shows: ideas, posts from X, or both.
enum DashboardIdeasKind: String, CaseIterable, Sendable {
    case all, ideas, x

    var label: String {
        switch self {
        case .all: "All"
        case .ideas: "Ideas"
        case .x: "X"
        }
    }
}

/// Card A1802. A row of the list: an idea, or a post bookmarked on X.
enum DashboardIdeasItem: Equatable, Identifiable {
    case idea(DashboardIdeaRow)
    case post(DashboardXRow)

    enum ID: Hashable {
        case idea(DashboardRowKey)
        case post(DashboardRowKey)

        var key: DashboardRowKey {
            switch self {
            case .idea(let key), .post(let key): key
            }
        }
    }

    var id: ID {
        switch self {
        case .idea(let row): .idea(row.id)
        case .post(let row): .post(row.id)
        }
    }

    /// When it came: an idea when it was saved, a post when it was bookmarked.
    var ms: Int64 {
        switch self {
        case .idea(let row): row.idea.createdMs
        case .post(let row): row.savedMs
        }
    }

    /// Newest first; at the same moment, a post before an idea, posts by their order of X, ideas by their ID.
    static func newer(_ a: DashboardIdeasItem, _ b: DashboardIdeasItem) -> Bool {
        if a.ms != b.ms { return a.ms > b.ms }
        switch (a, b) {
        case (.post(let a), .post(let b)): return (a.post.seq, a.id.hostID) > (b.post.seq, b.id.hostID)
        case (.idea(let a), .idea(let b)): return a.id.id > b.id.id
        case (.post, .idea): return true
        case (.idea, .post): return false
        }
    }
}

/// The Ideas page's data and its reads, kept with the Dashboard's model while it lives.
@MainActor
final class DashboardIdeas: ObservableObject {
    @Published private(set) var lists = DashboardHostLists<BNIdea>()
    /// A palette result belongs to the connection that supplied its list.
    private(set) var loadedConnections: [String: ObjectIdentifier] = [:]
    private(set) var listedOn: [String: DashboardIdeaDelete.Mac] = [:]
    private(set) var readOn: [DashboardRowKey: DashboardIdeaDelete.Mac] = [:]
    private var photoOwners: [DashboardRowKey: Set<DashboardRowKey>] = [:]
    private var photoReads: [DashboardRowKey: UUID] = [:]
    /// The idea the owner picked; nil: the newest.
    @Published private(set) var picked: DashboardRowKey?
    /// The whole ideas read so far, by key. An idea changes only by an edit on the phone (CONTRACTS-15.md 2.2): a
    /// list that holds a later `edited_ms` makes it read again.
    @Published private(set) var wholes: [DashboardRowKey: DashboardIdeaWhole] = [:]
    /// Card A1503. The photos read so far, by their idea's host and their ID: each read once while the page lives.
    @Published private(set) var photos: [DashboardRowKey: DashboardIdeaPhotoState] = [:]
    /// The idea whose `read_idea` is on its way.
    @Published private(set) var reading: DashboardRowKey?
    /// Why the idea in front could not be read.
    @Published private(set) var readError: (key: DashboardRowKey, text: String)?
    /// The number of the last read of an idea: the answer of another is dropped.
    private(set) var readNumber = 0
    /// Card A1102. The idea a link opened: the list shows its row once it holds it.
    @Published var reveal: DashboardRowKey?
    /// Card A1802. The item the owner picked, an idea or a post; nil: the newest.
    @Published private(set) var selection: DashboardIdeasItem.ID? {
        didSet { buildVisit = UUID() }
    }
    private(set) var buildVisit = UUID()
    var canOpenBuild: Bool { ideasVisible && newIdea == nil && deletePrompt == nil }
    /// Card A1802. The post a link opened: the list shows its row once it holds it.
    @Published var revealPost: DashboardRowKey?
    /// Card A1802. What the list shows, and the words searched.
    @Published private(set) var kind = DashboardIdeasKind.all {
        didSet {
            readsAll()
            // The page strip also follows X when selected inside the list.
            if (kind == .x) != (oldValue == .x), dashboard?.page == .ideas {
                dashboard?.objectWillChange.send()
            }
        }
    }
    @Published private(set) var query = ""
    /// The list oldest first; false: newest first. Oldest first reads every older post, so the oldest is on top.
    @Published var oldestFirst = false {
        didSet { readsAll() }
    }

    private(set) weak var dashboard: DashboardModel?
    private static let kept = NSMapTable<DashboardModel, DashboardIdeas>.weakToStrongObjects()

    /// Drawing the navigation must not create a page or start watching its hosts.
    static func existing(_ dashboard: DashboardModel) -> DashboardIdeas? {
        kept.object(forKey: dashboard)
    }

    /// The ideas of the page of `dashboard`, made once.
    static func of(_ dashboard: DashboardModel) -> DashboardIdeas {
        if let ideas = existing(dashboard) { return ideas }
        let ideas = DashboardIdeas(dashboard: dashboard)
        kept.setObject(ideas, forKey: dashboard)
        return ideas
    }

    private init(dashboard: DashboardModel) {
        self.dashboard = dashboard
        // A connected Mac may appear or disappear without changing any row on this page.
        watchHosts = dashboard.owner?.work?.objectWillChange.sink { [weak self] in
            guard let self else { return }
            let current = self.newIdeaHosts
            if let prompt = self.deletePrompt, self.deleteMac(prompt.target.row.id.hostID) != prompt.target.mac {
                self.retireDelete()
            }
            if self.previousHosts != current {
                self.previousHosts = current
                if self.dashboard?.page == .ideas { self.objectWillChange.send() }
            }
        }
    }

    private var watchHosts: AnyCancellable?
    private var previousHosts: [DashboardNewIdeaHost]?

    var commands: DashboardCommands? { dashboard.flatMap(DashboardCommands.of) }

    @Published private(set) var newIdea: DashboardNewIdea?
    @Published private(set) var quickIdea = DashboardNewIdea("")
    @Published private(set) var deletePrompt: DashboardIdeaDelete.Prompt?
    @Published private(set) var deleteNotice: String?
    @Published private(set) var sendingDelete: DashboardRowKey?
    private var presentedDelete: UUID?
    private var refusedDelete: (key: DashboardRowKey, list: Int)?

    var deleting: DashboardRowKey? { sendingDelete ?? deletePrompt?.target.row.id }

    func canAskToDelete(_ key: DashboardRowKey) -> Bool {
        deleting == nil && !(refusedDelete?.key == key && refusedDelete?.list == lists.read)
    }

    func askToDelete(_ target: DashboardIdeaDelete, generation: Int) {
        guard canAskToDelete(target.row.id), deleteTarget(target.row, hitTest: true) == target else { return }
        deleteNotice = nil
        deletePrompt = .init(target: target, generation: generation)
    }

    func presentedDelete(_ id: UUID) {
        if deletePrompt?.id == id { presentedDelete = id }
    }

    func cancelDelete(_ id: UUID) {
        guard sendingDelete == nil, deletePrompt?.id == id else { return }
        retireDelete()
    }

    func retireDelete() {
        guard deletePrompt != nil else { return }
        presentedDelete = nil
        deletePrompt = nil
    }

    func confirmDelete(_ id: UUID) {
        guard let prompt = deletePrompt, prompt.id == id, presentedDelete == id, sendingDelete == nil else { return }
        let target = prompt.target
        guard deleteTarget(target.row, hitTest: true) == target else {
            retireDelete()
            return
        }
        sendingDelete = target.row.id
        Task { [weak self] in
            let connection = target.machine.connection
            let ready = await connection.chatActionGeneration
            guard let self else { return }
            defer {
                self.sendingDelete = nil
                if self.deletePrompt?.id == id { self.retireDelete() }
            }
            guard self.presentedDelete == id, self.deleteTarget(target.row, hitTest: true) == target else { return }
            guard ready == prompt.generation else {
                self.deleteNotice = DashboardIdeaDelete.unavailable
                return
            }
            let problem: String?
            do {
                try await connection.deleteIdea(target.request, generation: prompt.generation, expectedHostID: target.machine.welcome)
                problem = nil
            } catch {
                problem = DashboardIdeaDelete.problem(error)
            }
            let current = await connection.chatActionGeneration
            guard self.presentedDelete == id, self.deleteTarget(target.row, hitTest: true) == target else { return }
            if let failure = current == prompt.generation ? problem : DashboardIdeaDelete.unavailable {
                self.refusedDelete = (target.row.id, target.list)
                self.deleteNotice = failure
                return
            }
            self.removeSavedIdea(target.row)
        }
    }

    private func removeSavedIdea(_ row: DashboardIdeaRow) {
        let key = row.id
        retireDelete()
        lists.remove(onHost: key.hostID) { $0 == row.idea }
        wholes[key] = nil
        readOn[key] = nil
        if reading == key { readNumber += 1; reading = nil }
        if readError?.key == key { readError = nil }
        if picked == key { picked = nil }
        if selection == .idea(key) { selection = nil }
        if reveal == key { reveal = nil }
        for photo in photoOwners.keys where photoOwners[photo]?.contains(key) == true {
            photoOwners[photo]?.remove(key)
            if photoOwners[photo]?.isEmpty == true {
                photoOwners[photo] = nil
                photoReads[photo] = nil
                photos[photo] = nil
            }
        }
        if let dashboard { DashboardTalks.removeIdea(row, in: dashboard) }
        refresh(again: true)
        deleteNotice = "Idea deleted."
    }

    // Only on a user action or its reply. Hit-testing from a SwiftUI body re-enters layout.
    private func quickIdeaVisible(in visit: Int) -> Bool {
        guard let dashboard, dashboard.forward == visit, ideasVisible, kind != .x, newIdea == nil, deletePrompt == nil else { return false }
        guard let owner = dashboard.owner else { return true }
        guard let board = owner.dashboard, board.allowsPresentationAction,
              let window = board.presentationWindow, !dashboard.needsYou.windowHidden,
              !owner.root.hasSheet, !owner.palette.isOpen, window.attachedSheet == nil,
              owner.dock.draggedPanel == nil, owner.dock.renaming == nil, NSApp.modalWindow == nil,
              dashboard.registeredApp()?.anySheetOpen() != true else { return false }
        return !PageCover.isCovered(board.view)
    }

    var newIdeaHosts: [DashboardNewIdeaHost] {
        guard let commands else { return [] }
        let chips = commands.hosts().map(\.chip)
        let byName = Dictionary(grouping: chips, by: \.name)
        let byID = Dictionary(grouping: chips, by: \.id)
        return chips.compactMap { chip in
            guard !chip.id.isEmpty, byID[chip.id]?.count == 1, commands.isReady(chip.id) else { return nil }
            let name = chip.name.isEmpty ? chip.id : byName[chip.name]?.count == 1 ? chip.name : "\(chip.name) (\(chip.id))"
            return DashboardNewIdeaHost(id: chip.id, name: PairSheetModel.shown(name), connection: commands.connectionID(chip.id),
                                        generation: dashboard?.registeredApp()?.dashboardGeneration(chip.id))
        }
    }

    var canBeginNewIdea: Bool { newIdea == nil && deletePrompt == nil && !newIdeaHosts.isEmpty }

    private var ideasVisible: Bool {
        guard let dashboard, dashboard.page == .ideas else { return false }
        guard let owner = dashboard.owner else { return true }
        return !owner.chief.isOn && owner.dashboard?.allowsPresentationAction == true
            && (owner.home.isOn || owner.dashboard?.isInFront == true)
    }

    @discardableResult
    func beginNewIdea(prefill: String = "") -> Bool {
        guard ideasVisible, canBeginNewIdea else { return false }
        if let owner = dashboard?.owner, owner.root.hasSheet || owner.window?.attachedSheet != nil || owner.palette.isOpen { return false }
        newIdea = DashboardNewIdea(prefill)
        return true
    }

    func cancelNewIdea(_ draft: DashboardNewIdea) {
        if newIdea === draft, !draft.sending { newIdea = nil }
    }

    func saveNewIdea(_ draft: DashboardNewIdea, confirmed: Bool = false) {
        guard ideasVisible, newIdea === draft, deletePrompt == nil else { return }
        sendIdea(draft, confirmed: confirmed)
    }

    var placement: UUID? { dashboard?.owner?.dashboard?.placement }

    func saveQuickIdea(_ draft: DashboardNewIdea, in visit: Int, confirmed: Bool = false) {
        guard quickIdea === draft, draft.confirming == confirmed, quickIdeaVisible(in: visit) else { return }
        sendIdea(draft, confirmed: confirmed)
    }

    private func sendIdea(_ draft: DashboardNewIdea, confirmed: Bool) {
        guard let dashboard, let commands, let attempt = draft.start(hosts: newIdeaHosts, confirmed: confirmed) else { return }
        let inline = quickIdea === draft
        let source = placement
        let visit = dashboard.forward
        let before = (selection, query, kind, x?.filter, dashboard.owner?.home.isOn)
        let request = attempt.request
        commands.send(attempt.host.id, .saveIdea(request)) { [weak self, weak dashboard] result in
            guard let self, (inline ? self.quickIdea : self.newIdea) === draft,
                  draft.finish(attempt, result: result, hosts: self.newIdeaHosts) else { return }
            if inline {
                let fresh = DashboardNewIdea("")
                fresh.choose(attempt.host)
                self.quickIdea = fresh
            } else {
                self.newIdea = nil
            }
            if let dashboard, self.placement == source, self.ideasVisible, dashboard.forward == visit, !inline || self.quickIdeaVisible(in: visit),
               (self.selection, self.query, self.kind, self.x?.filter, dashboard.owner?.home.isOn) == before {
                let key = DashboardRowKey(hostID: attempt.host.id, id: request.ideaID)
                self.show(key)
            }
            self.refresh(again: true)
        }
    }

    /// Card A1802. The posts from X of the same page.
    var x: DashboardX? { dashboard.map(DashboardX.of) }

    /// Every idea, newest first by when it was saved on the phone, then by its ID (as `list_ideas` orders them).
    var rows: [DashboardIdeaRow] {
        lists.all.map { DashboardIdeaRow(id: DashboardRowKey(hostID: $0.hostID, id: $0.item.ideaID), idea: $0.item) }
            .sorted { ($0.idea.createdMs, $0.id.id) > ($1.idea.createdMs, $1.id.id) }
    }

    /// The idea in front: the one picked while the list holds it, else the newest.
    var front: DashboardIdeaRow? {
        let rows = rows
        return rows.first { $0.id == picked } ?? rows.first
    }

    // MARK: Reading

    /// Reads the list of every connected host again. A visit does nothing while a read is on its way; Refresh
    /// (`again`) starts a new one, and the answers of the one before are dropped.
    func refresh(again: Bool = false) {
        guard let commands else { return }
        if lists.isLoading && !again { return }
        retireDelete()
        if deleteNotice != nil { deleteNotice = nil }
        let hosts = commands.hosts().map(\.chip)
        let (number, ask) = lists.start(hosts: hosts, ready: Set(hosts.map(\.id).filter { commands.isReady($0) }))
        // A read of the idea in front that failed is tried again with the list, and so are its photos that failed.
        if let error = readError, error.key == front?.id { read(error.key, again: true) }
        if let front {
            let failed = photoKeys(of: front).filter { if case .failed = photos[$0] { true } else { false } }
            if !failed.isEmpty {
                for key in failed { photos[key] = nil }
                readPhotos(of: front.id, in: shown(front))
            }
        }
        for hostID in ask {
            let connection = commands.connectionID(hostID)
            let source = deleteMac(hostID)
            commands.send(hostID, .listIdeas(BNListIdeas())) { [weak self] answer in
                guard let self else { return }
                let ideas = answer.flatMap { result -> Result<[BNIdea], DashboardCommandFailure> in
                    if case .ideas(let list) = result { return .success(list.ideas) }
                    return .failure(.unexpected)
                }
                if self.lists.take(hostID, read: number, ideas) {
                    self.loadedConnections[hostID] = connection
                    self.listedOn[hostID] = source == self.deleteMac(hostID) ? source : nil
                    // Reconnecting can leave every displayed field unchanged. Recheck the cached
                    // detail on the new connection even when SwiftUI keeps the same selection.
                    if case .success = ideas, let current = self.listedOn[hostID], self.ideasVisible,
                       case .idea(let front) = self.frontItem, front.id.hostID == hostID,
                       self.wholes[front.id] != nil, self.readOn[front.id] != current {
                        self.read(front.id, again: true)
                    }
                }
            }
        }
    }

    /// The owner picks an idea: it comes in front, and a read made for another selection no longer counts.
    func pick(_ key: DashboardRowKey) {
        retireDelete()
        selection = .idea(key)
        guard key != front?.id else { return }
        picked = key
        readNumber += 1
        reading = nil
    }

    /// Card A1102. A link opens the idea `key` (an idea of a talk): it comes in front, also before the list holds it,
    /// and the list shows its row.
    func show(_ key: DashboardRowKey) {
        showEverything(ideas: true)
        pick(key)
        picked = key
        reveal = key
    }

    // MARK: Card A1802: ideas and posts together

    /// The owner picks a post: it comes in front.
    func pickPost(_ key: DashboardRowKey) {
        retireDelete()
        selection = .post(key)
    }

    /// A link opens the post `key` (an ask's): it comes in front once a list holds it, and the list shows its row.
    func showPost(_ key: DashboardRowKey) {
        showEverything(ideas: false)
        pickPost(key)
        revealPost = key
    }

    /// The filters let an item of a link show: no search, and the kind of the item; for an idea, no folder.
    private func showEverything(ideas: Bool) {
        if !query.isEmpty { search("") }
        if kind == (ideas ? .x : .ideas) { kind = .all }
        if ideas { x?.choose(DashboardXFilter()) }
    }

    /// Shows ideas, posts, or both. Ideas are in no folder of X and have no mark: they show again with every post.
    func show(kind: DashboardIdeasKind) {
        retireDelete()
        if kind != .x { x?.choose(DashboardXFilter()) }
        self.kind = kind
    }

    /// Shows the posts of one folder of X (empty: every post), which only posts are in.
    func show(folder: String) {
        if !folder.isEmpty { kind = .x }
        x?.choose(folder: folder)
    }

    /// Card A1804. Shows only the posts not read, or every post again; posts only, as a folder.
    func show(unread: Bool) {
        if unread { kind = .x }
        x?.choose(unread: unread)
    }

    /// Card A1804. Shows the posts of one category (empty: every post); posts only, as a folder.
    func show(category: String) {
        if !category.isEmpty { kind = .x }
        x?.choose(category: category)
    }

    /// Searches the ideas and the posts. While words are searched, every older post is read, so none is left out.
    func search(_ words: String) {
        retireDelete()
        query = words
        readsAll()
    }

    private(set) var postFilterVisit = UUID()

    /// Every older post is read while words are searched, or the list is oldest first, in a list that shows posts.
    private func readsAll() {
        postFilterVisit = UUID()
        x?.readsAll = kind != .ideas && (oldestFirst || !Self.folded(query).isEmpty)
    }

    /// True when the list shows posts: the older ones are read as its end comes in sight.
    var showsPosts: Bool { kind != .ideas }

    /// A text as the search compares it: no case, no accent, no spaces around.
    nonisolated static func folded(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
    }

    /// The list: the ideas and the posts that the filters keep, newest first (or oldest first). While posts show, what is older than a
    /// post not read yet waits for it (`DashboardX.cutMs`); the ideas alone never wait.
    var items: [DashboardIdeasItem] {
        let words = Self.folded(query)
        let filtered = x?.filter.isOn ?? false
        let ideas = kind == .x || filtered ? [] : rows.filter { $0.matches(words) }.map(DashboardIdeasItem.idea)
        let posts = kind == .ideas ? [] : (x?.rows ?? []).filter { $0.matches(words) }.map(DashboardIdeasItem.post)
        var all = (ideas + posts).sorted(by: DashboardIdeasItem.newer)
        if showsPosts, let cut = x?.cutMs { all = all.filter { $0.ms >= cut } }
        return oldestFirst ? all.reversed() : all
    }

    /// The item in front: the one picked while the list holds it, else the newest.
    var frontItem: DashboardIdeasItem? {
        let items = items
        return items.first { $0.id == selection } ?? items.first
    }

    /// How many items each kind holds with the search and the filters of X: posts not listed yet are counted while
    /// nothing is searched.
    func count(_ kind: DashboardIdeasKind) -> Int {
        let words = Self.folded(query)
        let filtered = x?.filter.isOn ?? false
        let ideas = filtered ? 0 : rows.filter { $0.matches(words) }.count
        let posts = words.isEmpty ? (x?.total ?? 0) : (x?.rows ?? []).filter { $0.matches(words) }.count
        switch kind {
        case .all: return ideas + posts
        case .ideas: return ideas
        case .x: return posts
        }
    }

    /// The list in its sections, as `sections` groups the ideas.
    static func sections(_ items: [DashboardIdeasItem], now: Date, timeZone: TimeZone) -> [(title: String, items: [DashboardIdeasItem])] {
        grouped(items, at: \.ms, now: now, timeZone: timeZone).map { ($0.title, $0.rows) }
    }

    /// Card A1102. The talk that `row` was said in opens on the Talks page (CONTRACTS-11.md 8.2). An idea typed, or
    /// of version 1, has none: nothing happens.
    func openTalk(of row: DashboardIdeaRow) {
        guard let dashboard, let talk = row.talk else { return }
        DashboardTalks.of(dashboard).show(talk)
        dashboard.page = .talks
    }

    /// Reads the whole idea `key` (its transcript) unless it is read already, or on its way. Its answer counts only
    /// while no other read or pick came after it.
    func read(_ key: DashboardRowKey, again: Bool = false) {
        guard let commands else { return }
        if !again, wholes[key] != nil || reading == key { return }
        retireDelete()
        let source = deleteMac(key.hostID)
        readNumber += 1
        let number = readNumber
        reading = key
        readError = nil
        var request = BNReadIdea()
        request.ideaID = key.id
        commands.send(key.hostID, .readIdea(request)) { [weak self] answer in
            guard let self, number == self.readNumber else { return }
            self.reading = nil
            switch answer {
            case .success(.idea(let idea)) where idea.ideaID == key.id:
                self.readOn[key] = source == self.deleteMac(key.hostID) ? source : nil
                self.wholes[key] = DashboardIdeaWhole(idea)
                // Card A1503. Its photos as it holds them now: an idea opened before the list held it has its own.
                self.readPhotos(of: key, in: idea)
            case .success:
                self.readError = (key, DashboardCommandFailure.unexpected.text)
            case .failure(let failure):
                self.readError = (key, failure.text)
            }
        }
    }

    /// The idea in front is shown: its whole idea is read if it is not yet, or again when the list holds a later
    /// edit of it; and its photos that were never asked for are read.
    func frontShown(_ key: DashboardRowKey) {
        let row = rows.first { $0.id == key }
        let stale = row.map { wholes[key] != nil && (current($0) == nil || listedOn[key.hostID] != readOn[key]) } ?? false
        if wholes[key] == nil || stale, reading != key, readError?.key != key { read(key, again: stale) }
        if let row { readPhotos(of: key, in: shown(row)) }
    }

    // MARK: Card A1503: the idea as it is now, and its photos

    /// The whole idea of `row` once read, unless the list holds a later edit of it.
    func current(_ row: DashboardIdeaRow) -> DashboardIdeaWhole? {
        guard let whole = wholes[row.id], whole.idea.editedMs >= row.idea.editedMs else { return nil }
        return whole
    }

    /// The idea of `row` as the page shows it: the whole idea while it is current, else the list's.
    func shown(_ row: DashboardIdeaRow) -> BNIdea {
        current(row)?.idea ?? row.idea
    }

    /// The keys of the photos of `row`, in their order: each on the idea's own host.
    func photoKeys(of row: DashboardIdeaRow) -> [DashboardRowKey] {
        shown(row).photos.map { DashboardRowKey(hostID: row.id.hostID, id: $0.photoID) }
    }

    /// Reads each photo of `idea` (on the host of `key`) that was never asked for. Its answer is kept whatever the
    /// selection is by then: the photo is never read again while the page lives, unless it failed and Refresh comes.
    private func readPhotos(of key: DashboardRowKey, in idea: BNIdea) {
        guard let commands else { return }
        for photo in idea.photos {
            let photoKey = DashboardRowKey(hostID: key.hostID, id: photo.photoID)
            photoOwners[photoKey, default: []].insert(key)
            guard photos[photoKey] == nil else { continue }
            let token = UUID()
            photoReads[photoKey] = token
            photos[photoKey] = .reading
            var request = BNReadIdeaPhoto()
            request.photoID = photo.photoID
            commands.send(key.hostID, .readIdeaPhoto(request)) { [weak self] answer in
                guard let self, self.photoReads[photoKey] == token else { return }
                self.photoReads[photoKey] = nil
                self.photos[photoKey] = Self.photo(answer, id: photo.photoID)
            }
        }
    }

    /// The state of a photo from the answer of its host.
    private static func photo(_ answer: DashboardCommands.Answer, id: String) -> DashboardIdeaPhotoState {
        switch answer {
        case .success(.ideaPhotoData(let photo)) where photo.photoID == id:
            guard let image = DashboardIdeaPhotoImage(photo.data) else { return .failed("the photo is not an image") }
            return .shown(image)
        case .success:
            return .failed(DashboardCommandFailure.unexpected.text)
        case .failure(let failure):
            return .failed(failure.text)
        }
    }

    // MARK: Words

    /// The list in its sections, at `now` in `timeZone`: Today, Yesterday, Previous 7 days, Previous 30 days, then
    /// each month ("October", "October 2025"), newest first.
    static func sections(_ rows: [DashboardIdeaRow], now: Date, timeZone: TimeZone) -> [DashboardIdeaSection] {
        grouped(rows, at: \.idea.createdMs, now: now, timeZone: timeZone).map { DashboardIdeaSection(title: $0.title, rows: $0.rows) }
    }

    /// Card A1102. Rows in the sections of their moment `at`, in their order: the Ideas and Talks pages group alike.
    static func grouped<Row>(_ rows: [Row], at ms: (Row) -> Int64, now: Date, timeZone: TimeZone) -> [(title: String, rows: [Row])] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now)
        var titles: [String] = []
        var byTitle: [String: [Row]] = [:]
        for row in rows {
            let date = Date(timeIntervalSince1970: Double(ms(row)) / 1000)
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day ?? 0
            let title: String
            switch days {
            case ...0: title = "Today"
            case 1: title = "Yesterday"
            case 2...7: title = "Previous 7 days"
            case 8...30: title = "Previous 30 days"
            default:
                let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
                let style = Date.FormatStyle(locale: Locale(identifier: "en_GB"), timeZone: timeZone).month(.wide)
                title = sameYear ? date.formatted(style) : date.formatted(style.year())
            }
            if byTitle[title] == nil { titles.append(title) }
            byTitle[title, default: []].append(row)
        }
        return titles.map { ($0, byTitle[$0] ?? []) }
    }
}

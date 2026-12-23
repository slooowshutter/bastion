import Foundation
import BastionKit

// Card A1802 (CONTRACTS-18.md 6.2). What the Ideas page knows of the posts
// bookmarked on X: each connected host's posts (`list_x_posts`, newest
// first, a page at a time), its folders and its X account, and the sync that
// reads the new bookmarks (`sync_x`). A visit and Refresh read the list of
// every connected host at once, so the posts it holds show, then sync each
// host that is signed in, then read the list again when the sync brought new
// posts. A sync can run for two minutes: a visit while one runs asks nothing
// more. A folder chosen reads the lists of that folder. Older posts are read
// a page at a time when the end of the list comes in sight, all of them
// while a search runs. A row is parsed from the JSON of its own list reply.
// Card A1804 (CONTRACTS-18.md 11): the owner marks a post read or not, and
// files it in a category of his own. A mark shows at once, then goes to the
// post's host (`mark_x_post`); its answer replaces the post, the host's
// categories and its unread count, and a failure puts the mark back. The
// lists are read with two more filters, Unread and a category, as with a
// folder. A post that a mark takes out of the filter stays in the list until
// the list is read again, so nothing moves under the pointer.

/// One post of the list, on its host.
struct DashboardXRow: Equatable, Identifiable {
    /// Its host, and its ID on X.
    let id: DashboardRowKey
    let post: BNXPost
    let content: XPostContent
    /// Older pages can remain in the list after reconnecting to a machine.
    var loadedConnection: ObjectIdentifier?
    var loadedSession: DashboardXSourceChoice.Session?
    var loadedUser: Data?
    /// When it came: as the host saved it, made no later than the post above it by `DashboardX.rows`.
    var savedMs: Int64

    init(id: DashboardRowKey, post: BNXPost, content: XPostContent) {
        self.id = id
        self.post = post
        self.content = content
        savedMs = post.savedMs
    }

    /// Card A1804. Read by the owner (CONTRACTS-18.md 11.1): its row has no dot.
    var isRead: Bool { post.readMs > 0 }

    /// Card A1804. The owner's category of the post, as its label shows it; nil for none.
    var category: String? {
        let name = PairSheetModel.shown(post.category)
        return name.isEmpty ? nil : name
    }

    /// True when the host downloaded the medium `key` (CONTRACTS-18.md 4.5).
    func isStored(_ key: String) -> Bool {
        post.media.contains { $0.mediaKey == key && $0.state == "stored" }
    }

    /// The search finds a post by its text, its author's name and `@username` (CONTRACTS-18.md 6.2). `query` is
    /// folded already (`DashboardIdeas.folded`).
    func matches(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        let username = query.hasPrefix("@") ? String(query.dropFirst()) : query
        return DashboardIdeas.folded(content.text).contains(query) || DashboardIdeas.folded(content.authorName).contains(query)
            || (!username.isEmpty && DashboardIdeas.folded(content.username).contains(username))
    }
}

/// The filters of the lists (CONTRACTS-18.md 6.2 and 11.2), each empty or off for every post. A host applies them.
struct DashboardXFilter: Equatable {
    var folderID = ""
    /// Card A1804. A category, its case ignored.
    var category = ""
    /// Card A1804. Only the posts not read.
    var unread = false

    /// True when it keeps only some posts: the list shows no idea then, as an idea has no folder and no mark.
    var isOn: Bool { !folderID.isEmpty || !category.isEmpty || unread }

    /// Card A1804. True when the marks of `post` are still the filter's (its folders never change): a list read again
    /// keeps only these of the pages read before.
    func keeps(_ post: BNXPost) -> Bool {
        (!unread || post.readMs == 0) && (category.isEmpty || post.category.caseInsensitiveCompare(category) == .orderedSame)
    }
}

/// What a host said of X at the last read: its posts read so far, its folders, its account.
struct DashboardXHost: Equatable {
    /// Highest `seq` first, as the host gives them.
    var rows: [DashboardXRow] = []
    var folders: [BNXFolder] = []
    /// Card A1804. Every category in use on the host, and its posts not read, whatever the filter.
    var categories: [BNXCategory] = []
    var unread = 0
    /// Posts are left under the last one read.
    var more = false
    var account = BNXAccount()
    /// A page of older posts is on its way.
    var readingOlder = false
    /// Why the last page of older posts could not be read.
    var olderError: String?
    /// The filter the posts were read with.
    var filter = DashboardXFilter()
    /// The folder the posts are of; empty: every post.
    var folderID: String { filter.folderID }
    /// Where the next page of older posts starts: the `seq` of the last post of the last page X gave, read as a post
    /// or not.
    var cursor: Int64?
    /// IDs seen on this read, including invalid envelopes. Retained rows from
    /// the prior visit can overlap a gap page without being duplicates.
    var seen: Set<String> = []
}

/// The sync of one host in the last Refresh.
enum DashboardXSync: Equatable {
    case running
    case done(BNXSync)
    case failed(String)
}

/// A folder of the folder menu: the folders of every host, one each (a folder of X has one ID on every host signed
/// in to the same account).
struct DashboardXFolder: Equatable, Identifiable {
    let id: String
    let name: String
    let count: Int
}

/// The line under the filter (CONTRACTS-18.md 6.2).
enum DashboardXLine: Equatable {
    /// A sync runs.
    case syncing
    case newPosts(Int)
    case upToDate
    /// A sync stopped early, or failed: its words, the new posts it read before, and whether signing in again
    /// mends it.
    case problem(String, newPosts: Int, signIn: Bool)
    /// No connected host is signed in to X.
    case signIn

    /// Signing in mends it: the line offers the Vault, and the X tab, empty, offers the sign-in itself.
    var wantsSignIn: Bool {
        switch self {
        case .signIn: true
        case .problem(_, _, let signIn): signIn
        default: false
        }
    }
}

@MainActor
final class DashboardX: ObservableObject {
    /// Each host's posts, folders and account, as its answers to the last read gave them.
    @Published private(set) var hosts: [String: DashboardXHost] = [:]
    /// Why a host's list could not be read, by host.
    @Published private(set) var errors: [String: String] = [:]
    /// The hosts whose list is on its way.
    @Published private(set) var listing: Set<String> = []
    /// Each host's sync in the last Refresh.
    @Published private(set) var syncs: [String: DashboardXSync] = [:]
    /// The filters chosen: a folder, and since card A1804 a category and Unread.
    @Published private(set) var filter = DashboardXFilter()
    /// The folder chosen; empty: every post.
    var folderID: String { filter.folderID }
    /// Card A1804. Why the last mark of a post did not take, by post.
    @Published private(set) var markErrors: [DashboardRowKey: String] = [:]
    /// Card A1804. The post whose "New category…" field is open.
    @Published var naming: DashboardRowKey?
    /// True once a read started.
    @Published private(set) var asked = false
    /// The hosts of the last read, in their order, and their names.
    private(set) var order: [String] = []
    private(set) var names: [String: String] = [:]
    /// The number of each host's last read of its list from the top, and of the last Refresh: an answer of an older
    /// one is dropped, and so is a page of older posts asked before it.
    private(set) var hostReads: [String: Int] = [:]
    private(set) var syncRead = 0
    /// While a search runs, every older page is read.
    var readsAll = false {
        didSet { if readsAll && !oldValue { readOlder() } }
    }
    /// Card A1804. In-flight marks of a post, tracked per mark kind so overlapping marks never overwrite a newer mark
    /// or roll back to an unconfirmed optimistic value.
    private struct MarkFlight {
        var readTurn = 0
        var categoryTurn = 0
        var readInFlight = 0
        var categoryInFlight = 0
        var confirmedReadMs: Int64?
        var confirmedCategory: String?
    }
    private var markFlights: [DashboardRowKey: MarkFlight] = [:]
    /// Monotonic mark counters per host so out-of-order mark replies never overwrite newer host counts.
    private var hostMarkTurns: [String: Int] = [:]
    private var appliedHostMarks: [String: Int] = [:]

    /// Opens Settings → Vault, where the owner signs in to X. A test keeps the call instead.
    var openVault: @MainActor () -> Void = { SettingsWindowController.open(page: .vault) }

    private weak var dashboard: DashboardModel?
    private static let kept = NSMapTable<DashboardModel, DashboardX>.weakToStrongObjects()

    /// The posts of the page of `dashboard`, made once.
    static func of(_ dashboard: DashboardModel) -> DashboardX {
        if let x = kept.object(forKey: dashboard) { return x }
        let x = DashboardX(dashboard: dashboard)
        kept.setObject(x, forKey: dashboard)
        return x
    }

    private init(dashboard: DashboardModel) {
        self.dashboard = dashboard
    }

    var commands: DashboardCommands? { dashboard.flatMap(DashboardCommands.of) }

    /// A list or a sync is on its way: Refresh turns.
    var isLoading: Bool { !listing.isEmpty || syncs.values.contains(.running) }

    // MARK: Reading

    /// Reads the list of every connected host, then syncs each one signed in (CONTRACTS-18.md 6.2). A visit does
    /// nothing while a read or a sync is on its way; Refresh (`again`) starts anew, and the answers of the one before
    /// are dropped.
    func refresh(again: Bool = false) {
        guard let commands else { return }
        if isLoading && !again { return }
        syncRead += 1
        syncs = [:]
        // Card A1804. Refresh is a new start: what a mark that failed said goes.
        if again { markErrors = [:] }
        readLists(commands, thenSync: true)
    }

    /// Opening Bookmarks after a folder selection is a visit. A filter-only read would suppress the page's sync.
    func clearFiltersForBookmarks() {
        guard filter.isOn else { return }
        filter = DashboardXFilter()
        refresh(again: true)
    }

    /// Shows the posts of one folder (empty: every post): the lists are read again, with no sync.
    func choose(folder: String) {
        var next = filter
        next.folderID = folder
        choose(next)
    }

    /// Card A1804. Shows the posts of one category (empty: every post).
    func choose(category: String) {
        var next = filter
        next.category = category
        choose(next)
    }

    /// Card A1804. Shows only the posts not read, or every post.
    func choose(unread: Bool) {
        var next = filter
        next.unread = unread
        choose(next)
    }

    /// Shows the posts that `filter` keeps: the lists are read again, with no sync.
    func choose(_ filter: DashboardXFilter) {
        guard filter != self.filter, let commands else { return }
        self.filter = filter
        readLists(commands, thenSync: false)
    }

    private func readLists(_ commands: DashboardCommands, thenSync: Bool) {
        asked = true
        let chips = commands.hosts().map(\.chip)
        let ready = chips.map(\.id).filter { commands.isReady($0) }
        order = chips.map(\.id)
        names = Dictionary(chips.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        hosts = hosts.filter { ready.contains($0.key) }
        errors = errors.filter { ready.contains($0.key) }
        listing = Set(ready)
        for hostID in ready { list(hostID, commands, thenSync: thenSync) }
    }

    /// Reads the list of a host from the top, then syncs it when it is signed in and `thenSync`.
    private func list(_ hostID: String, _ commands: DashboardCommands, thenSync: Bool) {
        let number = (hostReads[hostID] ?? 0) + 1
        hostReads[hostID] = number
        // A page of older posts on its way is dropped: the list from the top takes its place.
        hosts[hostID]?.readingOlder = false
        listing.insert(hostID)
        let sync = syncRead
        let filter = filter
        let connection = commands.connectionID(hostID)
        let session = DashboardXSourceChoice.Session(hostID, in: dashboard)
        commands.send(hostID, .listXPosts(Self.request(filter))) { [weak self] answer in
            guard let self, number == self.hostReads[hostID] else { return }
            self.listing.remove(hostID)
            switch answer {
            case .success(.xPosts(let page)):
                self.take(page, on: hostID, filter: filter, connection: connection, session: session)
                self.errors[hostID] = nil
                if thenSync, sync == self.syncRead, page.account.signedIn { self.sync(hostID, commands) }
                if self.readsAll { self.readOlder() }
            case .success:
                self.hosts[hostID] = nil
                self.errors[hostID] = DashboardCommandFailure.unexpected.text
            case .failure(let failure):
                self.hosts[hostID] = nil
                self.errors[hostID] = failure.text
            }
        }
    }

    /// A read of the list with `filter`, from the newest, or under `beforeSeq`.
    private static func request(_ filter: DashboardXFilter, beforeSeq: Int64 = 0) -> BNListXPosts {
        var request = BNListXPosts()
        request.beforeSeq = beforeSeq
        request.folderID = filter.folderID
        request.category = filter.category
        request.unread = filter.unread
        return request
    }

    /// The first page of a host's list: it takes the place of the newest posts; the older pages read before stay under
    /// it (their JSON never changes, 4.1, and one of them may be in front), unless the filter changed; of those, the
    /// ones a mark took out of the filter go (card A1804).
    private func take(
        _ page: BNXPosts, on hostID: String, filter: DashboardXFilter,
        connection: ObjectIdentifier?, session: DashboardXSourceChoice.Session?
    ) {
        let last = page.posts.last?.seq
        var host = DashboardXHost(
            rows: rows(page, on: hostID, connection: connection, session: session), folders: page.folders, categories: page.categories, unread: Int(page.unread),
            more: page.more && last != nil, account: page.account, filter: filter, cursor: last, seen: Set(page.posts.map(\.postID)))
        if let before = hosts[hostID], before.filter == filter, host.more, let last {
            let kept = before.rows.filter { $0.post.seq < last && filter.keeps($0.post) && !host.seen.contains($0.id.id) }
            if !kept.isEmpty {
                host.rows += kept
                // Keep the new cursor when the fresh page has no overlap with the saved pages.
                if let newest = before.rows.first, last <= newest.post.seq {
                    host.more = before.more
                    host.cursor = before.cursor
                }
            }
        }
        hosts[hostID] = host
    }

    /// Reads the new bookmarks of a host (CONTRACTS-18.md 4.1); its list again when some came.
    private func sync(_ hostID: String, _ commands: DashboardCommands) {
        let number = syncRead
        syncs[hostID] = .running
        commands.send(hostID, .syncX(BNSyncX())) { [weak self] answer in
            guard let self, number == self.syncRead else { return }
            switch answer {
            case .success(.xSync(let sync)):
                self.syncs[hostID] = .done(sync)
                if sync.hasAccount { self.hosts[hostID]?.account = sync.account }
                if sync.newPosts > 0 { self.list(hostID, commands, thenSync: false) }
            case .success:
                self.syncs[hostID] = .failed(DashboardCommandFailure.unexpected.text)
            case .failure(let failure):
                self.syncs[hostID] = .failed(failure.text)
            }
        }
    }

    /// Reads the next page of older posts of each host that has more and is not reading one already.
    func readOlder() {
        guard let commands else { return }
        for hostID in order {
            guard let host = hosts[hostID], host.more, !host.readingOlder, !listing.contains(hostID), let cursor = host.cursor else { continue }
            hosts[hostID]?.readingOlder = true
            hosts[hostID]?.olderError = nil
            let number = hostReads[hostID] ?? 0
            let connection = commands.connectionID(hostID)
            let session = DashboardXSourceChoice.Session(hostID, in: dashboard)
            commands.send(hostID, .listXPosts(Self.request(host.filter, beforeSeq: cursor))) { [weak self] answer in
                guard let self, number == self.hostReads[hostID], self.hosts[hostID] != nil else { return }
                self.hosts[hostID]?.readingOlder = false
                switch answer {
                case .success(.xPosts(let page)):
                    let ids = Set(page.posts.map(\.postID))
                    let duplicates = self.hosts[hostID]?.seen.intersection(ids) ?? []
                    let fillingGap = self.hosts[hostID]?.rows.last.map { $0.post.seq < cursor } ?? false
                    let rows = self.rows(page, on: hostID, connection: connection, session: session)
                    self.hosts[hostID]?.seen.formUnion(ids)
                    self.hosts[hostID]?.rows.removeAll { ids.contains($0.id.id) }
                    self.hosts[hostID]?.rows += rows.filter { !duplicates.contains($0.id.id) }
                    if fillingGap { self.hosts[hostID]?.rows.sort { $0.post.seq > $1.post.seq } }
                    // The next page starts under the last post X gave, read or not: a page of posts that do not
                    // read is never asked again.
                    let last = page.posts.last?.seq
                    self.hosts[hostID]?.more = page.more && (last ?? cursor) < cursor
                    if let last { self.hosts[hostID]?.cursor = last }
                    self.hosts[hostID]?.folders = page.folders
                    self.hosts[hostID]?.categories = page.categories
                    self.hosts[hostID]?.unread = Int(page.unread)
                    if page.hasAccount { self.hosts[hostID]?.account = page.account }
                    if self.readsAll { self.readOlder() }
                case .success:
                    self.hosts[hostID]?.olderError = DashboardCommandFailure.unexpected.text
                case .failure(let failure):
                    self.hosts[hostID]?.olderError = failure.text
                }
            }
        }
    }

    /// The ID used to mark or build a post must identify the JSON we show.
    /// A new list can arrive on a replacement connection with the same record ID.
    private func rows(
        _ page: BNXPosts, on hostID: String, connection: ObjectIdentifier?, session: DashboardXSourceChoice.Session?
    ) -> [DashboardXRow] {
        let grouped = Dictionary(grouping: page.posts, by: \.postID)
        let account = page.account
        let user = account.signedIn && account.clientIDSet && account.problem.isEmpty ? Data(account.userID.utf8) : nil
        return page.posts.compactMap { post in
            guard grouped[post.postID]?.count == 1, let content = XPostContent(json: post.json),
                  content.id.utf8.elementsEqual(post.postID.utf8) else { return nil }
            let key = DashboardRowKey(hostID: hostID, id: post.postID)
            var row = DashboardXRow(id: key, post: post, content: content)
            row.loadedConnection = connection
            row.loadedSession = session
            row.loadedUser = user
            return row
        }
    }

    // MARK: What the page shows

    /// Every post read, each host's in its order, the hosts in theirs.
    var rows: [DashboardXRow] {
        order.flatMap { hosts[$0].map { Self.inXOrder($0.rows) } ?? [] }
    }

    /// A host walks X's bookmarks newest first and stamps each post as it writes it, so the newest bookmark of a sync
    /// has the earliest time. Each post is made no later than the one above it (`rows` is highest `seq` first): sorted
    /// by time, the list keeps X's order.
    static func inXOrder(_ rows: [DashboardXRow]) -> [DashboardXRow] {
        var floor = Int64.max
        return rows.map { row in
            var row = row
            floor = min(floor, row.post.savedMs)
            row.savedMs = floor
            return row
        }
    }

    /// True when the host downloaded the medium `key`, for any post it lists: a quoted post's photo is often one of
    /// another bookmark's.
    func isStored(_ key: String, onHost hostID: String) -> Bool {
        hosts[hostID]?.rows.contains { $0.isStored(key) } ?? false
    }

    /// The post `key`, when a list holds it.
    func row(_ key: DashboardRowKey) -> DashboardXRow? {
        hosts[key.hostID]?.rows.first { $0.id == key }
    }

    /// Older posts are left on a host: what is older than the oldest post read of such a host waits, so the list
    /// never shows an idea before a post that comes before it. Nil: every post is read.
    var cutMs: Int64? {
        order.compactMap { hostID -> Int64? in
            guard let host = hosts[hostID], host.more else { return nil }
            return host.rows.map(\.post.savedMs).min()
        }.max()
    }

    /// True while a host has older posts to read.
    var hasMore: Bool { hosts.values.contains { $0.more } }

    /// Why the last page of older posts could not be read, with its host's name.
    var olderError: String? {
        order.lazy.compactMap { hostID in self.hosts[hostID]?.olderError.map { "\(self.names[hostID] ?? "A Mac"): \($0)" } }.first
    }

    /// The posts of the lists, with those not read yet: what the host holds (of the filter chosen).
    var total: Int {
        order.reduce(0) { sum, hostID in
            guard let host = hosts[hostID] else { return sum }
            guard host.more else { return sum + host.rows.count }
            return sum + max(Self.held(host), host.rows.count)
        }
    }

    /// The posts a host holds of its filter, as far as its answer counts them: a folder, a category (its unread with
    /// Unread), the posts not read. A folder with a mark is not counted: the pages read so far say how many.
    private static func held(_ host: DashboardXHost) -> Int {
        let filter = host.filter
        if !filter.folderID.isEmpty {
            guard filter.category.isEmpty && !filter.unread else { return 0 }
            return Int(host.folders.first { $0.folderID == filter.folderID }?.count ?? 0)
        }
        if !filter.category.isEmpty {
            let category = host.categories.first { $0.name.caseInsensitiveCompare(filter.category) == .orderedSame }
            return Int((filter.unread ? category?.unread : category?.count) ?? 0)
        }
        return filter.unread ? host.unread : Int(host.account.postCount)
    }

    /// The folders of every host, each once, in the hosts' order; the larger count of a folder two hosts hold.
    var folders: [DashboardXFolder] {
        var out: [DashboardXFolder] = []
        for hostID in order {
            for folder in hosts[hostID]?.folders ?? [] {
                let name = PairSheetModel.shown(folder.name)
                if let index = out.firstIndex(where: { $0.id == folder.folderID }) {
                    out[index] = DashboardXFolder(id: folder.folderID, name: out[index].name, count: max(out[index].count, Int(folder.count)))
                } else {
                    out.append(DashboardXFolder(id: folder.folderID, name: name.isEmpty ? "Untitled folder" : name, count: Int(folder.count)))
                }
            }
        }
        return out
    }

    /// Card A1804. The categories of every host, each once by its name with its case ignored (the first host's
    /// spelling), its counts added: each host's posts are rows of their own.
    var categories: [BNXCategory] {
        var out: [BNXCategory] = []
        for hostID in order {
            for category in hosts[hostID]?.categories ?? [] {
                if let index = out.firstIndex(where: { $0.name.caseInsensitiveCompare(category.name) == .orderedSame }) {
                    out[index].count += category.count
                    out[index].unread += category.unread
                } else {
                    out.append(category)
                }
            }
        }
        return out
    }

    /// Card A1804. The posts not read on every host, whatever the filters.
    var unreadCount: Int { order.reduce(0) { $0 + (hosts[$1]?.unread ?? 0) } }

    /// Card A1804. True when a host holds posts, or a filter of the marks is on: the Unread toggle shows.
    var hasPosts: Bool {
        filter.unread || !filter.category.isEmpty || hosts.values.contains { !$0.rows.isEmpty || $0.account.postCount > 0 }
    }

    /// Card A1804. The names of the categories of a post's host, for its Category menu.
    func categoryNames(onHost hostID: String) -> [String] {
        (hosts[hostID]?.categories ?? []).map(\.name)
    }

    /// The names of the folders a post is in, as its host names them.
    func folderNames(of row: DashboardXRow) -> [String] {
        let folders = hosts[row.id.hostID]?.folders ?? []
        return row.post.folderIds.compactMap { id in folders.first { $0.folderID == id }.map { PairSheetModel.shown($0.name) } }
    }

    /// The line under the filter: a sync that runs, what the syncs of the last Refresh brought or the problem they
    /// met; "Sign in" while no connected host is signed in to X. Nil before anything is known.
    var line: DashboardXLine? {
        if syncs.values.contains(.running) { return .syncing }
        let many = order.count > 1
        var problems: [String] = []
        var newPosts = 0
        var synced = false
        var signIn = false
        for hostID in order {
            guard let sync = syncs[hostID] else { continue }
            let name = names[hostID] ?? "A Mac"
            switch sync {
            case .done(let result):
                synced = true
                newPosts += Int(result.newPosts)
                let problem = PairSheetModel.shown(result.account.problem)
                if !problem.isEmpty {
                    problems.append(many ? "\(name): \(problem)" : problem)
                    if !result.account.signedIn { signIn = true }
                }
            case .failed(let why):
                problems.append("\(name) could not sync with X: \(PairSheetModel.shown(why))")
            case .running:
                break
            }
        }
        if !problems.isEmpty { return .problem(problems.joined(separator: " "), newPosts: newPosts, signIn: signIn) }
        if synced { return newPosts > 0 ? .newPosts(newPosts) : .upToDate }
        let answered = order.compactMap { hosts[$0] }
        guard !answered.isEmpty, !answered.contains(where: \.account.signedIn) else { return nil }
        // A host that was signed out by X says why ("Sign in to X again.").
        if let hostID = order.first(where: { !(hosts[$0]?.account.problem.isEmpty ?? true) }), let problem = hosts[hostID]?.account.problem {
            let words = PairSheetModel.shown(problem)
            return .problem(many ? "\(names[hostID] ?? "A Mac"): \(words)" : words, newPosts: 0, signIn: true)
        }
        return .signIn
    }

    /// What the page says of the hosts whose posts could not be read.
    var notes: [DashboardHostNote] {
        order.compactMap { hostID in
            guard let error = errors[hostID] else { return nil }
            let name = names[hostID] ?? "A Mac"
            return DashboardHostNote(id: "x.error.\(hostID)", text: "\(name) could not list its posts from X: \(PairSheetModel.shown(error))", isError: true)
        }
    }

    /// True when several Macs are read: a post says on which.
    var manyMacs: Bool { order.count > 1 }

    // MARK: Card A1804: read, and categories

    /// Marks the post `key` read or not, or files it in a category ("": none), as CONTRACTS-18.md 11.3 says: at once
    /// on the page, then on its host. The answer replaces the post, its host's categories and its unread count. A
    /// failure puts back what this mark changed, and says why under the post.
    func mark(_ key: DashboardRowKey, _ mark: BNMarkXPost.OneOf_Mark) {
        guard let commands, let current = row(key)?.post else { return }
        var mark = mark
        if case .category(let name) = mark { mark = .category(Self.category(name, among: categoryNames(onHost: key.hostID))) }
        let nowMs = Int64((dashboard?.now ?? Date()).timeIntervalSince1970 * 1000)
        markErrors[key] = nil
        var flight = markFlights[key] ?? MarkFlight()
        let isRead: Bool
        let fieldTurn: Int
        switch mark {
        case .read:
            isRead = true
            flight.readTurn += 1
            flight.readInFlight += 1
            if flight.confirmedReadMs == nil { flight.confirmedReadMs = current.readMs }
            fieldTurn = flight.readTurn
        case .category:
            isRead = false
            flight.categoryTurn += 1
            flight.categoryInFlight += 1
            if flight.confirmedCategory == nil { flight.confirmedCategory = current.category }
            fieldTurn = flight.categoryTurn
        }
        markFlights[key] = flight
        let hostTurn = (hostMarkTurns[key.hostID] ?? 0) + 1
        hostMarkTurns[key.hostID] = hostTurn
        change(key) { post in
            switch mark {
            case .read(let read): post.readMs = read ? (post.readMs > 0 ? post.readMs : nowMs) : 0
            case .category(let name): post.category = name
            }
        }
        var request = BNMarkXPost()
        request.postID = key.id
        request.mark = mark
        commands.send(key.hostID, .markXPost(request)) { [weak self] answer in
            guard let self else { return }
            var flight = self.markFlights[key] ?? MarkFlight()
            let isLatest: Bool
            if isRead {
                flight.readInFlight = max(0, flight.readInFlight - 1)
                isLatest = fieldTurn == flight.readTurn
            } else {
                flight.categoryInFlight = max(0, flight.categoryInFlight - 1)
                isLatest = fieldTurn == flight.categoryTurn
            }
            switch answer {
            case .success(.xPosts(let page)):
                if let post = page.posts.first(where: { $0.postID == key.id }) {
                    guard post.postID.utf8.elementsEqual(key.id.utf8), post.json.utf8.elementsEqual(current.json.utf8),
                          page.posts.count(where: { $0.postID == key.id }) == 1 else {
                        self.undo(isRead: isRead, of: key, flight: &flight, isLatest: isLatest, because: DashboardCommandFailure.unexpected.text)
                        break
                    }
                    if isRead {
                        flight.confirmedReadMs = flight.readInFlight > 0 ? post.readMs : nil
                    } else {
                        flight.confirmedCategory = flight.categoryInFlight > 0 ? post.category : nil
                    }
                    if isLatest {
                        self.change(key) { existing in
                            let keptRead = isRead ? post.readMs : (flight.readInFlight > 0 ? existing.readMs : post.readMs)
                            let keptCategory = isRead ? (flight.categoryInFlight > 0 ? existing.category : post.category) : post.category
                            existing = post
                            existing.readMs = keptRead
                            existing.category = keptCategory
                        }
                    }
                } else {
                    if isRead, flight.readInFlight == 0 { flight.confirmedReadMs = nil }
                    if !isRead, flight.categoryInFlight == 0 { flight.confirmedCategory = nil }
                }
                if hostTurn > (self.appliedHostMarks[key.hostID] ?? 0) {
                    self.appliedHostMarks[key.hostID] = hostTurn
                    self.hosts[key.hostID]?.categories = page.categories
                    self.hosts[key.hostID]?.unread = Int(page.unread)
                }
            case .success:
                self.undo(isRead: isRead, of: key, flight: &flight, isLatest: isLatest, because: DashboardCommandFailure.unexpected.text)
            case .failure(let failure):
                self.undo(isRead: isRead, of: key, flight: &flight, isLatest: isLatest, because: failure.text)
            }
            self.markFlights[key] = (flight.readInFlight == 0 && flight.categoryInFlight == 0) ? nil : flight
        }
    }

    /// Marks the post `key` read when it is not, else not read.
    func toggleRead(_ key: DashboardRowKey) {
        guard let row = row(key) else { return }
        mark(key, .read(!row.isRead))
    }

    /// Keeps the name typed in the "New category…" field of the post `key`: the field closes and the post takes it
    /// (nothing when it is empty). A name the engine would refuse leaves the field open: its words are returned.
    func keep(category typed: String, for key: DashboardRowKey) -> String? {
        let name = Self.trimmed(typed)
        if let refusal = DashboardXWords.refusal(name) { return refusal }
        naming = nil
        if !name.isEmpty { mark(key, .category(name)) }
        return nil
    }

    /// A category as the engine keeps it: trimmed of spaces and line ends (CONTRACTS-18.md 11.3).
    nonisolated static func trimmed(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A category as a mark sends it: trimmed, and in the spelling of a category of `names` equal to it, its case
    /// ignored.
    nonisolated static func category(_ typed: String, among names: [String]) -> String {
        let name = trimmed(typed)
        return names.first { $0.caseInsensitiveCompare(name) == .orderedSame } ?? name
    }

    /// Updating a mark must preserve the original page's connection and login.
    private func change(_ key: DashboardRowKey, _ edit: (inout BNXPost) -> Void) {
        guard let index = hosts[key.hostID]?.rows.firstIndex(where: { $0.id == key }), let row = hosts[key.hostID]?.rows[index] else { return }
        var post = row.post
        edit(&post)
        guard post.json.utf8.elementsEqual(row.post.json.utf8), post.postID.utf8.elementsEqual(key.id.utf8) else { return }
        var updated = DashboardXRow(id: key, post: post, content: row.content)
        updated.loadedConnection = row.loadedConnection
        updated.loadedSession = row.loadedSession
        updated.loadedUser = row.loadedUser
        hosts[key.hostID]?.rows[index] = updated
    }

    /// A mark that did not take: if it is still the latest of its kind, its field goes back to the last host-confirmed
    /// value and the post says why.
    private func undo(isRead: Bool, of key: DashboardRowKey, flight: inout MarkFlight, isLatest: Bool, because why: String) {
        guard isLatest else { return }
        if isRead {
            if let confirmed = flight.confirmedReadMs { change(key) { $0.readMs = confirmed } }
            flight.confirmedReadMs = nil
        } else {
            if let confirmed = flight.confirmedCategory { change(key) { $0.category = confirmed } }
            flight.confirmedCategory = nil
        }
        markErrors[key] = why
    }
}

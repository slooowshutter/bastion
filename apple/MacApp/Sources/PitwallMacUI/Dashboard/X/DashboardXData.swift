import Foundation
import PitwallKit

// Card A1802 (CONTRACTS-18.md 6.2). What the Ideas page knows of the posts
// bookmarked on X: each connected host's posts (`list_x_posts`, newest
// first, a page at a time), its folders and its X account, and the sync that
// reads the new bookmarks (`sync_x`). A visit and Refresh read the list of
// every connected host at once, so the posts it holds show, then sync each
// host that is signed in, then read the list again when the sync brought new
// posts. A sync can run for two minutes: a visit while one runs asks nothing
// more. A folder chosen reads the lists of that folder. Older posts are read
// a page at a time when the end of the list comes in sight, all of them
// while a search runs. Each post is read from its JSON once (`XPostContent`).

/// One post of the list, on its host.
struct DashboardXRow: Equatable, Identifiable {
    /// Its host, and its ID on X.
    let id: DashboardRowKey
    let post: PWXPost
    let content: XPostContent

    /// When it was bookmarked, as the host saved it.
    var savedMs: Int64 { post.savedMs }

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

/// What a host said of X at the last read: its posts read so far, its folders, its account.
struct DashboardXHost: Equatable {
    /// Highest `seq` first, as the host gives them.
    var rows: [DashboardXRow] = []
    var folders: [PWXFolder] = []
    /// Posts are left under the last one read.
    var more = false
    var account = PWXAccount()
    /// A page of older posts is on its way.
    var readingOlder = false
    /// Why the last page of older posts could not be read.
    var olderError: String?
}

/// The sync of one host in the last Refresh.
enum DashboardXSync: Equatable {
    case running
    case done(PWXSync)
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
    /// The folder chosen; empty: every post.
    @Published private(set) var folderID = ""
    /// True once a read started.
    @Published private(set) var asked = false
    /// The hosts of the last read, in their order, and their names.
    private(set) var order: [String] = []
    private(set) var names: [String: String] = [:]
    /// The number of the last read of the lists, and of the last Refresh: an answer of an older one is dropped.
    private(set) var listRead = 0
    private(set) var syncRead = 0
    /// While a search runs, every older page is read.
    var readsAll = false {
        didSet { if readsAll && !oldValue { readOlder() } }
    }
    /// Each post read from its JSON once, by host and ID: a post never changes (CONTRACTS-18.md 4.1).
    private var contents: [DashboardRowKey: XPostContent] = [:]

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
        readLists(commands, thenSync: true)
    }

    /// Shows the posts of one folder (empty: every post): the lists are read again, with no sync.
    func choose(folder: String) {
        guard folder != folderID, let commands else { return }
        folderID = folder
        readLists(commands, thenSync: false)
    }

    private func readLists(_ commands: DashboardCommands, thenSync: Bool) {
        listRead += 1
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

    private func list(_ hostID: String, _ commands: DashboardCommands, thenSync: Bool) {
        let number = listRead
        let sync = syncRead
        var request = PWListXPosts()
        request.folderID = folderID
        commands.send(hostID, .listXPosts(request)) { [weak self] answer in
            guard let self, number == self.listRead else { return }
            self.listing.remove(hostID)
            switch answer {
            case .success(.xPosts(let page)):
                self.hosts[hostID] = DashboardXHost(
                    rows: self.rows(page.posts, on: hostID), folders: page.folders, more: page.more, account: page.account)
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

    /// Reads the new bookmarks of a host (CONTRACTS-18.md 4.1); its list again when some came.
    private func sync(_ hostID: String, _ commands: DashboardCommands) {
        let number = syncRead
        syncs[hostID] = .running
        commands.send(hostID, .syncX(PWSyncX())) { [weak self] answer in
            guard let self, number == self.syncRead else { return }
            switch answer {
            case .success(.xSync(let sync)):
                self.syncs[hostID] = .done(sync)
                if sync.hasAccount { self.hosts[hostID]?.account = sync.account }
                if sync.newPosts > 0 {
                    self.listing.insert(hostID)
                    self.list(hostID, commands, thenSync: false)
                }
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
            guard let host = hosts[hostID], host.more, !host.readingOlder, !listing.contains(hostID), let last = host.rows.last else { continue }
            hosts[hostID]?.readingOlder = true
            hosts[hostID]?.olderError = nil
            let number = listRead
            var request = PWListXPosts()
            request.beforeSeq = last.post.seq
            request.folderID = folderID
            commands.send(hostID, .listXPosts(request)) { [weak self] answer in
                guard let self, number == self.listRead, self.hosts[hostID] != nil else { return }
                self.hosts[hostID]?.readingOlder = false
                switch answer {
                case .success(.xPosts(let page)):
                    let known = Set(self.hosts[hostID]?.rows.map(\.id.id) ?? [])
                    self.hosts[hostID]?.rows += self.rows(page.posts.filter { !known.contains($0.postID) }, on: hostID)
                    self.hosts[hostID]?.more = page.more
                    self.hosts[hostID]?.folders = page.folders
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

    /// The posts of a page as rows, each read from its JSON once; a JSON that is not a post is left out.
    private func rows(_ posts: [PWXPost], on hostID: String) -> [DashboardXRow] {
        posts.compactMap { post in
            let key = DashboardRowKey(hostID: hostID, id: post.postID)
            if let content = contents[key] { return DashboardXRow(id: key, post: post, content: content) }
            guard let content = XPostContent(json: post.json) else { return nil }
            contents[key] = content
            return DashboardXRow(id: key, post: post, content: content)
        }
    }

    // MARK: What the page shows

    /// Every post read, each host's in its order, the hosts in theirs.
    var rows: [DashboardXRow] {
        order.flatMap { hosts[$0]?.rows ?? [] }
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
            guard let host = hosts[hostID], host.more, let last = host.rows.last else { return nil }
            return last.savedMs
        }.max()
    }

    /// True while a host has older posts to read.
    var hasMore: Bool { hosts.values.contains { $0.more } }

    /// Why the last page of older posts could not be read, with its host's name.
    var olderError: String? {
        order.lazy.compactMap { hostID in self.hosts[hostID]?.olderError.map { "\(self.names[hostID] ?? "A Mac"): \($0)" } }.first
    }

    /// The posts of the lists, with those not read yet: what the host holds (of the folder chosen).
    var total: Int {
        order.reduce(0) { sum, hostID in
            guard let host = hosts[hostID] else { return sum }
            guard host.more else { return sum + host.rows.count }
            let held = folderID.isEmpty ? Int(host.account.postCount) : Int(host.folders.first { $0.folderID == folderID }?.count ?? 0)
            return sum + max(held, host.rows.count)
        }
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
}

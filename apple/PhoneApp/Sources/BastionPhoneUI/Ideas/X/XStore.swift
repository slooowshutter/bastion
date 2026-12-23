import Foundation
import Observation
import BastionKit

// Card A1803 (CONTRACTS-18.md 4.1, 4.6, 5, 7). The posts bookmarked on X and
// the asks of Build it, on the ideas host: each time the Ideas tab comes
// forward and on pull to refresh, the list the host has, then a sync of X,
// then the list again when new posts came; the asks; the pictures of the
// posts, from the host when it downloaded them, else from X's address.
// Card A1805 (CONTRACTS-18.md 11): the owner's marks of a post, read and a
// category, and the two filters of the host that follow them.

/// Why a picture or a video of a post cannot be read.
enum XMediaError: Error, Equatable, CustomStringConvertible {
    /// Not an address of X's media (`https` on pbs.twimg.com or video.twimg.com).
    case notX
    /// X answered with another status than 200.
    case status(Int)
    /// The post has no such medium, or no address for it.
    case unknown

    var description: String {
        switch self {
        case .notX: "This address is not one of X's media."
        case .status(let code): "X answered \(code)."
        case .unknown: "This post has no such photo or video."
        }
    }
}

/// The only addresses of X's media that the phone reads or plays, as the
/// host downloads them (CONTRACTS-18.md 4.5): `https` on pbs.twimg.com or
/// video.twimg.com, with no user, password or port. The JSON of a post is
/// data of the host: every address of a picture or a video goes through here.
enum XMediaAddress {
    static let hosts: Set<String> = ["pbs.twimg.com", "video.twimg.com"]

    /// `url` when it is one of X's media, else nil.
    static func allowed(_ url: URL?) -> URL? {
        guard let url, url.scheme?.lowercased() == "https",
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), let host = parts.host?.lowercased(), hosts.contains(host),
            parts.user == nil, parts.password == nil, parts.port == nil
        else { return nil }
        return url
    }
}

@MainActor
@Observable
final class XStore {
    /// The posts listed so far, in the host's order: the newest bookmark first.
    private(set) var posts: [PhoneXPost] = []
    private(set) var folders: [PhoneXFolder] = []
    /// The host holds older posts than the last one listed.
    private(set) var more = false
    /// Why the last page of older posts did not come.
    private(set) var moreFailure: String?
    /// The account of X on the host, as the last answer gave it.
    private(set) var account: BNXAccount? {
        didSet {
            if !(oldValue?.userID ?? "").utf8.elementsEqual((account?.userID ?? "").utf8)
                || !(oldValue?.username ?? "").utf8.elementsEqual((account?.username ?? "").utf8)
                || oldValue?.signedIn != account?.signedIn || oldValue?.clientIDSet != account?.clientIDSet {
                buildVersion += 1
                sourcePosts.removeAll()
            }
        }
    }
    private(set) var buildVersion = 0
    private(set) var reportsAccount = false
    private(set) var list: IdeasListState = .notLoaded
    private(set) var syncing = false
    /// Why the last `sync_x` was refused, when it was.
    private(set) var syncFailure: String?
    /// The host does not know the commands of part 18: until it answers one,
    /// or a new connection comes.
    private(set) var olderHost = false
    /// Every ask of the host, newest first.
    private(set) var asks: [BNAsk] = []
    private var startingIdeas: [UUID: String] = [:]

    func startingBuild(of ideaID: String) -> Bool {
        startingIdeas.values.contains(ideaID) ||
            asks.contains { $0.door == "idea" && $0.sourceID == ideaID && $0.state == "starting" }
    }
    private(set) var asksList: IdeasListState = .notLoaded
    private(set) var retries: [String: AskRetryState] = [:]
    @ObservationIgnored private var retryDestinations: [String: BuildReview.Destination] = [:]
    /// Grows each time a link asks for the Asks page.
    private(set) var asksRequest = 0
    /// Card A1805: every category in use on the host, by name, as the last
    /// answer gave them.
    private(set) var categories: [PhoneXCategory] = []
    /// The posts of the host not read, whatever the filters.
    private(set) var unread = 0
    /// What the host filters the list by: every page is asked with it.
    private(set) var filter = XPostFilter()
    /// Why the last mark of a post did not hold, by post: until its next mark
    /// or the next read of the list.
    private(set) var markFailures: [String: String] = [:]
    /// The pictures of the posts: authors, photos and the stills of videos.
    @ObservationIgnored private(set) var pictures = IdeaPhotoCache(bytes: { _ in throw XMediaError.unknown })

    @ObservationIgnored let host: IdeasHost
    @ObservationIgnored private let fetch: @Sendable (URL) async throws -> Data
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private(set) var recordID: String?
    private(set) var latestBuild: String?
    private(set) var hostVersion = 0
    @ObservationIgnored private var listVersion = 0
    private(set) var listing = false
    @ObservationIgnored private var listingAsks = false
    @ObservationIgnored private var asksMachine: PhoneMachineLink.ID?
    private var sourceList: UUID?
    private var sourceVersion: Int?
    private var postsMachine: PhoneMachineLink.ID?
    private var postList = UUID()
    private var sourcePosts: [String: UUID] = [:]

    func sourceList(on machine: PhoneMachineLink.ID) -> UUID? {
        guard !olderHost, asksList == .loaded, asksMachine == machine,
              recordID == machine.source.recordID, sourceVersion == buildVersion,
              host.isReady(), host.retryMachine?() == machine else { return nil }
        return sourceList
    }

    func sourcePost(_ id: String, on machine: PhoneMachineLink.ID) -> Bool {
        currentPosts(on: machine) && sourcePosts[id] != nil
    }

    private func currentPosts(on machine: PhoneMachineLink.ID) -> Bool {
        guard !listing, !loadingMore, !syncing, list == .loaded, reportsAccount,
              let account, account.signedIn, account.clientIDSet, !account.userID.isEmpty,
              account.problem.isEmpty, syncFailure == nil else { return false }
        return postsMachine == machine
    }
    @ObservationIgnored private var askUpdates = 0
    private(set) var loadingMore = false
    /// The `seq` of the last post of the last page the host gave: the next
    /// page starts below it, whether that post read as a post or not.
    @ObservationIgnored private var cursor: Int64 = 0
    /// The copies of videos read from the host, for the run.
    @ObservationIgnored private let videos: URL
    /// The reads of videos on their way: one for each key.
    @ObservationIgnored private var videoReads: [String: Task<URL, any Error>] = [:]
    /// In-flight marks of a post, tracked per mark kind so overlapping marks
    /// never overwrite a newer mark, drop a failure on the other kind, or roll
    /// back to an unconfirmed optimistic value.
    private struct MarkFlight {
        var readTurn = 0
        var categoryTurn = 0
        var readInFlight = 0
        var categoryInFlight = 0
        var confirmedReadMs: Int64?
        var confirmedCategory: String?
        var appliedReadTurn = 0
        var appliedCategoryTurn = 0
    }
    @ObservationIgnored private var markFlights: [String: MarkFlight] = [:]
    /// Monotonic mark counters so out-of-order mark replies never overwrite
    /// newer host counts.
    @ObservationIgnored private var hostMarkTurn = 0
    @ObservationIgnored private var appliedHostMark = 0

    /// `fetch` reads an address of X (`XStore.download`); `defaults` keeps
    /// the project and the agent of the last Build it; `videos` holds the
    /// copies of videos, emptied here, at the start of the app.
    init(
        host: IdeasHost, fetch: @escaping @Sendable (URL) async throws -> Data = XStore.download, defaults: UserDefaults = .standard,
        videos: URL = XStore.videoFolder
    ) {
        self.host = host
        self.fetch = fetch
        self.defaults = defaults
        self.videos = videos
        do {
            if FileManager.default.fileExists(atPath: videos.path) { try FileManager.default.removeItem(at: videos) }
        } catch {
            ideasLog.error("the copies of videos cannot be removed: \(String(describing: error), privacy: .public)")
        }
        pictures = IdeaPhotoCache(bytes: { [weak self] id in
            guard let self else { throw CancellationError() }
            return try await self.pictureData(id)
        })
    }

    func post(_ postID: String) -> PhoneXPost? { posts.first { $0.id == postID } }

    /// A new connection may be a newer host: it is asked again.
    func connected() {
        olderHost = false
        reportsAccount = false
        sourcePosts.removeAll()
        buildVersion += 1
    }

    /// The first paired Mac owns the entire list, including its cursor and
    /// folder IDs. Reconnecting to the same record keeps the selection.
    func selectHost(_ id: String?) {
        guard id != recordID else { return }
        recordID = id
        latestBuild = nil
        hostVersion += 1
        resetPosts(to: XPostFilter())
        folders = []
        categories = []
        unread = 0
        account = nil
        olderHost = false
        syncing = false
        syncFailure = nil
        markFlights = [:]
        asks = []
        asksMachine = nil
        startingIdeas = [:]
        retries = [:]
        retryDestinations = [:]
        asksList = .notLoaded
        listingAsks = false
    }

    // MARK: The list and the sync (4.1, 4.6)

    /// What the tab asks each time it comes forward and on pull to refresh:
    /// the posts the host has, then the asks and a sync of X at once.
    func refresh() async {
        let owner = hostVersion
        await refreshPosts()
        guard owner == hostVersion, !olderHost, list == .loaded else { return }
        async let asks: Void = refreshAsks(for: owner)
        await sync()
        await asks
    }

    private func refreshAsks(for owner: Int) async {
        guard owner == hostVersion else { return }
        await refreshAsks()
    }

    /// The newest posts of the host (`list_x_posts` from the top), with the
    /// folders and the account. While the host is not ready, the last list
    /// stays. A revision distinguishes even a fast switch back to the same
    /// folder from a response to the original request.
    func refreshPosts() async {
        guard !listing else { return }
        guard host.isReady() else {
            if list == .loading { list = .notLoaded }
            return
        }
        listVersion += 1
        let version = listVersion
        listing = true
        loadingMore = false
        defer { if listVersion == version { listing = false } }
        if list != .loaded { list = .loading }
        do {
            let machine = host.retryMachine?()
            let result = try await host.run(.listXPosts(listCommand(before: 0)))
            guard version == listVersion else { return }
            switch result.result {
            case .xPosts(let page)?:
                olderHost = false
                take(page, after: nil, machine: machine)
                moreFailure = nil
                markFailures = [:]
                list = .loaded
            case .error(let error)?:
                ideasLog.error("list_x_posts failed: \(error.message, privacy: .public)")
                olderHost = IdeasStore.isOlderHost(error)
                list = .failed(error.message)
            default:
                ideasLog.error("list_x_posts got another result")
                list = .failed(IdeasError.unexpected.description)
            }
        } catch {
            guard version == listVersion else { return }
            ideasLog.error("list_x_posts failed: \(String(describing: error), privacy: .public)")
            list = .failed(IdeasStore.reason(error, host: host.name()))
        }
    }

    /// Card A1805 (CONTRACTS-18.md 11.2): the list read again with `next`,
    /// from the top. The posts of the other filters go at once.
    func setFilter(_ next: XPostFilter) async {
        guard next != filter else { return }
        resetPosts(to: next)
        await refreshPosts()
    }

    private func resetPosts(to next: XPostFilter) {
        listVersion += 1
        buildVersion += 1
        reportsAccount = false
        listing = false
        loadingMore = false
        filter = next
        posts = []
        sourcePosts.removeAll()
        more = false
        moreFailure = nil
        cursor = 0
        markFailures = [:]
        list = .notLoaded
    }

    /// `list_x_posts` below `seq` (0: from the top) with `filter`.
    private func listCommand(before seq: Int64) -> BNListXPosts {
        var command = BNListXPosts()
        command.beforeSeq = seq
        command.folderID = filter.folderID
        command.category = filter.category
        command.unread = filter.unread
        return command
    }

    /// The next page of older posts, once the end of the list shows. A page
    /// that adds no post that reads (none does, or all were listed) is
    /// followed by the next, so the end of the list never waits for nothing.
    func loadMore() async {
        guard more, !listing, !loadingMore, host.isReady() else { return }
        let version = listVersion
        loadingMore = true
        defer { if listVersion == version { loadingMore = false } }
        while more {
            let before = posts.count
            let command = listCommand(before: cursor)
            do {
                let machine = host.retryMachine?()
                let result = try await host.run(.listXPosts(command))
                guard version == listVersion else { return }
                switch result.result {
                case .xPosts(let page)?:
                    take(page, after: cursor, machine: machine)
                    moreFailure = nil
                case .error(let error)?:
                    ideasLog.error("list_x_posts before \(command.beforeSeq) failed: \(error.message, privacy: .public)")
                    moreFailure = error.message
                    return
                default:
                    moreFailure = IdeasError.unexpected.description
                    return
                }
            } catch {
                // Typing in search removes the automatic older-page task.
                guard version == listVersion, !Task.isCancelled else { return }
                moreFailure = IdeasStore.reason(error, host: host.name())
                return
            }
            if posts.count > before { return }
        }
    }

    /// One page of the host: from the top (`after` nil) it takes the place
    /// of the newest posts, and the older pages read before stay (a post
    /// may be on screen). Later pages can fill a gap above those older posts.
    private func take(_ page: BNXPosts, after seq: Int64?, machine: PhoneMachineLink.ID?) {
        if seq == nil {
            reportsAccount = page.hasAccount
            postList = UUID()
        }
        var seen = Set<String>()
        var ambiguous = Set<String>()
        let read = page.posts.compactMap { row -> PhoneXPost? in
            guard let post = PhoneXPost(row) else {
                ambiguous.insert(row.postID)
                return nil
            }
            if host.retryMachine != nil, !row.postID.isEmpty, !row.postID.utf8.elementsEqual(post.id.utf8) {
                ambiguous.insert(row.postID)
                ambiguous.insert(post.id)
                return nil
            }
            if !seen.insert(post.id).inserted || (seq != nil && sourcePosts[post.id] == postList) {
                ambiguous.insert(post.id)
            }
            return post
        }
        if read.count < page.posts.count {
            ideasLog.error("\(page.posts.count - read.count, privacy: .public) posts of X do not read as posts")
        }
        // The cursor follows the host's page, not what of it reads.
        let end = page.posts.last?.seq
        let added: [PhoneXPost]
        if seq == nil {
            // Posts are never changed on the host (4.1): the older ones read before still hold,
            // except those whose marks took them out of the filter (11.5).
            let disjoint = if let end, let newest = posts.first { end > newest.seq } else { false }
            let kept = page.more ? posts.filter { $0.seq < (end ?? .max) && filter.keeps($0) } : []
            let retained = Set(kept.map(\.id))
            sourcePosts = sourcePosts.filter { retained.contains($0.key) }
            added = read
            posts = read + kept
            if kept.isEmpty || disjoint {
                more = page.more && end != nil
                cursor = end ?? 0
            }
        } else {
            let fillingGap = posts.last.map { $0.seq < cursor } ?? false
            var known = Set(posts.map(\.id))
            added = read.filter { known.insert($0.id).inserted }
            posts += added
            if fillingGap { posts.sort { $0.seq > $1.seq } }
            // An empty page ends the list: nothing to read below it.
            more = page.more && (end ?? cursor) < cursor
            cursor = end ?? cursor
        }
        takeCounts(page)
        // The list keeps earlier pages across a refresh. Do not attribute those
        // cached rows to a new pairing or a different bookmarks account.
        if machine != postsMachine { sourcePosts.removeAll() }
        postsMachine = machine
        if let machine, machine == host.retryMachine?(), page.hasAccount, page.account.signedIn {
            for post in added { sourcePosts[post.id] = postList }
        }
        for id in ambiguous { sourcePosts[id] = nil }
    }

    /// The folders, the categories, the count of unread posts and the
    /// account of an answer: of a list or of a mark.
    private func takeCounts(_ page: BNXPosts) {
        folders = page.folders.map { PhoneXFolder(id: $0.folderID, name: $0.name, count: Int($0.count)) }
        categories = page.categories.map { PhoneXCategory(name: $0.name, count: Int($0.count), unread: Int($0.unread)) }
        unread = Int(page.unread)
        if page.hasAccount { account = page.account }
    }

    /// Reads the new bookmarks on the host (`sync_x`), then the list again
    /// when some came. One at a time; nothing while the host holds no token.
    func sync() async {
        guard !syncing, !olderHost, host.isReady(), account?.signedIn != false else { return }
        let owner = hostVersion
        syncing = true
        defer { if owner == hostVersion { syncing = false } }
        do {
            let result = try await host.run(.syncX(BNSyncX()))
            guard owner == hostVersion else { return }
            switch result.result {
            case .xSync(let sync)?:
                syncFailure = nil
                reportsAccount = sync.hasAccount
                if sync.hasAccount { account = sync.account }
                if sync.newPosts > 0 { await refreshPosts() }
            case .error(let error)?:
                ideasLog.error("sync_x failed: \(error.message, privacy: .public)")
                if IdeasStore.isOlderHost(error) {
                    olderHost = true
                } else if error.code == .failedPrecondition {
                    var signedOut = account ?? BNXAccount()
                    signedOut.signedIn = false
                    account = signedOut
                } else {
                    syncFailure = error.message
                }
            default:
                ideasLog.error("sync_x got another result")
                syncFailure = IdeasError.unexpected.description
            }
        } catch {
            // Stopped: the note of the list says that the host is not connected.
            ideasLog.notice("sync_x waits: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: Read and categories (11.3)

    /// Marks a post read or not, or files it in a category: on the list at
    /// once, then on the host. The answer gives the post as the host keeps
    /// it, its categories and its count of unread posts; a refusal puts the
    /// mark back and says why under the post. A post that leaves the filters
    /// by its mark stays in the list until the list is read again.
    func mark(_ postID: String, _ asked: XMark) async {
        guard let before = post(postID) else { return }
        let owner = hostVersion
        var mark = asked
        if case .category(let name) = asked {
            let name = XCategoryName.trimmed(name)
            if let problem = XCategoryName.problem(name) {
                markFailures[postID] = XMarkWords.failed(asked, reason: problem)
                return
            }
            // A category in use, its case ignored, keeps its spelling, as on the host.
            mark = .category(categories.first { XCategoryName.same($0.name, name) }?.name ?? name)
        }
        guard host.isReady() else {
            markFailures[postID] = XMarkWords.failed(mark, reason: IdeasError.notConnected(host: host.name()).description)
            return
        }
        var flight = markFlights[postID] ?? MarkFlight()
        let isRead: Bool
        let fieldTurn: Int
        switch mark {
        case .read:
            isRead = true
            flight.readTurn += 1
            flight.readInFlight += 1
            if flight.confirmedReadMs == nil { flight.confirmedReadMs = before.readMs }
            fieldTurn = flight.readTurn
        case .category:
            isRead = false
            flight.categoryTurn += 1
            flight.categoryInFlight += 1
            if flight.confirmedCategory == nil { flight.confirmedCategory = before.category }
            fieldTurn = flight.categoryTurn
        }
        markFlights[postID] = flight
        hostMarkTurn += 1
        let hostTurn = hostMarkTurn
        markFailures[postID] = nil
        replace(postID) { $0.applying(mark, nowMs: PhoneIdea.milliseconds(Date())) }
        var command = BNMarkXPost()
        command.postID = postID
        command.mark = mark
        let reason: String
        do {
            let result = try await host.run(.markXPost(command))
            guard owner == hostVersion else { return }
            switch result.result {
            case .xPosts(let answer)?:
                var flight = markFlights[postID] ?? MarkFlight()
                let isLatest = finish(&flight, isRead: isRead, fieldTurn: fieldTurn)
                let isNewestReply = hostTurn > appliedHostMark
                if isNewestReply {
                    appliedHostMark = hostTurn
                    takeCounts(answer)
                }
                if let now = answer.posts.first(where: { $0.postID == postID }) {
                    if isRead {
                        if fieldTurn > flight.appliedReadTurn {
                            flight.appliedReadTurn = fieldTurn
                            flight.confirmedReadMs = flight.readInFlight > 0 ? now.readMs : nil
                        } else if flight.readInFlight == 0 {
                            flight.confirmedReadMs = nil
                        }
                    } else {
                        if fieldTurn > flight.appliedCategoryTurn {
                            flight.appliedCategoryTurn = fieldTurn
                            flight.confirmedCategory = flight.categoryInFlight > 0 ? now.category : nil
                        } else if flight.categoryInFlight == 0 {
                            flight.confirmedCategory = nil
                        }
                    }
                    if isLatest {
                        replace(postID) { existing in
                            let keptRead = isRead ? now.readMs : ((flight.readInFlight > 0 || !isNewestReply) ? existing.readMs : now.readMs)
                            let keptCategory = isRead ? ((flight.categoryInFlight > 0 || !isNewestReply) ? existing.category : now.category) : now.category
                            var updated = existing.taking(now)
                            updated.readMs = keptRead
                            updated.category = keptCategory
                            return updated
                        }
                    }
                } else {
                    if isRead, flight.readInFlight == 0 { flight.confirmedReadMs = nil }
                    if !isRead, flight.categoryInFlight == 0 { flight.confirmedCategory = nil }
                }
                markFlights[postID] = (flight.readInFlight == 0 && flight.categoryInFlight == 0) ? nil : flight
                return
            case .error(let error)?:
                ideasLog.error("mark_x_post \(postID, privacy: .public) refused: \(error.message, privacy: .public)")
                reason = IdeasStore.isOlderHost(error) ? XMarkWords.olderHost : error.message
            default:
                ideasLog.error("mark_x_post \(postID, privacy: .public) got another result")
                reason = IdeasError.unexpected.description
            }
        } catch {
            ideasLog.error("mark_x_post \(postID, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            reason = IdeasStore.reason(error, host: host.name())
        }
        guard owner == hostVersion else { return }
        var done = markFlights[postID] ?? MarkFlight()
        let isLatest = finish(&done, isRead: isRead, fieldTurn: fieldTurn)
        if isLatest {
            if isRead {
                let saved = done.confirmedReadMs ?? before.readMs
                done.confirmedReadMs = nil
                replace(postID) { post in
                    var back = post
                    back.readMs = saved
                    return back
                }
            } else {
                let saved = done.confirmedCategory ?? before.category
                done.confirmedCategory = nil
                replace(postID) { post in
                    var back = post
                    back.category = saved
                    return back
                }
            }
            markFailures[postID] = XMarkWords.failed(mark, reason: reason)
        } else {
            if isRead, done.readInFlight == 0 { done.confirmedReadMs = nil }
            if !isRead, done.categoryInFlight == 0 { done.confirmedCategory = nil }
        }
        markFlights[postID] = (done.readInFlight == 0 && done.categoryInFlight == 0) ? nil : done
    }

    private func finish(_ flight: inout MarkFlight, isRead: Bool, fieldTurn: Int) -> Bool {
        if isRead {
            flight.readInFlight = max(0, flight.readInFlight - 1)
            return fieldTurn == flight.readTurn
        } else {
            flight.categoryInFlight = max(0, flight.categoryInFlight - 1)
            return fieldTurn == flight.categoryTurn
        }
    }

    private func replace(_ postID: String, _ change: (PhoneXPost) -> PhoneXPost) {
        guard let index = posts.firstIndex(where: { $0.id == postID }) else { return }
        posts[index] = change(posts[index])
    }

    /// The line under the filter (CONTRACTS-18.md 6.2, 7); nil when there is
    /// nothing to say yet.
    var line: XSyncLine? {
        if olderHost { return .olderHost }
        if syncing { return .syncing }
        guard let account else { return syncFailure.map(XSyncLine.problem) }
        if !account.clientIDSet || !account.signedIn { return .signIn }
        if !account.problem.isEmpty { return .problem(account.problem) }
        if let syncFailure { return .problem(syncFailure) }
        guard account.lastSyncMs > 0 else { return nil }
        return account.lastSyncNew > 0 ? .newPosts(Int(account.lastSyncNew)) : .upToDate
    }

    // MARK: Asks (5.4)

    func refreshAsks() async {
        guard !listingAsks, !olderHost else { return }
        guard host.isReady() else {
            if asksList == .loading { asksList = .notLoaded }
            return
        }
        let owner = hostVersion
        listingAsks = true
        sourceList = nil
        let version = buildVersion
        let machine = host.retryMachine?()
        let before = askUpdates
        defer { if owner == hostVersion { listingAsks = false } }
        if asksList != .loaded { asksList = .loading }
        do {
            let result = try await host.run(.listAsks(BNListAsks()))
            guard owner == hostVersion, before == askUpdates else { return }
            switch result.result {
            case .asks(let list)?:
                olderHost = false
                asks = list.asks
                asksMachine = machine
                sourceVersion = version
                sourceList = UUID()
                asksList = .loaded
                let listed = Dictionary(grouping: asks, by: \.askID)
                retries = retries.filter { listed[$0.key] != nil }.mapValues { state in
                    if case .unconfirmed(let start, _) = state, let rows = listed[start.askID], rows.count == 1,
                       let ask = rows.first, start.matchesRetry(ask) { return .sent }
                    return state
                }
                retryDestinations = retryDestinations.filter { id, _ in
                    if case .unconfirmed = retries[id] { return true }
                    return false
                }
            case .error(let error)?:
                ideasLog.error("list_asks failed: \(error.message, privacy: .public)")
                olderHost = IdeasStore.isOlderHost(error)
                asksList = .failed(error.message)
            default:
                asksList = .failed(IdeasError.unexpected.description)
            }
        } catch {
            guard owner == hostVersion, before == askUpdates else { return }
            ideasLog.error("list_asks failed: \(String(describing: error), privacy: .public)")
            asksList = .failed(IdeasStore.reason(error, host: host.name()))
        }
    }

    /// The link of "Started in <project>": the Asks page comes forward.
    func showAsks() {
        asksRequest += 1
    }

    // MARK: Build it (5.1)

    static let hostChanged = IdeasError.refused("The Mac for Ideas changed.")

    /// `start_build`. The ask answered goes first in the list, and the project
    /// and the agent are picked first next time. A retry of the same
    /// `askID` gets the stored ask.
    @discardableResult
    func startBuild(_ request: BuildRequest, askID: String) async throws -> BNAsk {
        if let version = request.version {
            guard version == buildVersion else { throw Self.hostChanged }
            let current = buildChoices
            if let bookmark = request.bookmark {
                guard case .xPost(let id) = request.source, current.bookmark(id: id) == bookmark else {
                    throw IdeasError.refused("The bookmark changed. Reopen Build it.")
                }
            }
            guard BuildItSheet.canStart(current, project: request.projectID, agent: request.agent),
                  let name = request.projectName,
                  current.projects.contains(where: {
                      $0.id.utf8.elementsEqual(request.projectID.utf8) && $0.name.utf8.elementsEqual(name.utf8)
                  }) else { throw IdeasError.refused("The project or agent changed. Reopen Build it.") }
        }
        return try await submit(Self.build(request, askID: askID), destination: request.destination, bookmark: request.bookmark)
    }

    private static func build(_ request: BuildRequest, askID: String) -> BNStartBuild {
        var start = BNStartBuild()
        start.askID = askID
        switch request.source {
        case .idea(let id): start.ideaID = id
        case .xPost(let id): start.xPostID = id
        }
        start.projectID = request.projectID
        start.agent = request.agent
        start.note = request.note
        return start
    }

    private func currentDestination(_ start: BNStartBuild, on machine: PhoneMachineLink.ID?) -> BuildReview.Destination? {
        guard buildKeys(on: machine) != nil else { return nil }
        return BuildReview(host.work(), machine: machine).destination(project: start.projectID, agent: start.agent)
    }

    private func submit(
        _ start: BNStartBuild, destination: BuildReview.Destination?, bookmark: BuildBookmark? = nil
    ) async throws -> BNAsk {
        guard host.isReady() else { throw IdeasError.notConnected(host: host.name()) }
        let machine = host.retryMachine?()
        if let destination, currentDestination(start, on: machine) != destination {
            throw IdeasError.refused("The Mac, project or agent changed. Reopen Build it.")
        }
        latestBuild = start.askID
        let owner = hostVersion
        let version = buildVersion
        let ticket = UUID()
        if !start.ideaID.isEmpty { startingIdeas[ticket] = start.ideaID }
        defer { if owner == hostVersion && !start.ideaID.isEmpty { startingIdeas[ticket] = nil } }
        let result: BNCommandResult
        if let destination, let send = host.runReviewedBuild {
            guard let target = destination.machine else { throw Self.hostChanged }
            result = try await send(target, start)
        } else {
            result = try await host.run(.startBuild(start))
        }
        guard owner == hostVersion else { throw Self.hostChanged }
        if destination != nil, version != buildVersion || machine != host.retryMachine?() { throw IdeasError.unexpected }
        if let bookmark, buildChoices.bookmark(id: start.xPostID) != bookmark { throw IdeasError.unexpected }
        switch result.result {
        case .ask(let ask)? where ask.askID == start.askID:
            if destination != nil {
                guard start.matchesRetry(ask) else { throw IdeasError.unexpected }
                askUpdates += 1
            }
            asks.removeAll { $0.askID == ask.askID }
            asks.insert(ask, at: 0)
            if machine == host.retryMachine?(), let keys = buildKeys(on: machine),
               destination == nil || currentDestination(start, on: machine) == destination {
                defaults.set(start.projectID, forKey: keys.project)
                defaults.set(start.agent, forKey: keys.agent)
            }
            return ask
        case .error(let error)?:
            ideasLog.error("start_build refused: \(error.message, privacy: .public)")
            throw IdeasError.refused(error.message)
        default:
            throw IdeasError.unexpected
        }
    }

    /// The projects and agents of the ideas host, the last used first.
    var buildChoices: BuildItChoices {
        let work = host.work()
        let machine = host.retryMachine?()
        let keys = buildKeys(on: machine)
        var choices = BuildItChoices.of(
            work, host: host.name(), ready: host.isReady(),
            lastProject: keys.flatMap { defaults.string(forKey: $0.project) },
            lastAgent: keys.flatMap { defaults.string(forKey: $0.agent) })
        choices.version = buildVersion
        if keys != nil { choices.review = BuildReview(work, machine: machine) }
        if !olderHost {
            choices.sourceProjects = work.projects
            if list == .loaded {
                if host.retryMachine == nil {
                    choices.sourcePosts = posts
                } else {
                    choices.postList = postList
                    if keys != nil, let machine, currentPosts(on: machine) {
                        // Cached older pages may stay visible across a refresh. They
                        // do not prove that this list returned the same saved copy.
                        choices.sourcePosts = posts.filter {
                            sourcePosts[$0.id] == postList && filter.keeps($0)
                        }
                    }
                }
            }
        }
        return choices
    }

    nonisolated static let lastProject = "build.lastProject"
    nonisolated static let lastAgent = "build.lastAgent"

    // A pairing record can be reused. Only the verified Mac ID survives reconnects.
    private func buildKeys(on machine: PhoneMachineLink.ID?) -> (project: String, agent: String)? {
        guard host.retryMachine != nil else { return (Self.lastProject, Self.lastAgent) }
        guard host.isReady(), let machine, let recordID, !recordID.isEmpty,
              machine.source.recordID.utf8.elementsEqual(recordID.utf8),
              machine.epoch != nil, BastionID.isValid(machine.source.hostID) else { return nil }
        return Self.buildKeys(for: machine.source.hostID)
    }

    private static func buildKeys(for hostID: String) -> (project: String, agent: String) {
        let suffix = "." + hostID
        return (lastProject + suffix, lastAgent + suffix)
    }

    #if DEBUG || targetEnvironment(simulator)
    // Only explicit launch arguments belong to the sample Mac. Stored global choices have no owner.
    static func seedFixtureChoices(in suite: UserDefaults, arguments: [String: Any]) {
        let keys = buildKeys(for: FixtureHost.hostID)
        for (argument, key) in [(lastProject, keys.project), (lastAgent, keys.agent)] {
            if let choice = arguments[argument] as? String, !choice.isEmpty {
                suite.set(choice, forKey: key)
            }
        }
    }
    #endif

    // MARK: A3127 Try again

    private func canReview(_ id: String) -> Bool {
        retries[id]?.canReview ?? true
    }

    private func currentFailure(_ id: String) -> BNAsk? {
        guard !olderHost, !listingAsks, asksList == .loaded, host.isReady() else { return nil }
        if let lookup = host.retryMachine {
            guard let machine = lookup(), machine.source.recordID == recordID, machine == asksMachine else { return nil }
        }
        let matches = asks.filter { $0.askID == id }
        guard matches.count == 1, let ask = matches.first, ask.askID.utf8.elementsEqual(id.utf8), ask.state == "failed" else { return nil }
        return ask
    }

    private func retryChoices(_ work: WorkState) -> BuildItChoices {
        BuildItChoices.of(work, host: host.name(), ready: host.isReady(), lastProject: nil, lastAgent: nil)
    }

    func retryDraft(_ id: String) -> AskRetryDraft? {
        guard canReview(id) else { return nil }
        let work = host.work()
        guard let ask = currentFailure(id),
              let draft = AskRetryDraft(ask, owner: hostVersion, choices: retryChoices(work), version: buildVersion,
                                        machine: asksMachine, work: work) else {
            retries[id] = .problem("Check the connection and refresh Asks before trying again.")
            return nil
        }
        retries[id] = nil
        return draft
    }

    func startRetry(_ draft: AskRetryDraft, request: BuildRequest, askID: String) async throws {
        guard draft.owner == hostVersion, draft.version == buildVersion, draft.machine == asksMachine else { throw Self.hostChanged }
        var start = Self.build(request, askID: askID)
        guard canReview(draft.id), let failed = currentFailure(draft.id), failed == draft.failed,
              start.hasSource(failed), start.hasSource(draft.failed), BastionID.isValid(askID), !asks.contains(where: { $0.askID == askID })
        else { throw IdeasError.refused("Close this sheet and refresh Asks before trying again.") }
        let work = host.work()
        guard let destination = draft.destination(start),
              destination == BuildReview(work, machine: asksMachine).destination(project: start.projectID, agent: start.agent),
              BuildItSheet.canStart(retryChoices(work), project: request.projectID, agent: request.agent) else {
            throw IdeasError.refused("The project or agent is no longer available. Reopen this sheet to choose another.")
        }
        if let saved = host.newChatModel(), saved.agent == start.agent { start.model = saved.model }
        await sendRetry(start, from: draft.failed, destination: destination)
    }

    func resendRetry(_ id: String) async {
        guard case .unconfirmed(let start, _) = retries[id] else { return }
        guard let failed = currentFailure(id), start.hasSource(failed), let destination = retryDestinations[id],
              currentDestination(start, on: asksMachine) == destination,
              BuildItSheet.canStart(retryChoices(host.work()), project: start.projectID, agent: start.agent)
        else {
            retries[id] = .unconfirmed(start, "Check the Mac, project and agent, then refresh Asks.")
            return
        }
        await sendRetry(start, from: failed, destination: destination)
    }

    private func sendRetry(_ start: BNStartBuild, from failed: BNAsk, destination: BuildReview.Destination) async {
        let id = failed.askID
        let owner = hostVersion
        let first = canReview(id)
        retryDestinations[id] = nil
        retries[id] = .sending
        do {
            _ = try await submit(start, destination: destination)
            guard owner == hostVersion else { return }
            retries[id] = .sent
        } catch {
            guard owner == hostVersion else { return }
            if first, case IdeasError.refused(let reason) = error {
                retries[id] = .problem(reason)
            } else if asks.contains(where: start.matchesRetry) {
                retries[id] = .sent
            } else {
                // A missing answer is not proof the request failed.
                retryDestinations[id] = destination
                retries[id] = .unconfirmed(start, IdeasStore.reason(error, host: host.name()))
            }
        }
    }

    // MARK: Pictures and videos (4.5, 6.2)

    /// The tile of the picture `id` at `size`, as the cache has it.
    func tile(_ id: String, width: Int, height: Int, _ size: PhotoSize) -> IdeaPhotoTile {
        IdeaPhotoTile(id: id, width: width, height: height, picture: pictures.picture(id, size), failed: pictures.failed.contains(id))
    }

    /// The medium `key` of a listed post or of the post it quotes, and
    /// whether the host downloaded it.
    private func medium(_ key: String) -> (XPostContent.Media, onHost: Bool)? {
        for post in posts {
            if let medium = post.content.media.first(where: { $0.key == key }) { return (medium, post.onHost.contains(key)) }
            if let medium = post.content.quoted?.media.first(where: { $0.key == key }) { return (medium, false) }
        }
        return nil
    }

    /// The bytes of a picture: an author's photo from X; a photo or a still
    /// from the host when it has it, else from X.
    private func pictureData(_ id: String) async throws -> Data {
        guard let bar = id.firstIndex(of: "|") else { throw XMediaError.unknown }
        let (kind, value) = (id[..<bar], String(id[id.index(after: bar)...]))
        if kind == "avatar" {
            guard let url = XMediaAddress.allowed(URL(string: value)) else { throw XMediaError.notX }
            return try await fetch(url)
        }
        let preview = kind == "preview"
        guard let (medium, onHost) = medium(value) else { throw XMediaError.unknown }
        if onHost {
            do {
                return try await hostMedia(value, preview: preview && medium.kind != .photo)
            } catch {
                ideasLog.notice("x media \(value, privacy: .public) from the host failed, from X now: \(String(describing: error), privacy: .public)")
            }
        }
        guard let address = preview ? medium.previewURL : medium.url else { throw XMediaError.unknown }
        guard let url = XMediaAddress.allowed(address) else { throw XMediaError.notX }
        return try await fetch(url)
    }

    /// The whole of a downloaded medium, read from the host chunk after chunk.
    private func hostMedia(_ key: String, preview: Bool) async throws -> Data {
        var data = Data()
        try await readHostMedia(key, preview: preview) { data.append($0) }
        return data
    }

    /// Reads a medium of the host from its start, giving each chunk to `take`.
    private func readHostMedia(_ key: String, preview: Bool, take: (Data) throws -> Void) async throws {
        guard host.isReady() else { throw IdeasError.notConnected(host: host.name()) }
        var offset: UInt64 = 0
        while true {
            var read = BNReadXMedia()
            read.mediaKey = key
            read.offset = offset
            read.preview = preview
            let result = try await host.run(.readXMedia(read))
            switch result.result {
            case .xMediaChunk(let chunk)?:
                try take(chunk.data)
                offset += UInt64(chunk.data.count)
                if chunk.data.isEmpty || offset >= chunk.totalBytes { return }
            case .error(let error)?:
                throw IdeasError.refused(error.message)
            default:
                throw IdeasError.unexpected
            }
        }
    }

    /// Where the copies of videos go: the temporary folder of the app.
    nonisolated static let videoFolder = FileManager.default.temporaryDirectory.appendingPathComponent("x-media", isDirectory: true)

    /// A video or a GIF the host downloaded, as a file to play: written once
    /// into `videos`, chunk after chunk, then kept for the run. One read for
    /// each key: a second ask waits for the first.
    func videoFile(_ key: String) async throws -> URL {
        guard !key.isEmpty, key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }) else {
            throw XMediaError.unknown
        }
        let file = videos.appendingPathComponent("\(key).mp4")
        if FileManager.default.fileExists(atPath: file.path) { return file }
        if let reading = videoReads[key] { return try await reading.value }
        let reading = Task { try await self.writeVideo(key, to: file) }
        videoReads[key] = reading
        defer { videoReads[key] = nil }
        return try await reading.value
    }

    private func writeVideo(_ key: String, to file: URL) async throws -> URL {
        try FileManager.default.createDirectory(at: videos, withIntermediateDirectories: true)
        let part = videos.appendingPathComponent("\(key).part")
        FileManager.default.createFile(atPath: part.path, contents: nil)
        let handle = try FileHandle(forWritingTo: part)
        do {
            try await readHostMedia(key, preview: false) { try handle.write(contentsOf: $0) }
            try handle.close()
            try FileManager.default.moveItem(at: part, to: file)
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: part)
            throw error
        }
        return file
    }

    /// The bytes at `url`, an address of X's media only.
    nonisolated static func download(_ url: URL) async throws -> Data {
        guard let url = XMediaAddress.allowed(url) else { throw XMediaError.notX }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw XMediaError.status(status) }
        return data
    }
}

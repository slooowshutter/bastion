import Foundation
import Observation
import BastionKit

// Card A1803 (CONTRACTS-18.md 4.1, 4.6, 5, 7). The posts bookmarked on X and
// the asks of Build it, on the ideas host: each time the Ideas tab comes
// forward and on pull to refresh, the list the host has, then a sync of X,
// then the list again when new posts came; the asks; the pictures of the
// posts, from the host when it downloaded them, else from X's address.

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
    private(set) var account: BNXAccount?
    private(set) var list: IdeasListState = .notLoaded
    private(set) var syncing = false
    /// Why the last `sync_x` was refused, when it was.
    private(set) var syncFailure: String?
    /// The host does not know the commands of part 18: until it answers one,
    /// or a new connection comes.
    private(set) var olderHost = false
    /// Every ask of the host, newest first.
    private(set) var asks: [BNAsk] = []
    private(set) var asksList: IdeasListState = .notLoaded
    /// Grows each time a link asks for the Asks page.
    private(set) var asksRequest = 0
    /// The pictures of the posts: authors, photos and the stills of videos.
    @ObservationIgnored private(set) var pictures = IdeaPhotoCache(bytes: { _ in throw XMediaError.unknown })

    @ObservationIgnored let host: IdeasHost
    @ObservationIgnored private let fetch: @Sendable (URL) async throws -> Data
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var listing = false
    @ObservationIgnored private var listingAsks = false
    @ObservationIgnored private var loadingMore = false
    /// The `seq` of the last post of the last page the host gave: the next
    /// page starts below it, whether that post read as a post or not.
    @ObservationIgnored private var cursor: Int64 = 0
    /// The copies of videos read from the host, for the run.
    @ObservationIgnored private let videos: URL
    /// The reads of videos on their way: one for each key.
    @ObservationIgnored private var videoReads: [String: Task<URL, any Error>] = [:]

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
    }

    // MARK: The list and the sync (4.1, 4.6)

    /// What the tab asks each time it comes forward and on pull to refresh:
    /// the posts the host has, then the asks and a sync of X at once.
    func refresh() async {
        await refreshPosts()
        guard !olderHost, list == .loaded else { return }
        async let asks: Void = refreshAsks()
        await sync()
        await asks
    }

    /// The newest posts of the host (`list_x_posts` from the top), with the
    /// folders and the account. While the host is not ready, the last list stays.
    func refreshPosts() async {
        guard !listing else { return }
        guard host.isReady() else {
            if list == .loading { list = .notLoaded }
            return
        }
        listing = true
        defer { listing = false }
        if list != .loaded { list = .loading }
        do {
            let result = try await host.run(.listXPosts(BNListXPosts()))
            switch result.result {
            case .xPosts(let page)?:
                olderHost = false
                take(page, after: nil)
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
            ideasLog.error("list_x_posts failed: \(String(describing: error), privacy: .public)")
            list = .failed(IdeasStore.reason(error, host: host.name()))
        }
    }

    /// The next page of older posts, once the end of the list shows. A page
    /// that adds no post that reads (none does, or all were listed) is
    /// followed by the next, so the end of the list never waits for nothing.
    func loadMore() async {
        guard more, !loadingMore, host.isReady() else { return }
        loadingMore = true
        defer { loadingMore = false }
        while more {
            let before = posts.count
            var command = BNListXPosts()
            command.beforeSeq = cursor
            do {
                let result = try await host.run(.listXPosts(command))
                switch result.result {
                case .xPosts(let page)?:
                    take(page, after: cursor)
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
                moreFailure = IdeasStore.reason(error, host: host.name())
                return
            }
            if posts.count > before { return }
        }
    }

    /// One page of the host: from the top (`after` nil) it takes the place
    /// of the newest posts, and the older pages read before stay (a post
    /// may be on screen); else it goes at the end.
    private func take(_ page: BNXPosts, after seq: Int64?) {
        let read = page.posts.compactMap(PhoneXPost.init)
        if read.count < page.posts.count {
            ideasLog.error("\(page.posts.count - read.count, privacy: .public) posts of X do not read as posts")
        }
        // The cursor follows the host's page, not what of it reads.
        let end = page.posts.last?.seq
        if seq == nil {
            // Posts are never changed on the host (4.1): the older ones read before still hold.
            let kept = page.more ? posts.filter { $0.seq < (end ?? .max) } : []
            posts = read + kept
            if kept.isEmpty {
                more = page.more && end != nil
                cursor = end ?? 0
            }
        } else {
            let known = Set(posts.map(\.id))
            posts += read.filter { !known.contains($0.id) }
            // An empty page ends the list: nothing to read below it.
            more = page.more && end != nil
            cursor = end ?? cursor
        }
        folders = page.folders.map { PhoneXFolder(id: $0.folderID, name: $0.name, count: Int($0.count)) }
        if page.hasAccount { account = page.account }
    }

    /// Reads the new bookmarks on the host (`sync_x`), then the list again
    /// when some came. One at a time; nothing while the host holds no token.
    func sync() async {
        guard !syncing, !olderHost, host.isReady(), account?.signedIn != false else { return }
        syncing = true
        defer { syncing = false }
        do {
            let result = try await host.run(.syncX(BNSyncX()))
            switch result.result {
            case .xSync(let sync)?:
                syncFailure = nil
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
        listingAsks = true
        defer { listingAsks = false }
        if asksList != .loaded { asksList = .loading }
        do {
            let result = try await host.run(.listAsks(BNListAsks()))
            switch result.result {
            case .asks(let list)?:
                olderHost = false
                asks = list.asks
                asksList = .loaded
            case .error(let error)?:
                ideasLog.error("list_asks failed: \(error.message, privacy: .public)")
                olderHost = IdeasStore.isOlderHost(error)
                asksList = .failed(error.message)
            default:
                asksList = .failed(IdeasError.unexpected.description)
            }
        } catch {
            ideasLog.error("list_asks failed: \(String(describing: error), privacy: .public)")
            asksList = .failed(IdeasStore.reason(error, host: host.name()))
        }
    }

    /// The link of "Started in <project>": the Asks page comes forward.
    func showAsks() {
        asksRequest += 1
    }

    // MARK: Build it (5.1)

    /// `start_build`. The ask answered goes first in the list, and the project
    /// and the agent are picked first next time. A retry of the same
    /// `askID` gets the stored ask.
    @discardableResult
    func startBuild(_ request: BuildRequest, askID: String) async throws -> BNAsk {
        guard host.isReady() else { throw IdeasError.notConnected(host: host.name()) }
        var start = BNStartBuild()
        start.askID = askID
        switch request.source {
        case .idea(let id): start.ideaID = id
        case .xPost(let id): start.xPostID = id
        }
        start.projectID = request.projectID
        start.agent = request.agent
        start.note = request.note
        let result = try await host.run(.startBuild(start))
        switch result.result {
        case .ask(let ask)?:
            asks.removeAll { $0.askID == ask.askID }
            asks.insert(ask, at: 0)
            defaults.set(request.projectID, forKey: Self.lastProject)
            defaults.set(request.agent, forKey: Self.lastAgent)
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
        BuildItChoices.of(
            host.work(), host: host.name(), ready: host.isReady(), lastProject: defaults.string(forKey: Self.lastProject),
            lastAgent: defaults.string(forKey: Self.lastAgent))
    }

    nonisolated static let lastProject = "build.lastProject"
    nonisolated static let lastAgent = "build.lastAgent"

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

import Foundation
import CryptoKit
import BastionKit

// Card A1803 (CONTRACTS-18.md 7). What the Ideas tab draws of the posts
// bookmarked on X: a post as the phone keeps it, the rows of the merged list,
// the filter, the line of the sync, the screen of one post, and the rows of
// Asks. Values only: the store fills them, the views draw them.

/// One post of X as the host listed it, read once into what the screens draw.
struct PhoneXPost: Identifiable, Equatable, Sendable {
    var content: XPostContent
    /// The order of the bookmark on the host: higher is newer (4.1).
    var seq: Int64
    var savedMs: Int64
    var folderIDs: [String]
    /// The media that the host downloaded (`stored`), by key.
    var onHost: Set<String>
    /// Card A1805 (CONTRACTS-18.md 11.1): when the owner marked it read; 0: not read.
    var readMs: Int64
    /// The owner's category; empty: none.
    var category: String

    var id: String { content.id }

    // A mark may refresh the metadata without replacing the text on screen.
    // Never approve a different document under the same ID.
    private(set) var document: SHA256.Digest?

    /// Nil when the JSON of the host does not read as a post.
    init?(_ post: BNXPost) {
        guard let content = XPostContent(json: post.json) else { return nil }
        self.content = content
        document = SHA256.hash(data: Data(post.json.utf8))
        seq = post.seq
        savedMs = post.savedMs
        folderIDs = post.folderIds
        onHost = Self.stored(post)
        readMs = post.readMs
        category = post.category
    }

    init(
        content: XPostContent, seq: Int64, savedMs: Int64, folderIDs: [String] = [], onHost: Set<String> = [], readMs: Int64 = 0,
        category: String = ""
    ) {
        self.content = content
        self.seq = seq
        self.savedMs = savedMs
        self.folderIDs = folderIDs
        self.onHost = onHost
        self.readMs = readMs
        self.category = category
    }

    var saved: Date { Date(timeIntervalSince1970: Double(savedMs) / 1000) }

    var isRead: Bool { readMs > 0 }

    /// The post as the host answered it, with the content read before: the
    /// JSON of a post never changes (CONTRACTS-18.md 11), only what is kept
    /// beside it.
    func taking(_ post: BNXPost) -> PhoneXPost {
        var next = self
        if !post.postID.utf8.elementsEqual(id.utf8) || post.savedMs != savedMs || post.seq != seq
            || document != SHA256.hash(data: Data(post.json.utf8)) {
            next.document = nil
        }
        next.folderIDs = post.folderIds
        next.onHost = Self.stored(post)
        next.readMs = post.readMs
        next.category = post.category
        return next
    }

    /// The post with `mark`, as the host applies it (11.3): a post read
    /// already keeps its time.
    func applying(_ mark: XMark, nowMs: Int64) -> PhoneXPost {
        var next = self
        switch mark {
        case .read(let read): next.readMs = read ? (isRead ? readMs : nowMs) : 0
        case .category(let name): next.category = name
        }
        return next
    }

    private static func stored(_ post: BNXPost) -> Set<String> {
        Set(post.media.filter { $0.state == "stored" }.map(\.mediaKey))
    }
}

/// One mark of the owner's on a post (CONTRACTS-18.md 11.3): read or not, or
/// a category (empty: none), as `mark_x_post` sends it.
typealias XMark = BNMarkXPost.OneOf_Mark

/// A category of the owner's, with its posts on the host (CONTRACTS-18.md 11.2).
struct PhoneXCategory: Identifiable, Equatable, Sendable {
    var name: String
    var count: Int
    /// Its posts not read yet.
    var unread: Int

    var id: String { name }
}

/// The filters that the host applies to the list of posts (11.2), sent with
/// every page.
struct XPostFilter: Equatable, Sendable {
    /// Empty selects all bookmark folders on this host.
    var folderID = ""
    /// Empty: every post; else this category, its case ignored.
    var category = ""
    /// Only the posts not read.
    var unread = false

    var isOn: Bool { !folderID.isEmpty || unread || !category.isEmpty }

    /// True when the marks of `post` still match the filter: a list read again
    /// keeps only these from the older pages read before.
    func keeps(_ post: PhoneXPost) -> Bool {
        (folderID.isEmpty || post.folderIDs.contains(folderID))
            && (!unread || !post.isRead) && (category.isEmpty || XCategoryName.same(post.category, category))
    }
}

/// A bookmark folder of X, with the count of its posts on the host.
struct PhoneXFolder: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var count: Int
}

/// All · Ideas · X, at the top of the list (CONTRACTS-18.md 6.2, 7).
enum IdeasFilter: String, CaseIterable, Sendable {
    case all, ideas, x

    var title: String {
        switch self {
        case .all: "All"
        case .ideas: "Ideas"
        case .x: "X"
        }
    }
}

/// The line under the filter: where the sync of X stands.
enum XSyncLine: Equatable, Sendable {
    case syncing
    case newPosts(Int)
    case upToDate
    /// The `problem` of the last sync, as the host says it.
    case problem(String)
    /// The host holds no token of X.
    case signIn
    /// The host does not know the commands of X.
    case olderHost

    var text: String {
        switch self {
        case .syncing: "Syncing your bookmarks…"
        case .newPosts(let count): count == 1 ? "1 new post" : "\(count) new posts"
        case .upToDate: "Up to date"
        case .problem(let problem): problem
        case .signIn: "Sign in to X on your Mac: Settings → Vault."
        case .olderHost: "Your Mac runs an older Bastion. Update it to get your bookmarks from X."
        }
    }

    /// Said in the warning color.
    var isWarning: Bool {
        if case .problem = self { return true }
        return false
    }
}

/// A picture of a post on screen: an author's photo, a photo, or the still
/// of a video. Its ID tells the store where its bytes come from.
enum XPictureID {
    static func avatar(_ url: URL) -> String { "avatar|" + url.absoluteString }
    static func media(_ key: String) -> String { "media|" + key }
    static func preview(_ key: String) -> String { "preview|" + key }

    /// The picture that a list or a grid shows of `media`: the photo, else
    /// the still of the video or the GIF.
    static func shown(_ media: XPostContent.Media) -> String {
        media.kind == .photo ? self.media(media.key) : preview(media.key)
    }
}

/// One post in the list, as X draws it in a timeline (6.2).
struct XPostRow: Identifiable, Equatable, Sendable {
    var id: String
    var savedMs: Int64
    /// Today, Yesterday, Previous 7 days or Earlier, by when it was saved.
    var section: String
    var name: String
    var username: String
    var verified: Bool
    /// When it was posted, as X writes it: "3h", "14 Nov".
    var date: String
    /// The long text when there is one, its links as X shows them.
    var text: String
    var avatar: IdeaPhotoTile?
    /// The first photo, or the still of the video, as a square at the right.
    var thumb: IdeaPhotoTile?
    var thumbKind: XPostContent.MediaKind?
    var mediaCount: Int
    /// "Quoting @lenaortiz_dev", for a post that quotes another.
    var quoting: String?
    /// The names of its bookmark folders.
    var folders: [String]
    var folderIDs: [String]
    var link: URL
    /// Card A1805 (CONTRACTS-18.md 11.5): not read yet, with the dot of Mail.
    var unread = false
    /// The owner's category, as a small label beside the folders; empty: none.
    var category = ""
    /// Why the last mark of the post did not hold, under it.
    var failure: String? = nil

    /// Who wrote it, for a line: "Sam Rivera (@samrivera)".
    var author: String { name.isEmpty ? "@\(username)" : "\(name) (@\(username))" }

    /// Search only the loaded posts, independently of what the host filters.
    func matches(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        let handle = query.hasPrefix("@") ? String(query.dropFirst()) : query
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return text.range(of: query, options: options) != nil || name.range(of: query, options: options) != nil
            || (!handle.isEmpty && username.range(of: handle, options: options) != nil)
    }
}

/// One item of the merged list.
enum IdeasItem: Identifiable, Equatable, Sendable {
    case idea(IdeaRow)
    case post(XPostRow)

    var id: String {
        switch self {
        case .idea(let row): "idea." + row.id
        case .post(let row): "post." + row.id
        }
    }
}

/// The items of one day or span, under its head.
struct IdeasItemSection: Identifiable, Equatable, Sendable {
    var title: String
    var items: [IdeasItem]
    /// Its place in the list: a title may come twice around midnight.
    var place = 0
    var id: String { "\(place).\(title)" }
}

/// What the screen of one post shows (7).
struct XPostValues: Equatable, Sendable {
    var post: XPostContent
    var avatar: IdeaPhotoTile?
    /// A tile for each medium, in the post's order: the photo, or the still.
    var media: [IdeaPhotoTile]
    var quotedAvatar: IdeaPhotoTile?
    var quotedMedia: [IdeaPhotoTile]
    /// "09:12 · 24 Nov 2026".
    var posted: String
    /// "Saved Saturday 21 November at 14:02".
    var saved: String
    var folders: [String]
    /// The date of the quoted post, as a timeline writes it.
    var quotedDate: String
    /// Card A1805 (CONTRACTS-18.md 11.5): the owner's marks, and the
    /// categories of the host for its Category menu.
    var isRead = false
    var category = ""
    var categories: [PhoneXCategory] = []
    /// Why the last mark of the post did not hold.
    var failure: String? = nil

    /// The photos only, for the viewer, with the place of each in `media`.
    var photos: [(place: Int, tile: IdeaPhotoTile)] {
        post.media.indices.filter { post.media[$0].kind == .photo && media.indices.contains($0) }.map { ($0, media[$0]) }
    }
}

/// What a Build it starts from, as the sheet shows it at its top (6.3).
enum BuildItSource: Identifiable, Equatable, Sendable {
    case post(id: String, name: String, username: String, verified: Bool, line: String, avatar: IdeaPhotoTile?)
    case idea(id: String, title: String)

    var id: String {
        switch self {
        case .post(let id, _, _, _, _, _): "post." + id
        case .idea(let id, _): "idea." + id
        }
    }

    var command: BuildSource {
        switch self {
        case .post(let id, _, _, _, _, _): .xPost(id)
        case .idea(let id, _): .idea(id)
        }
    }

    /// For a post: what Bastion puts in the workspace.
    var what: String {
        switch self {
        case .post: "the post and its photos and videos"
        case .idea: "the idea and its photos"
        }
    }
}

/// One project or agent that the sheet offers.
struct BuildChoice: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
}

/// What the Build it sheet offers on the ideas host.
struct BuildItChoices: Equatable, Sendable {
    /// The git projects of the host, by name.
    var projects: [BuildChoice] = []
    /// The agents of the host, the default first.
    var agents: [BuildChoice] = []
    /// The project and the agent picked first: the last used, else the first.
    var project = ""
    var agent = ""
    var host = ""
    /// The host is connected now.
    var ready = false
    // Only a new build on the current Ideas host offers a suggestion.
    // A retry keeps its own choices, even if a project has disappeared.
    var version: Int?
    var review: BuildReview?
    var rememberedProject = false
    var sourceProjects: [BNProject] = []
    var sourcePosts: [PhoneXPost] = []
    var postList: UUID?

    func bookmark(_ source: BuildItSource) -> BuildBookmark? {
        guard case .post(let id, let name, let username, let verified, let line, _) = source,
              let post = sourcePosts.first(where: { $0.id == id }),
              post.content.authorName.utf8.elementsEqual(name.utf8),
              post.content.username.utf8.elementsEqual(username.utf8), post.content.verified == verified,
              (post.content.shown.split(whereSeparator: \.isNewline).first ?? "").utf8.elementsEqual(line.utf8)
        else { return nil }
        return bookmark(id: id)
    }

    func bookmark(id: String) -> BuildBookmark? {
        guard let postList, !id.isEmpty, sourcePosts.count(where: { $0.id == id }) == 1,
              let post = sourcePosts.first(where: { $0.id.utf8.elementsEqual(id.utf8) }),
              let document = post.document else { return nil }
        return BuildBookmark(list: postList, id: Data(id.utf8), document: document)
    }

    static let none = BuildItChoices()

    var displayHost: String? {
        guard !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !host.contains("/"), !host.contains("\\"), !PhoneKeyPriorities.containsIdentifier(host),
              !ToolCallText.sensitive(host) else { return nil }
        return host
    }

    func runsOn(version: Int?, review: BuildReview?) -> String {
        guard version == self.version else { return "Unavailable" }
        guard ready else { return "Not connected" }
        // Retry drafts and pictures already hold a fixed snapshot of their Mac.
        if version != nil {
            guard let machine = review?.machine, machine.epoch != nil, machine == self.review?.machine else { return "Unavailable" }
        }
        return displayHost ?? "Unknown Mac"
    }

    /// Keep the original order and IDs. These names are only for the sheet.
    var displayProjects: [BuildChoice] {
        var result = projects
        var reserved = Set(projects.map(\.name))
        let sources = Dictionary(grouping: ready && review?.machine?.epoch != nil ? sourceProjects : [], by: \.projectID)
        for peers in Dictionary(grouping: projects.indices, by: { projects[$0].name }).values where peers.count > 1 {
            var repositories: [Int: String] = [:]
            for index in peers {
                let choice = projects[index]
                // Check each component so a private prefix after the slash is caught too.
                guard !choice.id.isEmpty, let rows = sources[choice.id], rows.count == 1, let row = rows.first,
                      row.kind == .git, !row.chief, row.projectID.utf8.elementsEqual(choice.id.utf8),
                      row.name.utf8.elementsEqual(choice.name.utf8),
                      let repo = GitHubOrigin.repository(row.originURL), !PhoneKeyPriorities.containsIdentifier(repo),
                      repo.split(separator: "/").allSatisfy({ !ToolCallText.sensitive(String($0)) }) else { continue }
                repositories[index] = repo
            }
            let counts = Dictionary(grouping: repositories.values, by: { $0.lowercased() })
            let ordered = peers.sorted { projects[$0].id < projects[$1].id }
            var suffix = 0
            for (offset, index) in ordered.enumerated() {
                let base = projects[index].name
                if let repo = repositories[index], counts[repo.lowercased()]?.count == 1,
                   reserved.insert("\(base) · \(repo)").inserted {
                    result[index].name = "\(base) · \(repo)"
                    continue
                }
                // Another project may already have the numbered name.
                suffix = max(suffix, offset)
                repeat {
                    suffix += 1
                    result[index].name = "\(base) (\(suffix))"
                } while !reserved.insert(result[index].name).inserted
            }
        }
        return result
    }

    func initialProject(named: BuildChoice?) -> String {
        rememberedProject ? project : named?.id ?? project
    }

    func namedProject(for source: BuildItSource) -> BuildChoice? {
        guard ready, version != nil else { return nil }
        let match: BNProject?
        switch source {
        case .idea(_, let title):
            match = BuildProjectMatch.named(in: title, projects: sourceProjects)
        case .post(let id, _, _, _, let line, _):
            guard let post = sourcePosts.first(where: { $0.id.utf8.elementsEqual(id.utf8) }),
                  let first = post.content.shown.split(whereSeparator: \.isNewline).first,
                  first.utf8.elementsEqual(line.utf8) else { return nil }
            match = BuildProjectMatch.named(in: post.content.segments, projects: sourceProjects)
        }
        guard let match else { return nil }
        return projects.first { $0.id.utf8.elementsEqual(match.projectID.utf8) && $0.name.utf8.elementsEqual(match.name.utf8) }
    }
}

/// Local to the reviewed list. The request on the wire carries only the post ID.
struct BuildBookmark: Equatable, Sendable {
    let list: UUID
    let id: Data
    let document: SHA256.Digest
}

/// What Start sends (`start_build`), and what the sheet says after it.
struct BuildRequest: Equatable, Sendable {
    var source: BuildSource
    var projectID: String
    var agent: String
    var note: String
    var version: Int?
    var projectName: String?
    var destination: BuildReview.Destination?
    var bookmark: BuildBookmark?
}

/// The state of an ask, as a row says it (5.4).
enum AskState: Equatable, Sendable {
    case starting
    /// The workspace it became, by name; empty when the phone does not list it.
    case started(workspace: String)
    case failed(String)

    var text: String {
        switch self {
        case .starting: "Starting…"
        case .started(let workspace): workspace.isEmpty ? "Started" : "In \(workspace)"
        case .failed(let problem): "Failed: \(problem)"
        }
    }
}

/// One ask in the list of Asks (7, the list of 6.4).
struct AskRow: Identifiable, Equatable, Sendable {
    var id: String
    /// From a post of X, else from an idea.
    var fromPost: Bool
    var title: String
    var project: String
    var agent: String
    var note: String
    /// The device that sent it: "iPhone", "Home Mac".
    var device: String
    var age: String
    var state: AskState
    /// The workspace it opens: set once it started.
    var workspaceID: String

    var opens: Bool {
        if case .started = state { return !workspaceID.isEmpty }
        return false
    }
}

/// The asks of one day or span.
struct AskSection: Identifiable, Equatable, Sendable {
    var title: String
    var rows: [AskRow]
    var id: String { title }
}

extension XPostContent {
    /// The text as X shows it: each link by its short form ("github.com/…").
    var shown: String {
        segments.map { segment in
            switch segment {
            case .text(let text): text
            case .link(let shown, _), .mention(let shown, _), .hashtag(let shown, _): shown
            }
        }.joined()
    }
}

// MARK: Formats

enum XFormat {
    /// A count as X writes it under a post: "734", "1.9K", "112K", "1.2M".
    static func count(_ value: Int) -> String {
        func short(_ number: Double, _ unit: String) -> String {
            let tenths = (number * 10).rounded(.down) / 10
            if number >= 10 || tenths == tenths.rounded(.down) { return "\(Int(number.rounded(.down)))\(unit)" }
            return String(format: "%.1f", tenths) + unit
        }
        switch value {
        case ..<1_000: return String(value)
        case ..<1_000_000: return short(Double(value) / 1_000, "K")
        default: return short(Double(value) / 1_000_000, "M")
        }
    }

    /// When a post was posted, as a timeline of X writes it: "now", "12m",
    /// "3h", then "14 Nov", and "14 Nov 2025" for another year.
    static func date(_ date: Date?, now: Date, calendar: Calendar = .current) -> String {
        guard let date else { return "" }
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 86_400 { return PhoneFormat.age(seconds: max(0, seconds)) }
        return formatted(date, calendar.isDate(date, equalTo: now, toGranularity: .year) ? "d MMM" : "d MMM yyyy", calendar: calendar)
    }

    /// The date line of a post's screen: "09:12 · 24 Nov 2026".
    static func posted(_ date: Date?, calendar: Calendar = .current) -> String {
        guard let date else { return "" }
        return formatted(date, "HH:mm", calendar: calendar) + " · " + formatted(date, "d MMM yyyy", calendar: calendar)
    }

    /// "0:42", "12:05", "1:02:09".
    static func duration(ms: Int) -> String {
        let total = max(0, ms / 1_000)
        let (hours, minutes, seconds) = (total / 3_600, total % 3_600 / 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds) : String(format: "%d:%02d", minutes, seconds)
    }

    private static func formatted(_ date: Date, _ format: String, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}

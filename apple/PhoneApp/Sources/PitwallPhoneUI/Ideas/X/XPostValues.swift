import Foundation
import PitwallKit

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

    var id: String { content.id }

    /// Nil when the JSON of the host does not read as a post.
    init?(_ post: PWXPost) {
        guard let content = XPostContent(json: post.json) else { return nil }
        self.content = content
        seq = post.seq
        savedMs = post.savedMs
        folderIDs = post.folderIds
        onHost = Set(post.media.filter { $0.state == "stored" }.map(\.mediaKey))
    }

    init(content: XPostContent, seq: Int64, savedMs: Int64, folderIDs: [String] = [], onHost: Set<String> = []) {
        self.content = content
        self.seq = seq
        self.savedMs = savedMs
        self.folderIDs = folderIDs
        self.onHost = onHost
    }

    var saved: Date { Date(timeIntervalSince1970: Double(savedMs) / 1000) }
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

    /// Who wrote it, for a line: "Sam Rivera (@samrivera)".
    var author: String { name.isEmpty ? "@\(username)" : "\(name) (@\(username))" }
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
    /// The host is connected: Build it can start.
    var ready: Bool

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

    static let none = BuildItChoices()
}

/// What Start sends (`start_build`), and what the sheet says after it.
struct BuildRequest: Equatable, Sendable {
    var source: BuildSource
    var projectID: String
    var agent: String
    var note: String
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

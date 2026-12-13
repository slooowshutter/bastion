import Foundation
import BastionKit

// Card A1802 (CONTRACTS-18.md 6.2). A post as the page draws it, in X's own
// words: "3h" or "Nov 24" beside its author, "11:02 AM · Nov 24, 2026" under
// it, counts as X writes them ("1.9K", "112K", "1.2M"), and how its photos
// sit (one, two side by side, three, four in a square). The counts are words
// only: Bastion reads X, it never likes or reposts.

/// How the media of a post sit, as X lays them out.
enum DashboardXMediaLayout: Equatable {
    case none
    /// One photo, in its own shape (within limits).
    case one
    /// Two side by side, three (one tall at the left, two at the right), four in a square: in a 16:9 box.
    case two, three, four
    /// A video or a GIF, its still and a play button.
    case video, gif

    static func of(_ media: [XPostContent.Media]) -> DashboardXMediaLayout {
        guard let first = media.first else { return .none }
        switch first.kind {
        case .video: return .video
        case .gif: return .gif
        case .photo: break
        }
        switch media.filter({ $0.kind == .photo }).count {
        case 1: return .one
        case 2: return .two
        case 3: return .three
        default: return .four
        }
    }
}

/// One count under a post: its mark, its number as X writes it, and what it counts.
struct DashboardXCount: Equatable, Identifiable {
    let glyph: String
    let value: String
    let label: String
    var id: String { label }
}

/// A post as the page shows it: every word it draws, from its JSON and what the host says of it.
struct DashboardXPostValues: Equatable {
    let name: String
    /// "@samrivera".
    let username: String
    let verified: Bool
    /// Beside the author, as X writes it: "3h", "Nov 24".
    let when: String
    /// Under the text: "11:02 AM · Nov 24, 2026"; empty when X gave no date.
    let posted: String
    /// The text as X keeps it, and as it shows: each link by X's short form of it.
    let text: String
    let shown: String
    let segments: [XPostContent.Segment]
    let media: [XPostContent.Media]
    let layout: DashboardXMediaLayout
    /// Replies, reposts, likes, bookmarks, views.
    let counts: [DashboardXCount]
    /// The quoted post, in a card inside.
    let quotedBox: [DashboardXPostValues]
    let link: URL
    let avatarURL: URL?

    var quoted: DashboardXPostValues? { quotedBox.first }

    @MainActor
    init(_ content: XPostContent, in model: DashboardModel) {
        name = PairSheetModel.shown(content.authorName).isEmpty ? "Someone on X" : PairSheetModel.shown(content.authorName)
        username = content.username.isEmpty ? "" : "@\(PairSheetModel.shown(content.username))"
        verified = content.verified
        when = content.createdAt.map { DashboardXWords.when($0, in: model) } ?? ""
        posted = content.createdAt.map { DashboardXWords.posted($0, in: model) } ?? ""
        text = content.text
        segments = content.segments
        shown = DashboardXWords.shown(content.segments)
        media = content.media
        layout = DashboardXMediaLayout.of(content.media)
        let metrics = content.metrics
        counts = [
            DashboardXCount(glyph: "bubble.left", value: DashboardXWords.count(metrics.replies), label: "replies"),
            DashboardXCount(glyph: "arrow.2.squarepath", value: DashboardXWords.count(metrics.reposts), label: "reposts"),
            DashboardXCount(glyph: "heart", value: DashboardXWords.count(metrics.likes), label: "likes"),
            DashboardXCount(glyph: "bookmark", value: DashboardXWords.count(metrics.bookmarks), label: "bookmarks"),
            DashboardXCount(glyph: "chart.bar", value: DashboardXWords.count(metrics.views), label: "views"),
        ]
        quotedBox = content.quoted.map { [DashboardXPostValues($0, in: model)] } ?? []
        link = content.link
        avatarURL = content.avatarURL
    }
}

/// The words of the posts.
@MainActor
enum DashboardXWords {
    /// Each Mac has a separate account and sync clock. The loaded page can be much smaller than the saved set.
    static func bookmarks(_ account: BNXAccount, in model: DashboardModel) -> String? {
        guard account.signedIn || account.postCount > 0 else { return nil }
        let count = account.postCount == 1 ? "1 bookmark" : "\(account.postCount) bookmarks"
        guard account.lastSyncMs > 0 else { return count }
        let age = model.ago(UInt64(account.lastSyncMs)).lowercased()
        return "\(count) · synced \(age)"
    }


    /// X's own words for when a post was posted, beside its author: "45s", "12m", "3h" within a day, "Nov 24" this
    /// year, "Nov 24, 2025" before.
    static func when(_ date: Date, in model: DashboardModel) -> String {
        let seconds = Int(model.now.timeIntervalSince(date))
        if seconds >= 0 && seconds < 60 { return "\(max(1, seconds))s" }
        if seconds >= 0 && seconds < 3600 { return "\(seconds / 60)m" }
        if seconds >= 0 && seconds < 86_400 { return "\(seconds / 3600)h" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = model.timeZone
        let style = Date.FormatStyle(locale: Locale(identifier: "en_US"), timeZone: model.timeZone).month(.abbreviated).day()
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: model.now)
        return date.formatted(sameYear ? style : style.year())
    }

    /// X's line under a post: "11:02 AM · Nov 24, 2026".
    static func posted(_ date: Date, in model: DashboardModel) -> String {
        let day = Date.FormatStyle(locale: Locale(identifier: "en_US"), timeZone: model.timeZone).month(.abbreviated).day().year()
        return "\(model.clock(of: date)) · \(date.formatted(day))"
    }

    /// A count as X writes it: "702", "1.9K", "112K", "1.2M"; a tenth is never rounded up.
    nonisolated static func count(_ n: Int) -> String {
        let n = max(0, n)
        func short(_ value: Int, _ unit: Int, _ mark: String) -> String {
            if value >= 100 * unit { return "\(value / unit)\(mark)" }
            let tenths = value / (unit / 10)
            return tenths % 10 == 0 ? "\(tenths / 10)\(mark)" : "\(tenths / 10).\(tenths % 10)\(mark)"
        }
        if n >= 1_000_000_000 { return short(n, 1_000_000_000, "B") }
        if n >= 1_000_000 { return short(n, 1_000_000, "M") }
        if n >= 1000 { return short(n, 1000, "K") }
        return "\(n)"
    }

    /// A post's text as it shows: each link by the words X shows for it.
    nonisolated static func shown(_ segments: [XPostContent.Segment]) -> String {
        segments.map { segment in
            switch segment {
            case .text(let text), .link(let text, _), .mention(let text, _), .hashtag(let text, _): text
            }
        }.joined()
    }

    /// "Saved Thursday 12 November, 1:31 PM": when the post was bookmarked.
    static func saved(_ ms: Int64, in model: DashboardModel) -> String {
        "Saved \(DashboardDates.long(ms, in: model))"
    }

    /// "0:42", "1:03:07": the length of a video.
    nonisolated static func duration(_ ms: Int) -> String {
        let seconds = max(0, ms) / 1000
        let (h, m, s) = (seconds / 3600, seconds / 60 % 60, seconds % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// The line under the filter.
    nonisolated static func line(_ line: DashboardXLine) -> String {
        switch line {
        case .syncing: syncing
        case .newPosts(let n): newPosts(n)
        case .upToDate: "Up to date"
        case .problem(let words, let n, _): n > 0 ? "\(newPosts(n)). \(words)" : words
        case .signIn: signIn
        }
    }

    nonisolated static func newPosts(_ n: Int) -> String { n == 1 ? "1 new post" : "\(n) new posts" }
    nonisolated static let syncing = "Reading your new bookmarks on X…"
    nonisolated static let signIn = "Sign in to X in Settings → Vault"
    nonisolated static let openVault = "Open the Vault"
    nonisolated static let olderPosts = "Reading older posts…"

    /// "1 post", "12 posts".
    nonisolated static func posts(_ n: Int) -> String { n == 1 ? "1 post" : "\(n) posts" }

    // MARK: Card A1804: read, and categories (CONTRACTS-18.md 11.4)

    nonisolated static let unread = "Unread"
    nonisolated static let category = "Category"
    nonisolated static let allCategories = "All categories"
    nonisolated static let noCategory = "None"
    nonisolated static let newCategory = "New category…"
    nonisolated static let newCategoryPrompt = "New category"
    nonisolated static let newCategoryHint = "Return to keep · Esc to cancel"

    /// The button of the post in front: what a click does to it.
    nonisolated static func markButton(isRead: Bool) -> String { isRead ? "Mark as unread" : "Mark as read" }

    /// The item of the menu of a row, in a menu's capitals, as Mail's.
    nonisolated static func markItem(isRead: Bool) -> String { isRead ? "Mark as Unread" : "Mark as Read" }

    /// A mark that did not take, under its post.
    nonisolated static func notMarked(_ why: String) -> String { "This post was not marked: \(PairSheetModel.shown(why))" }

    /// Why the engine refuses a category, in its words (CONTRACTS-18.md 11.3); nil when it takes it. `name` is
    /// trimmed already.
    nonisolated static func refusal(_ name: String) -> String? {
        // Control characters only (Cc): a joiner inside an emoji is a name.
        if name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) { return "A category is one line of text." }
        if name.utf8.count > Limits.xCategoryMaxBytes { return "This category is too long." }
        return nil
    }

    /// The list, empty, with Unread on, or a category chosen.
    nonisolated static let emptyUnreadTitle = "No unread posts"
    nonisolated static let emptyUnreadText = "Every post here is read. Turn off Unread to see them again."
    nonisolated static let emptyCategoryTitle = "No posts in this category"
    nonisolated static let emptyCategoryText = "File a post in a category from its Category menu, or with a right click on its row."
}

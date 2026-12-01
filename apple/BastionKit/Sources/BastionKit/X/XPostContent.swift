import Foundation

// Card A1800 (CONTRACTS-18.md 8.1). A post bookmarked on X, read from the
// JSON the host keeps as X sent it (`{"data": …, "includes": …}`, 4.2), into
// what the Mac and the iPhone draw. X renamed "tweet" to "post" in its API
// (4.3): every key is read under both names.

/// One post of X, ready to draw.
public struct XPostContent: Equatable, Sendable {
    public enum MediaKind: String, Equatable, Sendable {
        case photo, video, gif
    }

    /// A photo, a video or a GIF of the post, in the post's order.
    public struct Media: Equatable, Sendable {
        public var key: String
        public var kind: MediaKind
        /// A photo's picture.
        public var url: URL?
        /// The still picture of a video or a GIF.
        public var previewURL: URL?
        public var width: Int
        public var height: Int
        /// 0 for a photo or a GIF.
        public var durationMs: Int
        /// The `video/mp4` variant with the highest bit rate; nil for a photo.
        public var bestVideoURL: URL?
        public var altText: String

        /// The picture to show in a list: the photo, else the preview.
        public var pictureURL: URL? { kind == .photo ? url : previewURL }
    }

    /// A link of the text, by X's `entities.urls`: the shown text and where it goes.
    public struct Link: Equatable, Sendable {
        /// The place in `text`, in Unicode scalars.
        public var range: Range<Int>
        /// "github.com/acme/hooks…", as X shows it.
        public var shown: String
        public var url: URL
    }

    /// A `@name` or a `#tag` of the text.
    public struct Tag: Equatable, Sendable {
        /// The place in `text`, in Unicode scalars, the `@` or `#` included.
        public var range: Range<Int>
        /// The name or the tag, without `@` or `#`.
        public var value: String
        /// Its page on X.
        public var url: URL
    }

    /// The text cut into what is drawn plain and what is drawn as a link.
    public enum Segment: Equatable, Sendable {
        case text(String)
        case link(shown: String, url: URL)
        case mention(String, url: URL)
        case hashtag(String, url: URL)
    }

    /// The counts on the day the post was saved; never buttons.
    public struct Metrics: Equatable, Sendable {
        public var replies = 0
        public var reposts = 0
        public var likes = 0
        public var quotes = 0
        public var bookmarks = 0
        public var views = 0

        public init(replies: Int = 0, reposts: Int = 0, likes: Int = 0, quotes: Int = 0, bookmarks: Int = 0, views: Int = 0) {
            self.replies = replies
            self.reposts = reposts
            self.likes = likes
            self.quotes = quotes
            self.bookmarks = bookmarks
            self.views = views
        }
    }

    public var id: String
    public var authorName: String
    public var username: String
    /// The author's photo at 400×400 (X's `_normal` is 48×48).
    public var avatarURL: URL?
    public var verified: Bool
    public var createdAt: Date?
    /// The long text when the post has one, else the text; X's links to its
    /// own media and to the quoted post taken out, `&amp;` and its kin read.
    public var text: String
    public var links: [Link]
    public var mentions: [Tag]
    public var hashtags: [Tag]
    public var media: [Media]
    public var metrics: Metrics
    /// `https://x.com/<username>/status/<id>`.
    public var link: URL
    private var quotedBox: [XPostContent]

    /// The quoted post, with its own author and media from `includes`.
    public var quoted: XPostContent? { quotedBox.first }

    /// `text` with its links, `@names` and `#tags`, in order.
    public var segments: [Segment] {
        let scalars = Array(text.unicodeScalars)
        var marks: [(range: Range<Int>, segment: Segment)] = links.map { ($0.range, .link(shown: $0.shown, url: $0.url)) }
        marks += mentions.map { ($0.range, .mention("@" + $0.value, url: $0.url)) }
        marks += hashtags.map { ($0.range, .hashtag("#" + $0.value, url: $0.url)) }
        marks.sort { $0.range.lowerBound < $1.range.lowerBound }
        var out: [Segment] = []
        var at = 0
        func plain(_ range: Range<Int>) {
            guard !range.isEmpty else { return }
            out.append(.text(String(String.UnicodeScalarView(scalars[range]))))
        }
        for mark in marks where mark.range.lowerBound >= at && mark.range.upperBound <= scalars.count {
            plain(at..<mark.range.lowerBound)
            out.append(mark.segment)
            at = mark.range.upperBound
        }
        plain(at..<scalars.count)
        return out
    }

    /// The JSON of one post as the host keeps it. Nil when it does not parse
    /// or has no post.
    public init?(json: String) {
        guard let data = json.data(using: .utf8) else { return nil }
        self.init(data: data)
    }

    public init?(data: Data) {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let post = root["data"] as? [String: Any]
        else { return nil }
        let includes = Includes(root["includes"] as? [String: Any] ?? [:])
        self.init(post: post, includes: includes, depth: 0)
    }

    private init?(post: [String: Any], includes: Includes, depth: Int) {
        guard let id = Self.string(post["id"]), !id.isEmpty else { return nil }
        self.id = id
        let author = includes.users[Self.string(post["author_id"]) ?? ""] ?? [:]
        authorName = Self.string(author["name"]) ?? ""
        username = Self.string(author["username"]) ?? ""
        avatarURL = (Self.string(author["profile_image_url"])).flatMap { URL(string: $0.replacingOccurrences(of: "_normal.", with: "_400x400.")) }
        let verifiedType = Self.string(author["verified_type"]) ?? ""
        verified = (author["verified"] as? Bool ?? false) || ["blue", "business", "government"].contains(verifiedType)
        createdAt = Self.string(post["created_at"]).flatMap(Self.date)
        link = URL(string: "https://x.com/\(username.isEmpty ? "i" : username)/status/\(id)")!

        // The long text, with its own entities, when the post has one.
        let note = (post["note_post"] ?? post["note_tweet"]) as? [String: Any]
        let raw = Self.string(note?["text"]) ?? Self.string(post["text"]) ?? ""
        let entities = (note?["entities"] ?? post["entities"]) as? [String: Any] ?? [:]

        // Media, in the order of `attachments.media_keys`.
        let keys = ((post["attachments"] as? [String: Any])?["media_keys"] as? [Any])?.compactMap(Self.string) ?? []
        media = keys.compactMap { key in includes.media[key].map { Self.media(key: key, $0) } }

        // The quoted post.
        let references = (post["referenced_posts"] ?? post["referenced_tweets"]) as? [[String: Any]] ?? []
        let quotedID = references.first { Self.string($0["type"]) == "quoted" }.flatMap { Self.string($0["id"]) }
        if depth == 0, let quotedID, let quotedPost = includes.posts[quotedID],
            let quoted = XPostContent(post: quotedPost, includes: includes, depth: 1)
        {
            quotedBox = [quoted]
        } else {
            quotedBox = []
        }

        let counts = post["public_metrics"] as? [String: Any] ?? [:]
        metrics = Metrics(
            replies: Self.int(counts["reply_count"]) ?? 0,
            reposts: Self.int(counts["repost_count"] ?? counts["retweet_count"]) ?? 0,
            likes: Self.int(counts["like_count"]) ?? 0,
            quotes: Self.int(counts["quote_count"]) ?? 0,
            bookmarks: Self.int(counts["bookmark_count"]) ?? 0,
            views: Self.int(counts["impression_count"]) ?? 0)

        // The text: X's links to its own media and to the quoted post out.
        let scalars = Array(raw.unicodeScalars)
        func range(_ entity: [String: Any]) -> Range<Int>? {
            guard let start = Self.int(entity["start"]), let end = Self.int(entity["end"]), 0 <= start, start <= end, end <= scalars.count
            else { return nil }
            return start..<end
        }
        let urls = entities["urls"] as? [[String: Any]] ?? []
        var cut: [Range<Int>] = []
        var keptLinks: [(Range<Int>, String, URL)] = []
        for entity in urls {
            guard let place = range(entity) else { continue }
            let expanded = Self.string(entity["expanded_url"]) ?? Self.string(entity["url"]) ?? ""
            if entity["media_key"] != nil || Self.isMediaLink(expanded) || (quotedID.map { Self.isPostLink(expanded, id: $0) } ?? false) {
                cut.append(place)
            } else if let url = URL(string: expanded) {
                keptLinks.append((place, Self.string(entity["display_url"]) ?? expanded, url))
            }
        }
        cut.sort { $0.lowerBound < $1.lowerBound }
        func moved(_ place: Range<Int>) -> Range<Int>? {
            if cut.contains(where: { $0.overlaps(place) }) { return nil }
            let before = cut.filter { $0.upperBound <= place.lowerBound }.reduce(0) { $0 + $1.count }
            return (place.lowerBound - before)..<(place.upperBound - before)
        }
        var kept: [Unicode.Scalar] = []
        var at = 0
        for place in cut where place.lowerBound >= at {
            kept += scalars[at..<place.lowerBound]
            at = place.upperBound
        }
        kept += scalars[at...]
        // Trailing spaces left by a cut link at the end.
        while let last = kept.last, last.properties.isWhitespace { kept.removeLast() }
        let end = kept.count
        func fits(_ place: Range<Int>) -> Bool { place.upperBound <= end }

        links = keptLinks.compactMap { place, shown, url in moved(place).flatMap { fits($0) ? Link(range: $0, shown: shown, url: url) : nil } }
        mentions = (entities["mentions"] as? [[String: Any]] ?? []).compactMap { entity in
            guard let place = range(entity).flatMap(moved), fits(place), let name = Self.string(entity["username"]) else { return nil }
            return Tag(range: place, value: name, url: URL(string: "https://x.com/\(name)")!)
        }
        hashtags = (entities["hashtags"] as? [[String: Any]] ?? []).compactMap { entity in
            guard let place = range(entity).flatMap(moved), fits(place), let tag = Self.string(entity["tag"]) else { return nil }
            let query = tag.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? tag
            return Tag(range: place, value: tag, url: URL(string: "https://x.com/hashtag/\(query)")!)
        }
        // X escapes `&`, `<` and `>` in the text: read them, and move the
        // places after each one.
        let (plain, shift) = Self.unescaped(kept)
        text = plain
        links = links.map { var link = $0; link.range = shift($0.range); return link }
        mentions = mentions.map { var tag = $0; tag.range = shift($0.range); return tag }
        hashtags = hashtags.map { var tag = $0; tag.range = shift($0.range); return tag }
    }

    // MARK: - Reading the JSON

    /// `includes`, by ID, under both names of X.
    private struct Includes {
        var users: [String: [String: Any]] = [:]
        var media: [String: [String: Any]] = [:]
        var posts: [String: [String: Any]] = [:]

        init(_ includes: [String: Any]) {
            func byKey(_ list: Any?, _ key: String) -> [String: [String: Any]] {
                var out: [String: [String: Any]] = [:]
                for item in list as? [[String: Any]] ?? [] {
                    if let id = XPostContent.string(item[key]) { out[id] = item }
                }
                return out
            }
            users = byKey(includes["users"], "id")
            media = byKey(includes["media"], "media_key")
            posts = byKey(includes["posts"] ?? includes["tweets"], "id")
        }
    }

    private static func media(key: String, _ item: [String: Any]) -> Media {
        let type = string(item["type"]) ?? "photo"
        let kind: MediaKind = type == "video" ? .video : type == "animated_gif" ? .gif : .photo
        let variants = item["variants"] as? [[String: Any]] ?? []
        let best = variants
            .filter { string($0["content_type"]) == "video/mp4" }
            .max { (int($0["bit_rate"]) ?? 0) < (int($1["bit_rate"]) ?? 0) }
        return Media(
            key: key, kind: kind,
            url: string(item["url"]).flatMap(URL.init(string:)),
            previewURL: string(item["preview_image_url"]).flatMap(URL.init(string:)),
            width: int(item["width"]) ?? 0, height: int(item["height"]) ?? 0,
            durationMs: int(item["duration_ms"]) ?? 0,
            bestVideoURL: kind == .photo ? nil : best.flatMap { string($0["url"]) }.flatMap(URL.init(string:)),
            altText: string(item["alt_text"]) ?? "")
    }

    /// X's link to a photo or a video of a post: `…/status/<id>/photo/1`.
    private static func isMediaLink(_ url: String) -> Bool {
        url.range(of: #"^https?://(www\.|mobile\.)?(x|twitter)\.com/[^/]+/status/\d+/(photo|video)/\d+"#, options: .regularExpression) != nil
    }

    /// X's link to the post `id`.
    private static func isPostLink(_ url: String, id: String) -> Bool {
        url.range(of: #"^https?://(www\.|mobile\.)?(x|twitter)\.com/[^/]+/status/"# + id + #"([/?#].*)?$"#, options: .regularExpression) != nil
    }

    /// The text with `&amp;`, `&lt;` and `&gt;` read, and the move of a
    /// place in scalars from the escaped text to the read one.
    private static func unescaped(_ scalars: [Unicode.Scalar]) -> (String, (Range<Int>) -> Range<Int>) {
        let codes: [(String, Unicode.Scalar)] = [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">")]
        var out = String.UnicodeScalarView()
        var removedBefore: [(at: Int, count: Int)] = []
        var i = 0
        while i < scalars.count {
            if scalars[i] == "&", let match = codes.first(where: { code, _ in
                let width = code.unicodeScalars.count
                return i + width <= scalars.count && String(String.UnicodeScalarView(scalars[i..<i + width])) == code
            }) {
                out.append(match.1)
                removedBefore.append((i, match.0.unicodeScalars.count - 1))
                i += match.0.unicodeScalars.count
            } else {
                out.append(scalars[i])
                i += 1
            }
        }
        let shift: (Range<Int>) -> Range<Int> = { range in
            let lower = range.lowerBound - removedBefore.filter { $0.at < range.lowerBound }.reduce(0) { $0 + $1.count }
            let upper = range.upperBound - removedBefore.filter { $0.at < range.upperBound }.reduce(0) { $0 + $1.count }
            return lower..<max(lower, upper)
        }
        return (String(out), shift)
    }

    private static func string(_ value: Any?) -> String? {
        switch value {
        case let text as String: text
        case let number as NSNumber: number.stringValue
        default: nil
        }
    }

    private static func int(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber: number.intValue
        case let text as String: Int(text)
        default: nil
        }
    }

    private static func date(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}

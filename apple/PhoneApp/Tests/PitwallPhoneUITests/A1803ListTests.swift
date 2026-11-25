import Foundation
import SwiftUI
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Card A1803 (CONTRACTS-18.md 6.2, 7): the merged list and its filters, a
// post's row and its screen, the formats of X, and the screens drawn.

private let now = PhoneIdeasSample.now

private func a1803_ids(_ sections: [IdeasItemSection]) -> [String] {
    sections.flatMap(\.items).map { item in
        switch item {
        case .idea(let row): "idea " + row.title
        case .post(let row): "post @" + row.username
        }
    }
}

// MARK: The list

@MainActor @Test func a1803_ideasAndPostsInOneListNewestFirst() {
    let values = PhoneXSample.list()
    let feed = IdeasScreen.feed(sections: values.sections, posts: values.posts, filter: .all, folder: nil, morePosts: false)
    #expect(feed.map(\.title) == ["Today", "Yesterday", "Previous 7 days", "Earlier"])
    #expect(feed.map { $0.items.count } == [10, 5, 6, 1])
    #expect(Array(a1803_ids(feed).prefix(10)) == [
        "idea Morning brief read out at 8", "post @samrivera", "idea Weekly leagues in FitFight", "post @lenaortiz_dev",
        "idea Price per seat, not per agent", "idea League table on the gym TV", "post @yukitanaka", "idea Streak freeze, as Duolingo does",
        "idea Pair the phone in the first minute", "post @claramendes",
    ])
    #expect(a1803_ids(feed).filter { $0.hasPrefix("post") }.count == 8 && a1803_ids(feed).count == 22)
    #expect(Set(feed.map(\.id)).count == feed.count)
    #expect(values.summary == "14 ideas · 8 posts · 1 not sent yet")
}

@MainActor @Test func a1803_theFilterAndTheFolders() {
    let values = PhoneXSample.list()
    let ideas = IdeasScreen.feed(sections: values.sections, posts: values.posts, filter: .ideas, folder: nil, morePosts: false)
    #expect(a1803_ids(ideas).allSatisfy { $0.hasPrefix("idea") } && a1803_ids(ideas).count == 14)
    let posts = IdeasScreen.feed(sections: values.sections, posts: values.posts, filter: .x, folder: nil, morePosts: false)
    #expect(a1803_ids(posts) == [
        "post @samrivera", "post @lenaortiz_dev", "post @yukitanaka", "post @claramendes", "post @maralindqvist", "post @jonasweber",
        "post @yukitanaka", "post @noahbrandt",
    ])
    let design = IdeasScreen.feed(sections: values.sections, posts: values.posts, filter: .x, folder: PhoneXSample.design, morePosts: false)
    #expect(a1803_ids(design) == ["post @yukitanaka", "post @claramendes"])
    #expect(values.folders.map(\.name) == ["Agents", "Design", "Infra"] && values.folders.map(\.count) == [3, 2, 2])
    #expect(IdeasFilter.allCases.map(\.title) == ["All", "Ideas", "X"])
}

@Test func a1803_postsKeepTheHostsOrderAmongTheIdeas() {
    // The first sync stores the newest bookmark first: it has the highest
    // `seq` and the earliest `saved_ms`. The list keeps the host's order.
    func post(_ id: String, seq: Int64, savedMs: Int64) -> XPostRow {
        XPostRow(
            id: id, savedMs: savedMs, section: "Today", name: id, username: id, verified: false, date: "1h", text: "", avatar: nil, thumb: nil,
            thumbKind: nil, mediaCount: 0, quoting: nil, folders: [], folderIDs: [], link: URL(string: "https://x.com/i/status/\(seq)")!)
    }
    let posts = [post("a", seq: 3, savedMs: 1_000), post("b", seq: 2, savedMs: 1_004), post("c", seq: 1, savedMs: 1_009)]
    let ideas = [
        IdeaSection(title: "Today", rows: [
            IdeaRow(id: "new", title: "new", line: "", age: "now", pending: false, source: "Typed", createdMs: 2_000),
            IdeaRow(id: "old", title: "old", line: "", age: "1h", pending: false, source: "Typed", createdMs: 500),
        ])
    ]
    let feed = IdeasScreen.feed(sections: ideas, posts: posts, filter: .all, folder: nil, morePosts: false)
    #expect(a1803_ids(feed) == ["idea new", "post @a", "post @b", "post @c", "idea old"])

    // While the host holds older posts, an idea older than the last post listed waits for them.
    let waiting = IdeasScreen.feed(sections: ideas, posts: posts, filter: .all, folder: nil, morePosts: true)
    #expect(a1803_ids(waiting) == ["idea new", "post @a", "post @b", "post @c"])
    let ideasOnly = IdeasScreen.feed(sections: ideas, posts: posts, filter: .ideas, folder: nil, morePosts: true)
    #expect(a1803_ids(ideasOnly) == ["idea new", "idea old"])
}

// MARK: A post's row

@MainActor @Test func a1803_aPostsRowAsXDrawsIt() throws {
    let rows = PhoneXSample.list().posts
    let lena = try #require(rows.first { $0.username == "lenaortiz_dev" })
    #expect(lena.name == "Lena Ortiz" && lena.verified && lena.date == "5h" && lena.section == "Today")
    #expect(lena.text == "We stopped merging what one agent wrote alone.\nA second agent, with no memory of the first, reads the diff and says what it would reject. It caught 9 of our last 30 bad merges.", "X's link to its video is out")
    #expect(lena.thumbKind == .video && lena.mediaCount == 1 && lena.thumb?.id == XPictureID.preview("13_2124118290011223344"))
    #expect(lena.avatar?.id == "avatar|https://pbs.twimg.com/profile_images/77889900/lenaortiz_dev_400x400.jpg")
    #expect(lena.folders == ["Agents"] && lena.link.absoluteString == "https://x.com/lenaortiz_dev/status/2124118306529101824")
    #expect(XPostRowView.spoken(lena).hasPrefix("Post on X by Lena Ortiz, verified, @lenaortiz_dev, 5h, We stopped merging"))
    #expect(XPostRowView.spoken(lena).hasSuffix("video, in Agents"))

    let mara = try #require(rows.first { $0.username == "maralindqvist" })
    #expect(mara.text.hasPrefix("We cut our Postgres bill by 58% in a week.") && mara.text.contains("We had been told to shard."), "the long text")
    #expect(mara.quoting == "Quoting @noahbrandt" && mara.thumb?.id == XPictureID.media("3_2123699990000000042"), "the quoted photo at the right")
    #expect(mara.date == "2d" || mara.date == "19 Nov")
    let clara = try #require(rows.first { $0.username == "claramendes" })
    #expect(clara.mediaCount == 4 && clara.thumbKind == .photo && !clara.verified && clara.folders == ["Design"])
    let jonas = try #require(rows.first { $0.username == "jonasweber" })
    #expect(jonas.text.hasSuffix("its errors.\n\ngithub.com/jonasweber/openapi…"), "a link as X shows it")
    let gif = try #require(rows.first { $0.thumbKind == .gif })
    #expect(gif.folders.isEmpty && gif.text == "When the gate goes green on the first try")
    #expect(XPostRowView.spoken(gif).contains("GIF"))
    // Build it from a row: its author and its first line.
    #expect(IdeasScreen.source(lena) == .post(
        id: lena.id, name: "Lena Ortiz", username: "lenaortiz_dev", verified: true, line: "We stopped merging what one agent wrote alone.",
        avatar: lena.avatar))
}

// MARK: A post's screen

@MainActor @Test func a1803_theValuesOfAPostsScreen() throws {
    let mara = try #require(PhoneXSample.values(ofPost: PhoneXSample.quotePostID))
    let post = mara.post
    #expect(post.authorName == "Mara Lindqvist" && post.username == "maralindqvist" && post.verified)
    #expect(post.text.hasSuffix("Thanks @noahbrandt for the push. #postgres #supabase"), "the link to the quoted post is out")
    let links = post.segments.compactMap { segment -> String? in
        switch segment {
        case .text: nil
        case .link(let shown, let url): "link \(shown) \(url.absoluteString)"
        case .mention(let name, let url): "mention \(name) \(url.absoluteString)"
        case .hashtag(let tag, let url): "tag \(tag) \(url.absoluteString)"
        }
    }
    #expect(links == [
        "link github.com/maralindqvist/pg-… https://github.com/maralindqvist/pg-bill", "mention @noahbrandt https://x.com/noahbrandt",
        "tag #postgres https://x.com/hashtag/postgres", "tag #supabase https://x.com/hashtag/supabase",
    ])
    let text = XPostText.attributed(post.segments)
    #expect(String(text.characters) == post.shown)
    #expect(post.shown.contains("The queries and the numbers: github.com/maralindqvist/pg-…") && !post.shown.contains("t.co"))
    #expect(text.runs.compactMap(\.link).count == 4)

    let quoted = try #require(post.quoted)
    #expect(quoted.username == "noahbrandt" && quoted.text == "Our Postgres CPU after one index. Same traffic, same instance.")
    #expect(mara.quotedMedia.map(\.id) == [XPictureID.media("3_2123699990000000042")] && mara.quotedMedia.first?.picture != nil)
    #expect(mara.quotedDate == "19 Nov" || mara.quotedDate == "18 Nov")
    #expect(mara.media.isEmpty && mara.photos.isEmpty)
    #expect(mara.posted.range(of: #"^\d\d:\d\d · 1[89] Nov 2026$"#, options: .regularExpression) != nil)
    #expect(mara.saved == "Saved Friday 20 November at 18:40")
    #expect(mara.folders == ["Infra"] && mara.ready)

    let counts = XPostScreen.counts(post.metrics)
    #expect(counts.map { "\($0.value) \($0.label)" } == ["96 Replies", "540 Reposts", "88 Quotes", "4.7K Likes", "3.9K Bookmarks"])
    #expect(XPostScreen.counts(XPostContent.Metrics(replies: 1, likes: 0, bookmarks: 1)).map(\.label) == ["Reply", "Bookmark"])

    let clara = try #require(PhoneXSample.values(ofPost: PhoneXSample.photosPostID))
    #expect(clara.media.count == 4 && clara.photos.map(\.place) == [0, 1, 2, 3])
    #expect(clara.media.allSatisfy { $0.picture != nil })
    let video = try #require(PhoneXSample.values(ofPost: PhoneXSample.videoPostID))
    #expect(video.photos.isEmpty && video.post.media.first?.kind == .video && video.post.media.first?.durationMs == 42_033)
    #expect(video.post.media.first?.bestVideoURL?.absoluteString == "https://video.twimg.com/amplify_video/13_2124118290011223344/vid/avc1/1920x1080/high.mp4")
    #expect(video.media.first?.id == XPictureID.preview("13_2124118290011223344"))
}

@Test func a1803_theFormatsOfX() {
    #expect(XFormat.count(0) == "0" && XFormat.count(734) == "734" && XFormat.count(1_000) == "1K" && XFormat.count(1_900) == "1.9K")
    #expect(XFormat.count(12_345) == "12K" && XFormat.count(112_000) == "112K" && XFormat.count(999_999) == "999K")
    #expect(XFormat.count(1_200_000) == "1.2M" && XFormat.count(14_000_000) == "14M")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
    let today = calendar.date(from: DateComponents(year: 2026, month: 11, day: 21, hour: 16, minute: 40))!
    #expect(XFormat.date(today.addingTimeInterval(-30), now: today, calendar: calendar) == "now")
    #expect(XFormat.date(today.addingTimeInterval(-12 * 60), now: today, calendar: calendar) == "12m")
    #expect(XFormat.date(today.addingTimeInterval(-3 * 3_600), now: today, calendar: calendar) == "3h")
    #expect(XFormat.date(today.addingTimeInterval(-9 * 86_400), now: today, calendar: calendar) == "12 Nov")
    #expect(XFormat.date(today.addingTimeInterval(-400 * 86_400), now: today, calendar: calendar) == "17 Oct 2025")
    #expect(XFormat.date(nil, now: today) == "")
    #expect(XFormat.posted(today, calendar: calendar) == "16:40 · 21 Nov 2026")
    #expect(XFormat.duration(ms: 42_033) == "0:42" && XFormat.duration(ms: 725_000) == "12:05" && XFormat.duration(ms: 3_729_000) == "1:02:09")
}

@Test func a1803_theSamplesReadAsPosts() {
    #expect(PhoneXSample.listed().count == 8 && PhoneXSample.posts.count == 8)
    #expect(PhoneXSample.listed().allSatisfy { XPostContent(json: $0.json)?.id == $0.postID })
    #expect(PhoneXSample.posts.allSatisfy { $0.onHost.count == $0.content.media.count })
    // The fixture host dates them from its own now, as its ideas.
    let later = now.addingTimeInterval(4 * 86_400)
    let shifted = PhoneXSample.listed(now: later).compactMap(PhoneXPost.init)
    #expect(zip(shifted, PhoneXSample.posts).allSatisfy { $0.savedMs - $1.savedMs == 4 * 86_400_000 })
    #expect(zip(shifted, PhoneXSample.posts).allSatisfy { $0.content.createdAt == $1.content.createdAt?.addingTimeInterval(4 * 86_400) })
    #expect(PhoneXSample.asks(now: later).first?.createdMs == PhoneXSample.asks().first.map { $0.createdMs + 4 * 86_400_000 })
    for post in PhoneXSample.posts {
        #expect(XSampleImages.avatar(post.content.username) != nil, "the photo of @\(post.content.username)")
        for medium in post.content.media + (post.content.quoted?.media ?? []) {
            #expect(PhoneXSample.jpeg(of: medium.key, preview: medium.kind != .photo) != nil, "the picture of \(medium.key)")
        }
    }
}

// MARK: The screens

#if os(macOS)
@MainActor @Test func a1803_theScreensDraw() throws {
    let video = try #require(PhoneXSample.values(ofPost: PhoneXSample.videoPostID))
    let screens: [(String, AnyView)] = [
        ("the mixed list", AnyView(IdeasScreen(values: PhoneXSample.list()).phoneTabBar(.ideas))),
        ("a folder of posts", AnyView(IdeasScreen(values: PhoneXSample.list(filter: .x, folder: PhoneXSample.design)).phoneTabBar(.ideas))),
        ("asks", AnyView(IdeasScreen(values: PhoneXSample.asksPage).phoneTabBar(.ideas))),
        ("photos", AnyView(XPostScreen(values: try #require(PhoneXSample.values(ofPost: PhoneXSample.photosPostID)), build: PhoneXSample.build))),
        ("a video", AnyView(XPostScreen(values: video, build: PhoneXSample.build))),
        ("a quote", AnyView(XPostScreen(values: try #require(PhoneXSample.values(ofPost: PhoneXSample.quotePostID)), build: PhoneXSample.build))),
        ("Build it", AnyView(BuildItSheet(source: IdeasScreen.source(PhoneXSample.list().posts[1]), choices: PhoneXSample.build, start: { _, _ in }))),
        ("Build it on an idea", AnyView(BuildItSheet(source: .idea(id: "i", title: "Weekly leagues in FitFight"), choices: .none, start: { _, _ in }))),
    ]
    for (name, screen) in screens {
        let png = try PhoneSnapshot.png(drawing: screen, dynamicTypeSize: .large)
        #expect(png.count > 50_000, "\(name) draws")
        _ = try PhoneSnapshot.png(drawing: screen, dynamicTypeSize: .accessibility1)
    }
}
#endif

import Foundation
import Testing

@testable import BastionKit

// Card A1800 (CONTRACTS-18.md 8.1). The reader of a post of X, from the JSON
// the host keeps, under both names of X's keys.

private func a1800_post(_ json: String) throws -> XPostContent {
    try #require(XPostContent(json: json))
}

/// The part of `text` at `range`, in Unicode scalars.
private func a1800_at(_ text: String, _ range: Range<Int>) -> String {
    String(String.UnicodeScalarView(Array(text.unicodeScalars)[range]))
}

@Test func a1800_aPostOfTextGivesItsAuthorDateCountsAndLink() throws {
    let post = try a1800_post(XFixtures.text)
    #expect(post.id == "2124171199002345472")
    #expect(post.authorName == "Sam Rivera" && post.username == "samrivera")
    #expect(post.avatarURL?.absoluteString == "https://pbs.twimg.com/profile_images/1790011122334455667/aB3dEfGh_400x400.jpg")
    #expect(post.verified)
    #expect(post.createdAt == ISO8601DateFormatter().date(from: "2026-11-24T09:12:44Z"))
    #expect(post.text.hasPrefix("Claude Code hooks can stop a git push") && post.text.hasSuffix("force-pushed since."))
    #expect(post.media.isEmpty && post.links.isEmpty && post.quoted == nil)
    #expect(post.metrics == .init(replies: 41, reposts: 186, likes: 1900, quotes: 12, bookmarks: 734, views: 112_000))
    #expect(post.link.absoluteString == "https://x.com/samrivera/status/2124171199002345472")
    #expect(post.segments == [.text(post.text)])
}

@Test func a1800_aPhotoComesWithItsSizeAndWordsAndItsLinkLeavesTheText() throws {
    let post = try a1800_post(XFixtures.onePhoto)
    #expect(post.text == "Design tokens straight from Figma variables into Tailwind 4, with one script and no plugin.")
    #expect(!post.verified, "verified_type none")
    #expect(post.avatarURL?.absoluteString.hasSuffix("Yk9zQwer_400x400.png") == true)
    let photo = try #require(post.media.first)
    #expect(post.media.count == 1)
    #expect(photo.key == "3_2124160430001112223" && photo.kind == .photo)
    #expect(photo.url?.absoluteString == "https://pbs.twimg.com/media/GdTk1aXbYAA9zQe.jpg" && photo.pictureURL == photo.url)
    #expect(photo.width == 1600 && photo.height == 1000)
    #expect(photo.altText == "A Figma variables panel beside a tailwind.config file")
    #expect(photo.bestVideoURL == nil && photo.durationMs == 0)
}

@Test func a1800_fourPhotosKeepTheirOrderAndALinkToAPhotoLeavesTheText() throws {
    let post = try a1800_post(XFixtures.fourPhotos)
    #expect(post.media.map(\.key) == ["3_2124118300000000001", "3_2124118300000000002", "3_2124118300000000003", "3_2124118300000000004"])
    #expect(post.media.allSatisfy { $0.kind == .photo && $0.width == 1170 && $0.height == 2532 })
    // No `media_key` on the link: its address (…/photo/1) says it is X's.
    #expect(post.text == "Four screens of the new onboarding: one question, then the app.")
    #expect(post.links.isEmpty)
    #expect(post.verified, "verified_type business")
}

@Test func a1800_aVideoGivesTheMp4OfTheHighestBitRateItsPreviewAndLength() throws {
    let post = try a1800_post(XFixtures.video)
    let video = try #require(post.media.first)
    #expect(video.kind == .video && video.durationMs == 42_033 && video.width == 1920)
    #expect(video.bestVideoURL?.absoluteString == "https://video.twimg.com/amplify_video/2124099887766554433/vid/avc1/1920x1080/HiGh3.mp4")
    #expect(video.previewURL?.absoluteString == "https://pbs.twimg.com/amplify_video_thumb/2124099887766554433/img/Pv9xYz12AbCd.jpg")
    #expect(video.pictureURL == video.previewURL && video.url == nil)
    #expect(post.text.hasSuffix("the first one fixes it."))
    #expect(post.metrics.views == 640_000)
}

@Test func a1800_aGifIsAVideoOfOneVariant() throws {
    let post = try a1800_post(XFixtures.gif)
    let gif = try #require(post.media.first)
    #expect(gif.kind == .gif)
    #expect(gif.bestVideoURL?.absoluteString == "https://video.twimg.com/tweet_video/GdGifThumb01.mp4")
    #expect(gif.previewURL?.absoluteString == "https://pbs.twimg.com/tweet_video_thumb/GdGifThumb01.jpg")
    #expect(post.text == "When the gate goes green on the first try")
}

@Test func a1800_aLongPostGivesItsWholeTextWithItsLinksNamesAndTags() throws {
    let post = try a1800_post(XFixtures.longPost)
    // The long text, not the 270 characters of `text`; `&amp;` read; the photo's link out.
    #expect(post.text.hasPrefix("How we run eight coding agents at once without them stepping on each other & without a merge queue:"))
    #expect(post.text.contains("3. A second agent, with no memory of the first, reviews each diff."))
    #expect(post.text.hasSuffix("#agents #devtools"))
    #expect(!post.text.contains("&amp;") && !post.text.contains("LoNgMeDiA1"))
    #expect(post.media.map(\.key) == ["3_2124050000000000009"])

    let link = try #require(post.links.first)
    #expect(post.links.count == 1)
    #expect(link.shown == "github.com/omarbuilds/agen…")
    #expect(link.url.absoluteString == "https://github.com/omarbuilds/agent-trains")
    #expect(a1800_at(post.text, link.range) == "https://t.co/Gh1tHuBl1nk")

    let mention = try #require(post.mentions.first)
    #expect(mention.value == "samrivera" && a1800_at(post.text, mention.range) == "@samrivera")
    #expect(mention.url.absoluteString == "https://x.com/samrivera")
    #expect(post.hashtags.map(\.value) == ["agents", "devtools"])
    #expect(post.hashtags.map { a1800_at(post.text, $0.range) } == ["#agents", "#devtools"])
    #expect(post.hashtags.first?.url.absoluteString == "https://x.com/hashtag/agents")

    let segments = post.segments
    #expect(segments.contains(.link(shown: "github.com/omarbuilds/agen…", url: link.url)))
    #expect(segments.contains(.mention("@samrivera", url: mention.url)))
    #expect(segments.last == .hashtag("#devtools", url: URL(string: "https://x.com/hashtag/devtools")!))
    // Drawn whole, the segments give back the text, the links by their shown text.
    let drawn = segments.map { segment -> String in
        switch segment {
        case .text(let text): text
        case .link: "https://t.co/Gh1tHuBl1nk"
        case .mention(let name, _), .hashtag(let name, _): name
        }
    }.joined()
    #expect(drawn == post.text)
}

@Test func a1800_aQuotedPostInTheOlderNamesComesWithItsAuthorTextAndPhoto() throws {
    let post = try a1800_post(XFixtures.quotePostOldNames)
    #expect(post.text == "This is the exact flow we copied for FitFight. Day-7 retention went up 13 points.", "the link to the quoted post is out")
    #expect(post.metrics.reposts == 22, "retweet_count")
    let quoted = try #require(post.quoted)
    #expect(quoted.username == "lenaortiz_dev" && quoted.authorName == "Lena Ortiz" && quoted.verified)
    #expect(quoted.text == "We cut our onboarding from 6 screens to 2: one question, then the app.")
    #expect(quoted.media.map(\.key) == ["3_2124118300000000001"])
    #expect(quoted.link.absoluteString == "https://x.com/lenaortiz_dev/status/2124118306529101824")
    #expect(quoted.quoted == nil)
}

@Test func a1800_everyFixtureReadsAndTheListIsNewestFirst() throws {
    let posts = try XFixtures.all.map(a1800_post)
    #expect(posts.count == 7)
    let dates = posts.compactMap(\.createdAt)
    #expect(dates.count == 7 && dates == dates.sorted(by: >))
}

@Test func a1800_escapesMoveThePlacesAfterThem() throws {
    let json = ##"""
        {"data":{"id":"1","author_id":"9","text":"a &lt;b&gt; &amp; @cat","entities":{"mentions":[{"start":18,"end":22,"username":"cat"}]}},
         "includes":{"users":[{"id":"9","name":"N","username":"n"}]}}
        """##
    let post = try a1800_post(json)
    #expect(post.text == "a <b> & @cat")
    let mention = try #require(post.mentions.first)
    #expect(a1800_at(post.text, mention.range) == "@cat")
}

@Test func a1800_whatIsNotAPostReadsAsNil() {
    #expect(XPostContent(json: "not json") == nil)
    #expect(XPostContent(json: #"{"includes":{}}"#) == nil)
    #expect(XPostContent(json: #"{"data":{"text":"no id"}}"#) == nil)
    // A post with no author in `includes` still reads, with an address X understands.
    let alone = XPostContent(json: #"{"data":{"id":"42","text":"hi"}}"#)
    #expect(alone?.username == "" && alone?.link.absoluteString == "https://x.com/i/status/42")
}

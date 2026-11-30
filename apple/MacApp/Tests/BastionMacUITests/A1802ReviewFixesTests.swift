import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A1802's review fixes: a list read again after a sync keeps
// the older pages and the post in front; the ideas alone never wait for
// posts; one Build it per sheet; picture memory bounded, rows holding only
// their small drawing; the page cursor is the last post X gave; X's
// addresses with no user, password or port; one read of a video at a time,
// and its folder emptied.

/// A post that does not read as a post, at `seq`.
private func a1802Unreadable(_ id: String, seq: Int64, savedMinutesAgo: Int64) -> BNXPost {
    var post = BNXPost()
    post.postID = id
    post.json = "{\"data\": {}}"
    post.seq = seq
    post.savedMs = a1802NowMs - savedMinutesAgo * 60_000
    return post
}

// MARK: - 1. A sync's new posts keep the older pages

@MainActor @Test func a1802_aSyncWithNewPostsKeepsTheOlderPagesAndThePostInFront() throws {
    let hosts = A1802Hosts()
    hosts.chips = [hosts.chips[0]]
    let model = a1802Model(hosts)
    let page = DashboardIdeas.of(model)
    let x = DashboardX.of(model)
    x.refresh()
    try hosts.answerLast("home", a1802Page([a1802Post(XFixtures.text, savedMinutesAgo: 10, seq: 10), a1802Post(XFixtures.onePhoto, savedMinutesAgo: 20, seq: 9)], more: true), isListXPosts)
    // Signed in: it syncs. Meanwhile the end of the list comes in sight: the second page.
    x.readOlder()
    try hosts.answerLast(
        "home", a1802Page([a1802Post(XFixtures.video, savedMinutesAgo: 30, seq: 8), a1802Post(XFixtures.longPost, savedMinutesAgo: 40, seq: 7)], more: true), isListXPosts)
    #expect(x.rows.map(\.post.seq) == [10, 9, 8, 7])
    // The owner picks a post deep in the list; a third page is asked.
    let deep = DashboardRowKey(hostID: "home", id: "2124050001112223334")
    page.pickPost(deep)
    x.readOlder()
    let third = try #require(hosts.sent.lastIndex { isListXPosts($0.command) })
    // The sync brings a post: the list is read again from the top, and the third page's answer no longer counts.
    try hosts.answerLast("home", a1802Synced(1), isSyncX)
    try hosts.answerLast(
        "home", a1802Page([a1802Post(XFixtures.gif, savedMinutesAgo: 1, seq: 11), a1802Post(XFixtures.text, savedMinutesAgo: 10, seq: 10)], more: true),
        isListXPosts)
    hosts.sent[third].done(a1802Page([a1802Post(XFixtures.fourPhotos, savedMinutesAgo: 50, seq: 6)], more: false))
    // The new page on top, the pages read before under it; the post in front stays in front.
    #expect(x.rows.map(\.post.seq) == [11, 10, 9, 8, 7])
    #expect(x.hosts["home"]?.more == true && x.hosts["home"]?.cursor == 7 && x.hosts["home"]?.readingOlder == false)
    #expect(page.frontItem?.id == .post(deep))
    // The next page starts where the pages read before ended.
    x.readOlder()
    #expect(hosts.lists.last?.value.beforeSeq == 7)

    // A new page that holds every post: nothing is kept under it.
    x.refresh(again: true)
    try hosts.answerLast("home", a1802Page([a1802Post(XFixtures.gif, savedMinutesAgo: 1, seq: 11)], more: false, account: a1802Account(signedIn: false)), isListXPosts)
    #expect(x.rows.map(\.post.seq) == [11] && x.hosts["home"]?.more == false)
    // Another folder: its list takes the place of the one before, whole.
    page.show(folder: "f-1")
    try hosts.answerLast("home", a1802Page([a1802Post(XFixtures.text, savedMinutesAgo: 10, seq: 10)], more: true, account: a1802Account(signedIn: false)), isListXPosts)
    #expect(x.rows.map(\.post.seq) == [10] && x.hosts["home"]?.folderID == "f-1")
}

// MARK: - 2. The ideas alone never wait for posts

@MainActor @Test func a1802_theIdeasAloneNeverWaitForPostsNotReadYet() throws {
    let hosts = A1802Hosts()
    let (page, x) = try a1802Read(
        hosts, posts: [a1802Post(XFixtures.text, savedMinutesAgo: 10, seq: 9)],
        ideas: [a1802Idea("i-new", "New", minutesAgo: 5), a1802Idea("i-old", "Old", minutesAgo: 300)], more: true)
    // Everything: the old idea waits under the posts not read yet.
    #expect(page.showsPosts && page.items.map(\.id.key.id) == ["i-new", "2124171199002345472"])
    // The ideas alone: every idea, and no reader of older posts; a search reads no posts.
    page.show(kind: .ideas)
    #expect(!page.showsPosts && page.items.map(\.id.key.id) == ["i-new", "i-old"])
    page.search("old")
    #expect(!x.readsAll && page.items.map(\.id.key.id) == ["i-old"])
    #expect(!hosts.lists.contains { $0.value.beforeSeq != 0 }, "no older page asked")
    // Posts again, with the words: every older post is read.
    page.show(kind: .all)
    #expect(x.readsAll && hosts.lists.last?.value.beforeSeq == 9)
}

// MARK: - 3. One Build it per sheet

@MainActor @Test func a1802_aSheetStartsOneBuildWhateverTheNumberOfPresses() throws {
    let hosts = A1802Hosts()
    var work = WorkState()
    var project = BNProject()
    project.projectID = "p-ide"
    project.name = "ide"
    work.projects = [project]
    hosts.works["home"] = work
    let (_, x) = try a1802Read(hosts, posts: [a1802Post(XFixtures.text, savedMinutesAgo: 5, seq: 1)])
    let asks = DashboardAsks.of(try #require(hosts.model))
    asks.defaults = MemoryDefaults()
    let row = try #require(x.rows.first)
    // The sheet's ask ID is made once, when it opens.
    let draft = asks.draft(for: .post(row))
    #expect(BastionID.isValid(draft.askID) && asks.draft(for: .post(row)).askID != draft.askID)
    // Start pressed three times (a held ⌘↩): one start_build while the first is on its way.
    hosts.sent = []
    asks.start(draft)
    asks.start(draft)
    asks.start(draft)
    let starts = hosts.commands { if case .startBuild(let start) = $0 { start.askID } else { nil } }
    #expect(starts.map(\.value) == [draft.askID])
    // Once answered, the same sheet sent again is the same ask: the host gives the stored one back.
    var ask = BNAsk()
    ask.askID = draft.askID
    ask.state = "starting"
    try hosts.answerLast("home", .success(.ask(ask)), { if case .startBuild = $0 { true } else { false } })
    asks.start(draft)
    #expect(hosts.commands { if case .startBuild(let start) = $0 { start.askID } else { nil } }.map(\.value) == [draft.askID, draft.askID])
}

// MARK: - 4. Picture memory

@MainActor @Test func a1802_picturesUsedLastAreKeptUpToACapAndRowsHoldOnlyTheirSmallDrawing() async throws {
    // The pictures used last: the oldest go past the cap; the one used now always stays; a use makes it the newest.
    var recent = DashboardXRecent(cap: 100)
    let key = { (id: String) in DashboardXPictureKey(hostID: "home", id: id) }
    #expect(recent.use(key("a"), cost: 40).isEmpty && recent.use(key("b"), cost: 40).isEmpty)
    recent.touch(key("a"))
    #expect(recent.use(key("c"), cost: 40) == [key("b")])
    #expect(recent.order == [key("a"), key("c")] && recent.bytes == 80)
    #expect(recent.use(key("big"), cost: 500) == [key("a"), key("c")] && recent.holds(key("big")), "too big alone: kept while it is used")
    #expect(DashboardXMedia.cap == 64 << 20)

    // A picture read: drawn small off the main thread for its row; its bytes kept; drawn large only for the front.
    let hosts = A1802Hosts()
    let (_, x) = try a1802Read(hosts, posts: [a1802Post(XFixtures.onePhoto, savedMinutesAgo: 1, seq: 2), a1802Post(XFixtures.longPost, savedMinutesAgo: 2, seq: 1)])
    let media = DashboardXMedia.of(try #require(hosts.model))
    let jpeg = try a1802JPEG(width: 1600, height: 1000)
    let rows = x.rows
    let photos = rows.compactMap { row in row.content.media.first.map { (row, $0) } }
    #expect(photos.count == 2)
    for (row, medium) in photos {
        media.want(medium, of: row)
        try hosts.answerLast("home", a1802Chunk(medium.key, jpeg), isReadXMedia)
    }
    try await a35Until("drawn small") { !media.isBusy }
    let keys = photos.map { DashboardXMedia.key($0.1, of: $0.0) }
    for key in keys {
        let small = try #require(media.picture(key))
        #expect(max(small.image.width, small.image.height) <= DashboardXPicture.small && small.pixels == CGSize(width: 1600, height: 1000))
    }
    #expect(media.large.isEmpty && keys.allSatisfy { media.originals[$0] == jpeg })

    // A cap that holds one picture's bytes and its large drawing: the first one's go when the second is drawn large.
    media.recent = DashboardXRecent(cap: jpeg.count + 1600 * 1000 * 4 + 1)
    media.wantLarge(photos[0].1, of: photos[0].0)
    try await a35Until("drawn large") { media.large[keys[0]] != nil }
    #expect(media.large[keys[0]].map { max($0.image.width, $0.image.height) } == 1600)
    media.wantLarge(photos[1].1, of: photos[1].0)
    try await a35Until("the second drawn large") { media.large[keys[1]] != nil && !media.isBusy }
    #expect(media.large[keys[0]] == nil && media.originals[keys[0]] == nil, "the one used longest ago is gone")
    #expect(media.picture(keys[0]) != nil, "its row keeps its small drawing")
    #expect(media.recent.bytes <= media.recent.cap)
    // Back in front: its bytes are read again from the host, and it is drawn large again.
    let reads = hosts.commands { if case .readXMedia(let read) = $0 { read.mediaKey } else { nil } }.count
    media.wantLarge(photos[0].1, of: photos[0].0)
    try hosts.answerLast("home", a1802Chunk(photos[0].1.key, jpeg), isReadXMedia)
    #expect(hosts.commands { if case .readXMedia(let read) = $0 { read.mediaKey } else { nil } }.count == reads + 1)
    try await a35Until("drawn large again") { media.large[keys[0]] != nil }
}

/// A JPEG of one color, `width` by `height` pixels.
private func a1802JPEG(width: Int, height: Int) throws -> Data {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.7, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
}

/// The whole of a medium in one chunk.
private func a1802Chunk(_ key: String, _ data: Data) -> DashboardCommands.Answer {
    var chunk = BNXMediaChunk()
    chunk.mediaKey = key
    chunk.totalBytes = UInt64(data.count)
    chunk.data = data
    return .success(.xMediaChunk(chunk))
}

// MARK: - 5. The page cursor

@MainActor @Test func a1802_thePageCursorIsTheLastPostXGaveReadOrNot() throws {
    let hosts = A1802Hosts()
    hosts.chips = [hosts.chips[0]]
    let model = a1802Model(hosts)
    let x = DashboardX.of(model)
    x.readsAll = true
    x.refresh()
    // The last post of the first page does not read: the next page starts under it, not under the last one read.
    try hosts.answerLast(
        "home", a1802Page([a1802Post(XFixtures.text, savedMinutesAgo: 1, seq: 10), a1802Unreadable("9", seq: 9, savedMinutesAgo: 2)], more: true, account: a1802Account(signedIn: false)),
        isListXPosts)
    #expect(x.rows.map(\.post.seq) == [10] && x.hosts["home"]?.cursor == 9)
    #expect(hosts.lists.last?.value.beforeSeq == 9, "a search reads every older page")
    // A page of posts that do not read: the next one starts under it, never the same page again.
    try hosts.answerLast("home", a1802Page([a1802Unreadable("8", seq: 8, savedMinutesAgo: 3), a1802Unreadable("7", seq: 7, savedMinutesAgo: 4)], more: true), isListXPosts)
    #expect(hosts.lists.last?.value.beforeSeq == 7)
    // An empty page that says more: no page after it.
    try hosts.answerLast("home", a1802Page([], more: true), isListXPosts)
    #expect(x.hosts["home"]?.more == false && hosts.lists.count == 3)
}

// MARK: - 7. Videos

@MainActor @Test func a1802_aVideoIsReadOnceAtATimeAndItsFolderIsEmptied() throws {
    // The folder of the videos read from a host is emptied.
    let folder = DashboardXMedia.videoFolder
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let stale = folder.appendingPathComponent("stale-a1802.mp4")
    #expect(FileManager.default.createFile(atPath: stale.path, contents: Data([1, 2, 3])))
    DashboardXMedia.clearVideoFolder()
    #expect(!FileManager.default.fileExists(atPath: stale.path))

    let hosts = A1802Hosts()
    let post = a1802Post(XFixtures.video, savedMinutesAgo: 1, seq: 1)
    let (_, x) = try a1802Read(hosts, posts: [post])
    let model = try #require(hosts.model)
    let media = DashboardXMedia.of(model)
    let row = try #require(x.rows.first)
    let medium = try #require(row.content.media.first)
    // Asked twice: one read.
    media.readVideo(medium, of: row)
    media.readVideo(medium, of: row)
    let reads = { hosts.commands { if case .readXMedia(let read) = $0, !read.preview { read.offset } else { nil } } }
    #expect(reads().count == 1 && media.videos[DashboardXMedia.key(medium, of: row)] == .reading(0))
    // Another window's page asks for the same video while it is read: it waits for that one.
    let other = A1802Hosts()
    let (_, otherX) = try a1802Read(other, posts: [post])
    let otherMedia = DashboardXMedia.of(try #require(other.model))
    let otherRow = try #require(otherX.rows.first)
    otherMedia.readVideo(medium, of: otherRow)
    #expect(other.commands { if case .readXMedia = $0 { true } else { nil } }.isEmpty)
    #expect(otherMedia.videos[DashboardXMedia.key(medium, of: otherRow)] == .failed("This video is being read for another window. Try again in a moment."))
    // Read whole: ready; the other window's page plays the same file.
    try hosts.answerLast("home", a1802Chunk(medium.key, Data(repeating: 7, count: 64)), isReadXMedia)
    guard case .ready(let file)? = media.videos[DashboardXMedia.key(medium, of: row)] else {
        Issue.record("not ready: \(String(describing: media.videos[DashboardXMedia.key(medium, of: row)]))")
        return
    }
    #expect(try Data(contentsOf: file).count == 64)
    otherMedia.forgetFailed()
    otherMedia.readVideo(medium, of: otherRow)
    #expect(otherMedia.videos[DashboardXMedia.key(medium, of: otherRow)] == .ready(file))
    try? FileManager.default.removeItem(at: file)
}

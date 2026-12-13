import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A1802 (CONTRACTS-18.md 6.2): the Ideas page lists the ideas
// and the posts bookmarked on X together. Two hosts in memory that the test
// answers by hand, one command at a time: the merged order, each filter and
// the folder menu, the search of posts, the values of a post from the JSON
// of `XFixtures` in both key names of X, the sync line in each case, the
// commands a visit sends (list, sync, list again), older posts read a page
// at a time, and the pictures read from the host, else from X. One test
// goes through a real `Connection` to a scripted host.

/// The fixture's moment: 2:23 PM, 12 November 2026, UTC.
let a1802Now = Date(timeIntervalSince1970: 1_794_493_380)
let a1802NowMs: Int64 = 1_794_493_380_000

/// Two hosts in memory: each command waits in `sent` until the test answers it.
@MainActor
final class A1802Hosts {
    struct Sent {
        let hostID: String
        let command: BNCommand.OneOf_Body
        let done: @MainActor (DashboardCommands.Answer) -> Void
    }

    var sent: [Sent] = []
    var chips = [
        HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#4ade80"),
        HostChip(id: "work", name: "Work Mac", shortName: "Work", colorHex: "#60a5fa"),
    ]
    var ready: Set<String> = ["home", "work"]
    var works: [String: WorkState] = [:]
    /// The Dashboard whose pages ask these hosts: kept while the test holds the hosts (a page holds its model weakly).
    var model: DashboardModel?

    var commands: DashboardCommands {
        DashboardCommands(
            hosts: { [weak self] in
                guard let self else { return [] }
                return self.chips.map { WorkHost(chip: $0, work: self.works[$0.id] ?? WorkState()) }
            },
            isReady: { [weak self] hostID in self?.ready.contains(hostID) ?? false },
            send: { [weak self] hostID, command, done in self?.sent.append(Sent(hostID: hostID, command: command, done: done)) })
    }

    /// The commands of one kind, with their host, in the order they were sent.
    func commands<T>(_ pick: (BNCommand.OneOf_Body) -> T?) -> [(hostID: String, value: T)] {
        sent.compactMap { sent in pick(sent.command).map { (sent.hostID, $0) } }
    }

    /// Answers the last command sent to `hostID` that `matches`.
    func answerLast(_ hostID: String, _ answer: DashboardCommands.Answer, _ matches: (BNCommand.OneOf_Body) -> Bool) throws {
        let index = try #require(sent.lastIndex { $0.hostID == hostID && matches($0.command) }, "no such command to \(hostID)")
        sent[index].done(answer)
    }

    var lists: [(hostID: String, value: BNListXPosts)] { commands { if case .listXPosts(let list) = $0 { list } else { nil } } }
    var syncs: [String] { commands { if case .syncX = $0 { true } else { nil } }.map(\.hostID) }
}

@MainActor
func a1802Model(_ hosts: A1802Hosts) -> DashboardModel {
    let defaults = MemoryDefaults()
    let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
    model.clock = { a1802Now }
    model.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    model.refresh()
    DashboardCommands.register(hosts.commands, for: model)
    hosts.model = model
    return model
}

func isListXPosts(_ body: BNCommand.OneOf_Body) -> Bool { if case .listXPosts = body { true } else { false } }
func isSyncX(_ body: BNCommand.OneOf_Body) -> Bool { if case .syncX = body { true } else { false } }
func isListIdeasA1802(_ body: BNCommand.OneOf_Body) -> Bool { if case .listIdeas = body { true } else { false } }
func isReadXMedia(_ body: BNCommand.OneOf_Body) -> Bool { if case .readXMedia = body { true } else { false } }

/// A post as a host lists it: its JSON, when it was saved, its order, its folders, its media in `state`.
func a1802Post(_ json: String, savedMinutesAgo: Int64, seq: Int64, folders: [String] = [], media state: String = "stored") -> BNXPost {
    let content = XPostContent(json: json)
    var post = BNXPost()
    post.postID = content?.id ?? ""
    post.json = json
    post.savedMs = a1802NowMs - savedMinutesAgo * 60_000
    post.seq = seq
    post.folderIds = folders
    post.media = (content?.media ?? []).map { medium in
        var stored = BNXMedia()
        stored.mediaKey = medium.key
        stored.state = state
        stored.bytes = state == "stored" ? 1000 : 0
        return stored
    }
    return post
}

func a1802Account(signedIn: Bool = true, problem: String = "", posts: UInt32 = 0) -> BNXAccount {
    var account = BNXAccount()
    account.clientIDSet = signedIn
    account.signedIn = signedIn
    account.username = signedIn ? "bern_builds" : ""
    account.problem = problem
    account.postCount = posts
    return account
}

func a1802Folder(_ id: String, _ name: String, _ count: UInt32) -> BNXFolder {
    var folder = BNXFolder()
    folder.folderID = id
    folder.name = name
    folder.count = count
    return folder
}

func a1802Page(_ posts: [BNXPost], folders: [BNXFolder] = [], more: Bool = false, account: BNXAccount = a1802Account()) -> DashboardCommands.Answer {
    var page = BNXPosts()
    page.posts = posts
    page.folders = folders
    page.more = more
    page.account = account
    return .success(.xPosts(page))
}

func a1802Synced(_ newPosts: UInt32, account: BNXAccount = a1802Account()) -> DashboardCommands.Answer {
    var sync = BNXSync()
    sync.newPosts = newPosts
    sync.reads = newPosts + 1
    sync.account = account
    return .success(.xSync(sync))
}

func a1802Idea(_ id: String, _ title: String, minutesAgo: Int64, body: String = "What it is about.") -> BNIdea {
    var idea = BNIdea()
    idea.ideaID = id
    idea.title = title
    idea.body = body
    idea.source = "typed"
    idea.createdMs = a1802NowMs - minutesAgo * 60_000
    return idea
}

func a1802Ideas(_ ideas: [BNIdea]) -> DashboardCommands.Answer {
    var list = BNIdeaList()
    list.ideas = ideas
    return .success(.ideas(list))
}

/// `XFixtures.fourPhotos` with only its first `count` photos.
func a1802Photos(_ count: Int) throws -> String {
    let data = try #require(XFixtures.fourPhotos.data(using: .utf8))
    var root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    var post = try #require(root["data"] as? [String: Any])
    var attachments = try #require(post["attachments"] as? [String: Any])
    attachments["media_keys"] = (attachments["media_keys"] as? [String] ?? []).prefix(count).map { $0 }
    post["attachments"] = attachments
    root["data"] = post
    return String(decoding: try JSONSerialization.data(withJSONObject: root), as: UTF8.self)
}

/// The page's model with its ideas and X read: `home` holds `posts` and `ideas`, `work` nothing; both signed in or not.
@MainActor
func a1802Read(_ hosts: A1802Hosts, posts: [BNXPost], ideas: [BNIdea] = [], folders: [BNXFolder] = [], more: Bool = false) throws -> (DashboardIdeas, DashboardX) {
    let model = a1802Model(hosts)
    let page = DashboardIdeas.of(model)
    let x = DashboardX.of(model)
    page.refresh()
    x.refresh()
    try hosts.answerLast("home", a1802Ideas(ideas), isListIdeasA1802)
    try hosts.answerLast("work", a1802Ideas([]), isListIdeasA1802)
    try hosts.answerLast("home", a1802Page(posts, folders: folders, more: more, account: a1802Account(signedIn: false)), isListXPosts)
    try hosts.answerLast("work", a1802Page([], account: a1802Account(signedIn: false)), isListXPosts)
    return (page, x)
}

// MARK: - One list

@MainActor @Test func a1802_ideasAndPostsComeTogetherNewestFirstEachWithItsBadge() throws {
    let hosts = A1802Hosts()
    let (page, x) = try a1802Read(
        hosts,
        posts: [
            a1802Post(XFixtures.text, savedMinutesAgo: 10, seq: 3), a1802Post(XFixtures.onePhoto, savedMinutesAgo: 90, seq: 2),
            // Saved in the same sync as the one before: X's order between them, the first read on top.
            a1802Post(XFixtures.video, savedMinutesAgo: 90, seq: 1),
        ],
        ideas: [a1802Idea("i-new", "Newest idea", minutesAgo: 5), a1802Idea("i-mid", "Between", minutesAgo: 30), a1802Idea("i-old", "Old idea", minutesAgo: 60 * 24 * 3)])
    let home = { (id: String) in DashboardRowKey(hostID: "home", id: id) }
    let order: [DashboardIdeasItem.ID] = [
        .idea(home("i-new")), .post(home("2124171199002345472")), .idea(home("i-mid")), .post(home("2124160442118455296")),
        .post(home("2124099901234567890")), .idea(home("i-old")),
    ]
    #expect(page.items.map(\.id) == order)
    // Each by when it came: an idea when it was saved, a post when it was bookmarked.
    let minutes: [Int64] = [5, 10, 30, 90, 90, 60 * 24 * 3]
    #expect(page.items.map(\.ms) == minutes.map { a1802NowMs - $0 * 60_000 })
    #expect(DashboardIdeas.sections(page.items, now: a1802Now, timeZone: TimeZone(identifier: "UTC")!).map(\.title) == ["Today", "Previous 7 days"])
    // The newest is in front; a post picked comes in front, an idea picked after it too.
    #expect(page.frontItem?.id == .idea(home("i-new")))
    page.pickPost(home("2124160442118455296"))
    #expect(page.frontItem?.id == .post(home("2124160442118455296")))
    page.pick(home("i-new"))
    #expect(page.frontItem?.id == .idea(home("i-new")) && page.front?.id == home("i-new"))
    // The ideas keep their own list, as part 15 left it.
    #expect(page.rows.map(\.id.id) == ["i-new", "i-mid", "i-old"])
    #expect(x.rows.count == 3)

    // The badges: a post is drawn with its author's photo and X's mark; an idea with a bulb.
    let model = try #require(hosts.model)
    let view = NSHostingView(rootView: DashboardView(model: model))
    model.page = .ideas
    let window = host(view, size: NSSize(width: 1280, height: 800))
    view.layoutSubtreeIfNeeded()
    let png = try Snapshotter.png(of: view, size: NSSize(width: 1280, height: 800))
    window.close()
    #expect(inkShare(of: png, background: model.look.tokens.work.color()) > 0.05)
}

@MainActor @Test func a1802_theFilterShowsIdeasPostsOrOneFolderOfX() throws {
    let hosts = A1802Hosts()
    let folders = [a1802Folder("f-agents", "Agent workflows", 2), a1802Folder("f-design", "Design", 1)]
    let (page, x) = try a1802Read(
        hosts,
        posts: [
            a1802Post(XFixtures.text, savedMinutesAgo: 10, seq: 3, folders: ["f-agents"]), a1802Post(XFixtures.onePhoto, savedMinutesAgo: 20, seq: 2, folders: ["f-design"]),
            a1802Post(XFixtures.longPost, savedMinutesAgo: 40, seq: 1, folders: ["f-agents"]),
        ],
        ideas: [a1802Idea("i-1", "An idea", minutesAgo: 15), a1802Idea("i-2", "Another", minutesAgo: 50)], folders: folders)
    // Each kind with its count.
    #expect(DashboardIdeasKind.allCases.map(\.label) == ["All", "Ideas", "X"])
    #expect(DashboardIdeasKind.allCases.map { page.count($0) } == [5, 2, 3])
    page.show(kind: .ideas)
    #expect(page.items.map(\.id.key.id) == ["i-1", "i-2"])
    page.show(kind: .x)
    #expect(page.items.count == 3 && page.items.allSatisfy { if case .post = $0 { true } else { false } })
    page.show(kind: .all)
    #expect(page.items.count == 5)

    // The folder menu: every folder of the hosts, once, with its count; the names of a post's folders.
    #expect(x.folders == [DashboardXFolder(id: "f-agents", name: "Agent workflows", count: 2), DashboardXFolder(id: "f-design", name: "Design", count: 1)])
    #expect(x.folderNames(of: try #require(x.rows.first)) == ["Agent workflows"])
    // A folder chosen: the lists of that folder are read from each host, and the list shows posts only.
    hosts.sent = []
    page.show(folder: "f-agents")
    #expect(page.kind == .x && x.folderID == "f-agents")
    #expect(hosts.lists.map(\.hostID) == ["home", "work"] && hosts.lists.allSatisfy { $0.value.folderID == "f-agents" && $0.value.beforeSeq == 0 })
    #expect(hosts.syncs.isEmpty, "a folder chosen reads the lists again, with no sync")
    try hosts.answerLast(
        "home", a1802Page([x.rows[0].post, x.rows[2].post], folders: folders, account: a1802Account(signedIn: false)), isListXPosts)
    try hosts.answerLast("work", a1802Page([], account: a1802Account(signedIn: false)), isListXPosts)
    #expect(page.items.map(\.id.key.id) == ["2124171199002345472", "2124050001112223334"])
    #expect(page.count(.x) == 2 && page.count(.ideas) == 0, "ideas are in no folder")
    // Ideas or all again: every post again.
    hosts.sent = []
    page.show(kind: .ideas)
    #expect(x.folderID.isEmpty && hosts.lists.map(\.value.folderID) == ["", ""])

    // No folder on any host: no menu.
    let bare = A1802Hosts()
    let (_, bareX) = try a1802Read(bare, posts: [a1802Post(XFixtures.text, savedMinutesAgo: 10, seq: 1)])
    #expect(bareX.folders.isEmpty)
}

@MainActor @Test func a1802_theSearchFindsPostsByTheirTextNameAndUsername() throws {
    let hosts = A1802Hosts()
    let (page, x) = try a1802Read(
        hosts,
        posts: [
            a1802Post(XFixtures.text, savedMinutesAgo: 10, seq: 3), a1802Post(XFixtures.fourPhotos, savedMinutesAgo: 20, seq: 2),
            a1802Post(XFixtures.quotePostOldNames, savedMinutesAgo: 30, seq: 1),
        ],
        ideas: [a1802Idea("i-1", "Hooks for the gate", minutesAgo: 15), a1802Idea("i-2", "Pricing", minutesAgo: 25, body: "Per Mac, not per seat")], more: true)
    let ids = { page.items.map(\.id.key.id) }
    // By the text, any case.
    page.search("GIT PUSH")
    #expect(ids() == ["2124171199002345472"])
    // By the author's name, and by @username with or without its @.
    page.search("lena")
    #expect(ids() == ["2124118306529101824"])
    page.search("@samrivera")
    #expect(Set(ids()) == ["2124171199002345472", "2124201234500000001"])
    page.search("lenaortiz_dev")
    #expect(ids() == ["2124118306529101824"])
    // Ideas by their title and their text.
    page.search("hooks")
    #expect(ids() == ["2124171199002345472", "i-1"])
    page.search("per seat")
    #expect(ids() == ["i-2"])
    page.search("zebra")
    #expect(page.items.isEmpty && page.count(.all) == 0)
    // While words are searched, the older posts are read, every page of them.
    #expect(x.readsAll)
    let older = hosts.lists.filter { $0.value.beforeSeq != 0 }
    #expect(older.map(\.hostID) == ["home"] && older.first?.value.beforeSeq == 1)
    page.search("")
    #expect(!x.readsAll && page.items.count > 2)
}

// MARK: - A post as X draws it

@MainActor @Test func a1802_aPostShowsItsAuthorTextLinksMediaQuotedPostCountsAndFolders() throws {
    let hosts = A1802Hosts()
    let model = a1802Model(hosts)
    let values = { (json: String) throws -> DashboardXPostValues in DashboardXPostValues(try #require(XPostContent(json: json)), in: model) }

    // Text only: the author's line, X's own words for the date, the counts as X writes them.
    let text = try values(XFixtures.text)
    #expect(text.name == "Sam Rivera" && text.username == "@samrivera" && text.verified)
    #expect(text.when == "Nov 24", "posted after the fixture's moment: its date")
    #expect(a1802Spaced(text.posted) == "9:12 AM · Nov 24, 2026")
    #expect(text.layout == .none && text.quoted == nil)
    #expect(text.counts.map(\.value) == ["41", "186", "1.9K", "734", "112K"])
    #expect(text.counts.map(\.label) == ["replies", "reposts", "likes", "bookmarks", "views"])
    #expect(text.link.absoluteString == "https://x.com/samrivera/status/2124171199002345472")
    #expect(text.avatarURL?.absoluteString.hasSuffix("_400x400.jpg") == true)

    // A long post: the long text, its link, its @name and its #tags as links; X's link to its photo out.
    let long = try values(XFixtures.longPost)
    #expect(long.text.hasPrefix("How we run eight coding agents at once without them stepping on each other & without a merge queue:"))
    #expect(long.text.contains("3. A second agent, with no memory of the first, reviews each diff."))
    #expect(!long.text.contains("t.co/LoNgMeDiA1"), "X's link to its own photo out")
    #expect(long.shown.contains("here: github.com/omarbuilds/agen…\n\n#agents #devtools") && !long.shown.contains("t.co"))
    let marks = long.segments.compactMap { segment -> String? in
        switch segment {
        case .text: nil
        case .link(let shown, let url): "link \(shown) \(url.absoluteString)"
        case .mention(let name, let url): "mention \(name) \(url.absoluteString)"
        case .hashtag(let tag, let url): "hashtag \(tag) \(url.absoluteString)"
        }
    }
    #expect(marks == [
        "mention @samrivera https://x.com/samrivera", "link github.com/omarbuilds/agen… https://github.com/omarbuilds/agent-trains",
        "hashtag #agents https://x.com/hashtag/agents", "hashtag #devtools https://x.com/hashtag/devtools",
    ])
    #expect(long.layout == .one && long.counts.map(\.value) == ["64", "530", "6.1K", "4.8K", "910K"])
    // The text as drawn: the links in the accent color, each a link with its whole address as tool tip.
    let attributed = DashboardXText.attributed(long.segments, look: model.look, size: 14.5)
    var links: [(URL, String)] = []
    attributed.enumerateAttribute(.link, in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
        guard let url = value as? URL else { return }
        links.append((url, attributed.attribute(.toolTip, at: range.location, effectiveRange: nil) as? String ?? ""))
    }
    #expect(links.count == 4 && links.allSatisfy { $0.0.absoluteString == $0.1 })
    #expect(attributed.string == long.shown)

    // Photos, one to four, laid out as X lays them out.
    #expect(try values(XFixtures.onePhoto).layout == .one)
    #expect(try values(a1802Photos(2)).layout == .two)
    #expect(try values(a1802Photos(3)).layout == .three)
    let four = try values(XFixtures.fourPhotos)
    #expect(four.layout == .four && four.media.count == 4 && four.media.allSatisfy { $0.kind == .photo })
    #expect(DashboardXMediaGrid.ratio(four.media[0]) < 0.75, "a phone's screen: tall")

    // A video: its still, its best mp4, its length; a GIF.
    let video = try values(XFixtures.video)
    #expect(video.layout == .video)
    #expect(video.media.first?.bestVideoURL?.absoluteString.hasSuffix("1920x1080/HiGh3.mp4") == true)
    #expect(DashboardXWords.duration(video.media.first?.durationMs ?? 0) == "0:42")
    #expect(DashboardXWords.duration(3_787_000) == "1:03:07")
    #expect(try values(XFixtures.gif).layout == .gif)

    // A quoted post, in the older names of X: in a card, with its own author and photo.
    let quote = try values(XFixtures.quotePostOldNames)
    #expect(quote.text == "This is the exact flow we copied for FitFight. Day-7 retention went up 13 points.", "the link to the quoted post out")
    let quoted = try #require(quote.quoted)
    #expect(quoted.name == "Lena Ortiz" && quoted.username == "@lenaortiz_dev" && quoted.verified)
    #expect(quoted.text == "We cut our onboarding from 6 screens to 2: one question, then the app.")
    #expect(quoted.layout == .one && quoted.media.first?.key == "3_2124118300000000001")
    #expect(quote.counts.map(\.value) == ["9", "22", "310", "120", "18K"], "retweet_count read as reposts")

    // The words of a post's time and counts.
    let hour: TimeInterval = 3600
    #expect(DashboardXWords.when(a1802Now.addingTimeInterval(-20), in: model) == "20s")
    #expect(DashboardXWords.when(a1802Now.addingTimeInterval(-12 * 60), in: model) == "12m")
    #expect(DashboardXWords.when(a1802Now.addingTimeInterval(-3 * hour), in: model) == "3h")
    #expect(DashboardXWords.when(a1802Now.addingTimeInterval(-30 * hour), in: model) == "Nov 11")
    #expect(DashboardXWords.when(a1802Now.addingTimeInterval(-400 * 24 * hour), in: model) == "Oct 8, 2025")
    #expect([0, 702, 1000, 1234, 9999, 10_368, 112_000, 999_999, 1_200_000, 25_500_000, 3_100_000_000].map(DashboardXWords.count) == [
        "0", "702", "1K", "1.2K", "9.9K", "10.3K", "112K", "999K", "1.2M", "25.5M", "3.1B",
    ])
    #expect(a1802Spaced(DashboardXWords.saved(a1802NowMs - 47 * 60_000, in: model)) == "Saved Thursday 12 November, 1:36 PM")
}

/// The clock's words with a plain space before AM and PM.
func a1802Spaced(_ text: String) -> String { text.replacingOccurrences(of: "\u{202F}", with: " ") }

@MainActor @Test func a1802_onlyWebLinksOpenAndOnlyXsOwnAddressesAreLoaded() throws {
    let hosts = A1802Hosts()
    let model = a1802Model(hosts)
    // A link of the text that is not a web address is plain text, with no link and no tool tip.
    let segments: [XPostContent.Segment] = [
        .text("Run "), .link(shown: "this", url: try #require(URL(string: "javascript:alert(1)"))), .text(" or "),
        .link(shown: "that", url: try #require(URL(string: "file:///etc/hosts"))), .text(" or "),
        .link(shown: "example.com/a…", url: try #require(URL(string: "https://example.com/a/long/path"))),
    ]
    let text = DashboardXText.attributed(segments, look: model.look, size: 14)
    var linked: [String] = []
    text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, range, _ in
        if value != nil { linked.append((text.string as NSString).substring(with: range)) }
    }
    #expect(linked == ["example.com/a…"] && text.string == "Run this or that or example.com/a…")
    // The whole address shows under the pointer: the shown text is not where it goes.
    let place = (text.string as NSString).range(of: "example.com/a…").location
    #expect(text.attribute(.toolTip, at: place, effectiveRange: nil) as? String == "https://example.com/a/long/path")
    // A click opens a web address only; AppKit never opens one by itself.
    var opened: [URL] = []
    let keep = DashboardXLinks.open
    DashboardXLinks.open = { opened.append($0) }
    defer { DashboardXLinks.open = keep }
    let coordinator = DashboardXTextView.Coordinator()
    let view = NSTextView()
    #expect(coordinator.textView(view, clickedOnLink: try #require(URL(string: "javascript:alert(1)")), at: 0))
    #expect(coordinator.textView(view, clickedOnLink: "https://x.com/samrivera", at: 0), "a string is no URL: nothing opens")
    #expect(coordinator.textView(view, clickedOnLink: try #require(URL(string: "https://x.com/samrivera")), at: 0))
    #expect(opened.map(\.absoluteString) == ["https://x.com/samrivera"])

    // Media: only https on pbs.twimg.com or video.twimg.com; an author's photo on pbs only.
    let allowed = ["https://pbs.twimg.com/media/a.jpg", "https://video.twimg.com/amplify_video/1/vid/a.mp4", "https://PBS.twimg.com/b.png"]
    let refused = [
        "http://pbs.twimg.com/media/a.jpg", "https://evil.example/a.jpg", "https://pbs.twimg.com.evil.example/a.jpg", "file:///tmp/a.jpg",
        "javascript:alert(1)", "https://me@pbs.twimg.com/media/a.jpg", "https://me:secret@pbs.twimg.com/media/a.jpg", "https://pbs.twimg.com:8443/media/a.jpg",
        "https://video.twimg.com:443/a.mp4",
    ]
    #expect(allowed.allSatisfy { DashboardXMedia.xAddress(URL(string: $0)) != nil })
    #expect(refused.allSatisfy { DashboardXMedia.xAddress(URL(string: $0)) == nil })
    #expect(DashboardXMedia.xAddress(URL(string: "https://video.twimg.com/a.jpg"), hosts: ["pbs.twimg.com"]) == nil)

    // A picture whose address is not X's is never fetched: the host's copy, else nothing.
    let media = DashboardXMedia.of(model)
    media.fetch = { url in throw DashboardCommandFailure("fetched \(url)") }
    var post = a1802Post(XFixtures.onePhoto, savedMinutesAgo: 1, seq: 1, media: "waiting")
    post.json = post.json.replacingOccurrences(of: "https://pbs.twimg.com/media/GdTk1aXbYAA9zQe.jpg", with: "https://evil.example/a.jpg")
    let row = DashboardXRow(id: DashboardRowKey(hostID: "home", id: post.postID), post: post, content: try #require(XPostContent(json: post.json)))
    let medium = try #require(row.content.media.first)
    media.want(medium, of: row)
    media.want(avatar: URL(string: "https://evil.example/me.jpg"))
    #expect(media.pictures[DashboardXMedia.key(medium, of: row)] == .failed("Neither the host nor X gave this picture."))
    #expect(media.pictures[.avatar(try #require(URL(string: "https://evil.example/me.jpg")))] == nil)
    #expect(hosts.sent.isEmpty, "not downloaded: the host is not asked either")
}

// MARK: - The sync

@MainActor @Test func a1802_aVisitListsThenSyncsEachSignedInHostThenListsAgain() throws {
    let hosts = A1802Hosts()
    let model = a1802Model(hosts)
    let x = DashboardX.of(model)
    x.refresh()
    // The lists first, of each connected host, so the posts it holds show at once.
    #expect(hosts.lists.map(\.hostID) == ["home", "work"] && hosts.syncs.isEmpty && x.isLoading)
    try hosts.answerLast("home", a1802Page([a1802Post(XFixtures.onePhoto, savedMinutesAgo: 60, seq: 1)]), isListXPosts)
    // Home is signed in: it syncs. Work is not: it does not.
    #expect(hosts.syncs == ["home"] && x.line == .syncing)
    try hosts.answerLast("work", a1802Page([], account: a1802Account(signedIn: false)), isListXPosts)
    #expect(hosts.syncs == ["home"])
    // A visit while the sync runs asks nothing more.
    let count = hosts.sent.count
    x.refresh()
    #expect(hosts.sent.count == count)
    // The sync brought two posts: home's list is read again, with no second sync.
    try hosts.answerLast("home", a1802Synced(2), isSyncX)
    #expect(hosts.lists.map(\.hostID) == ["home", "work", "home"] && hosts.syncs == ["home"])
    #expect(x.isLoading && x.line == .newPosts(2))
    try hosts.answerLast(
        "home", a1802Page([a1802Post(XFixtures.text, savedMinutesAgo: 1, seq: 3), a1802Post(XFixtures.gif, savedMinutesAgo: 1, seq: 2), a1802Post(XFixtures.onePhoto, savedMinutesAgo: 60, seq: 1)]),
        isListXPosts)
    #expect(!x.isLoading && x.rows.map(\.post.seq) == [3, 2, 1])

    // Refresh starts anew: the answers of the read before are dropped.
    x.refresh(again: true)
    let stale = try #require(hosts.sent.firstIndex { $0.hostID == "home" && isListXPosts($0.command) })
    hosts.sent[stale].done(a1802Page([]))
    #expect(x.rows.count == 3, "an answer of an older read changes nothing")
}

@MainActor @Test func a1802_theSyncLineSaysWhatTheSyncBroughtOrWhatKeepsItFromSyncing() throws {
    // One Mac: new posts, one, none.
    func one(_ list: DashboardCommands.Answer, _ sync: DashboardCommands.Answer?) throws -> DashboardX {
        let hosts = A1802Hosts()
        hosts.chips = [hosts.chips[0]]
        let x = DashboardX.of(a1802Model(hosts))
        x.refresh()
        #expect(x.line == nil, "nothing known yet")
        try hosts.answerLast("home", list, isListXPosts)
        if let sync { try hosts.answerLast("home", sync, isSyncX) }
        return x
    }
    #expect(try one(a1802Page([]), a1802Synced(3)).line == .newPosts(3))
    #expect(DashboardXWords.line(.newPosts(3)) == "3 new posts" && DashboardXWords.line(.newPosts(1)) == "1 new post")
    #expect(try one(a1802Page([]), a1802Synced(0)).line == .upToDate)
    #expect(DashboardXWords.line(.upToDate) == "Up to date")
    #expect(DashboardXWords.line(.syncing) == "Reading your new bookmarks on X…")
    // A sync that stopped early: what it read, then the problem.
    let wait = try one(a1802Page([]), a1802Synced(2, account: a1802Account(problem: "X asks to wait until 14:05.")))
    #expect(wait.line == .problem("X asks to wait until 14:05.", newPosts: 2, signIn: false))
    #expect(DashboardXWords.line(try #require(wait.line)) == "2 new posts. X asks to wait until 14:05.")
    // X signed the host out: the problem, and the way to the Vault.
    let out = try one(a1802Page([]), a1802Synced(0, account: a1802Account(signedIn: false, problem: "Sign in to X again.")))
    #expect(out.line == .problem("Sign in to X again.", newPosts: 0, signIn: true))
    // Not signed in: no sync, the way to sign in.
    let never = try one(a1802Page([], account: a1802Account(signedIn: false)), nil)
    #expect(never.line == .signIn && DashboardXWords.line(.signIn) == "Sign in to X in Settings → Vault")
    var opened = 0
    never.openVault = { opened += 1 }
    let lookHosts = A1802Hosts()
    let view = DashboardXSyncLineView(line: .signIn, look: a1802Model(lookHosts).look) { never.openVault() }
    view.openVault()
    #expect(opened == 1)
    // Signed out by X before this visit: the problem kept in the account, with the way to the Vault.
    let before = try one(a1802Page([], account: a1802Account(signedIn: false, problem: "Sign in to X again.")), nil)
    #expect(before.line == .problem("Sign in to X again.", newPosts: 0, signIn: true))

    // Two Macs: a problem says on which; a host that is not signed in is not asked to sign in while another is.
    let hosts = A1802Hosts()
    let x = DashboardX.of(a1802Model(hosts))
    x.refresh()
    try hosts.answerLast("home", a1802Page([]), isListXPosts)
    try hosts.answerLast("work", a1802Page([], account: a1802Account(signedIn: false)), isListXPosts)
    try hosts.answerLast("home", .failure(DashboardCommandFailure("X could not be reached.")), isSyncX)
    #expect(x.line == .problem("Home Mac could not sync with X: X could not be reached.", newPosts: 0, signIn: false))
    // A host whose list fails says so over the list.
    let failing = A1802Hosts()
    let y = DashboardX.of(a1802Model(failing))
    y.refresh()
    try failing.answerLast("home", .failure(DashboardCommandFailure("This command needs protocol 2.")), isListXPosts)
    #expect(y.notes.map(\.text) == ["Home Mac could not list its posts from X: This command needs protocol 2."])
}

// MARK: - Older posts

@MainActor @Test func a1802_olderPostsAreReadAPageAtATimeAndWhatIsOlderWaitsForThem() throws {
    let hosts = A1802Hosts()
    let (page, x) = try a1802Read(
        hosts, posts: [a1802Post(XFixtures.text, savedMinutesAgo: 10, seq: 9), a1802Post(XFixtures.onePhoto, savedMinutesAgo: 30, seq: 8)],
        ideas: [a1802Idea("i-new", "New", minutesAgo: 20), a1802Idea("i-old", "Old", minutesAgo: 120)], more: true)
    // More posts are left on home: the old idea waits under the posts not read yet; the totals count them.
    #expect(x.hasMore && x.cutMs == a1802NowMs - 30 * 60_000)
    #expect(page.items.map(\.id.key.id) == ["2124171199002345472", "i-new", "2124160442118455296"])
    hosts.model.map { DashboardX.of($0) }?.readOlder()
    let older = try #require(hosts.lists.last)
    #expect(older.hostID == "home" && older.value.beforeSeq == 8)
    // Asked once while it is on its way.
    let count = hosts.sent.count
    x.readOlder()
    #expect(hosts.sent.count == count)
    try hosts.answerLast("home", a1802Page([a1802Post(XFixtures.longPost, savedMinutesAgo: 200, seq: 7)], account: a1802Account(signedIn: false)), isListXPosts)
    #expect(!x.hasMore && x.cutMs == nil)
    #expect(page.items.map(\.id.key.id) == ["2124171199002345472", "i-new", "2124160442118455296", "i-old", "2124050001112223334"])
    // A page that fails says why, and is asked again.
    let failing = A1802Hosts()
    let (_, y) = try a1802Read(failing, posts: [a1802Post(XFixtures.text, savedMinutesAgo: 10, seq: 2)], more: true)
    y.readOlder()
    try failing.answerLast("home", .failure(DashboardCommandFailure("The host is busy.")), isListXPosts)
    #expect(y.olderError == "Home Mac: The host is busy." && y.hasMore)
}

// MARK: - Order

@MainActor @Test func a1802_postsKeepTheOrderOfXAndTheListTurnsAroundOldestFirst() throws {
    let hosts = A1802Hosts()
    let id = { (json: String) in XPostContent(json: json)?.id ?? "" }
    // One sync stamps each post as it writes it, X's newest first: the newest bookmark has the earliest time.
    let (page, x) = try a1802Read(
        hosts,
        posts: [
            a1802Post(XFixtures.text, savedMinutesAgo: 12, seq: 4), a1802Post(XFixtures.onePhoto, savedMinutesAgo: 11, seq: 3),
            a1802Post(XFixtures.video, savedMinutesAgo: 10, seq: 2),
        ],
        ideas: [a1802Idea("i-new", "New", minutesAgo: 5)], more: true)
    #expect(page.items.map(\.id.key.id) == ["i-new", id(XFixtures.text), id(XFixtures.onePhoto), id(XFixtures.video)])
    #expect(x.cutMs == a1802NowMs - 12 * 60_000)
    // Oldest first reads every older post, then turns the list around.
    page.oldestFirst = true
    #expect(x.readsAll)
    #expect(try #require(hosts.lists.last).value.beforeSeq == 2)
    try hosts.answerLast("home", a1802Page([a1802Post(XFixtures.longPost, savedMinutesAgo: 9, seq: 1)], account: a1802Account(signedIn: false)), isListXPosts)
    #expect(page.items.map(\.id.key.id) == [id(XFixtures.longPost), id(XFixtures.video), id(XFixtures.onePhoto), id(XFixtures.text), "i-new"])
    page.oldestFirst = false
    #expect(!x.readsAll && page.items.first?.id.key.id == "i-new")
}

// MARK: - Pictures

@MainActor @Test func a1802_picturesComeFromTheHostInChunksElseFromX() async throws {
    let hosts = A1802Hosts()
    let (_, x) = try a1802Read(
        hosts,
        posts: [
            a1802Post(XFixtures.onePhoto, savedMinutesAgo: 10, seq: 3), a1802Post(XFixtures.video, savedMinutesAgo: 20, seq: 2),
            a1802Post(XFixtures.gif, savedMinutesAgo: 30, seq: 1, media: "waiting"),
        ])
    let model = try #require(hosts.model)
    let media = DashboardXMedia.of(model)
    let fetched = A1802Fetched()
    media.fetch = { url in
        await fetched.add(url)
        return try a1802PNG()
    }
    let png = try a1802PNG()
    let photo = try #require(x.rows.first { $0.content.media.first?.kind == .photo })
    let medium = try #require(photo.content.media.first)
    let key = DashboardXMedia.key(medium, of: photo)

    // Stored on the host: read in chunks, from each offset, until its size.
    hosts.sent = []
    media.want(medium, of: photo)
    media.want(medium, of: photo)
    #expect(media.pictures[key] == .reading)
    let half = png.count / 2
    var first = BNXMediaChunk()
    first.mediaKey = medium.key
    first.totalBytes = UInt64(png.count)
    first.mediaType = "image/png"
    first.data = png.prefix(half)
    try hosts.answerLast("home", .success(.xMediaChunk(first)), isReadXMedia)
    let reads = hosts.commands { if case .readXMedia(let read) = $0 { read } else { nil } }
    #expect(reads.map(\.value.offset) == [0, UInt64(half)] && reads.allSatisfy { $0.value.mediaKey == medium.key && !$0.value.preview })
    var second = first
    second.offset = UInt64(half)
    second.data = png.suffix(from: half)
    try hosts.answerLast("home", .success(.xMediaChunk(second)), isReadXMedia)
    try await a35Until("drawn off the main thread") { media.picture(key) != nil }
    #expect(media.picture(key)?.pixels == CGSize(width: 40, height: 30))
    #expect(media.originals[key] == png, "its bytes kept for a large drawing")

    // A video's still: the preview of its medium.
    let video = try #require(x.rows.first { $0.content.media.first?.kind == .video })
    let videoMedium = try #require(video.content.media.first)
    media.want(videoMedium, of: video)
    let previewRead = try #require(hosts.commands { if case .readXMedia(let read) = $0 { read } else { nil } }.last)
    #expect(previewRead.value.preview && previewRead.value.mediaKey == videoMedium.key)
    // The host cannot give it: from X's address.
    try hosts.answerLast("home", .failure(DashboardCommandFailure("This media is not on the host.")), isReadXMedia)
    try await a35Until("the still from X") { media.picture(DashboardXMedia.key(videoMedium, of: video)) != nil }
    #expect(await fetched.urls == [videoMedium.previewURL].compactMap { $0 })

    // Not downloaded yet: from X at once. An author's photo: always X's.
    let gif = try #require(x.rows.first { $0.content.media.first?.kind == .gif })
    let count = hosts.sent.count
    media.want(try #require(gif.content.media.first), of: gif)
    media.want(avatar: gif.content.avatarURL)
    #expect(hosts.sent.count == count, "nothing asked of the host")
    try await a35Until("both from X") { await fetched.urls.count == 3 }

    // X fails too: it says why; Refresh asks again.
    media.fetch = { _ in throw DashboardCommandFailure("X answered 404") }
    let quote = a1802Post(XFixtures.quotePostOldNames, savedMinutesAgo: 1, seq: 9)
    let row = DashboardXRow(id: DashboardRowKey(hostID: "home", id: quote.postID), post: quote, content: try #require(XPostContent(json: quote.json)))
    let quotedMedium = try #require(row.content.quoted?.media.first)
    media.want(quotedMedium, of: row)
    try await a35Until("the failure") { if case .failed? = media.pictures[DashboardXMedia.key(quotedMedium, of: row)] { true } else { false } }
    #expect(media.pictures[DashboardXMedia.key(quotedMedium, of: row)] == .failed("X answered 404"))
    media.forgetFailed()
    #expect(media.pictures[DashboardXMedia.key(quotedMedium, of: row)] == nil)

    // The fixture never reaches X.
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    window.attachDashboardSample()
    let fixture = try #require(window.dashboard?.model)
    #expect(!DashboardXMedia.of(fixture).reachesX && media.reachesX)
}

/// The addresses read from X, in their order.
actor A1802Fetched {
    private(set) var urls: [URL] = []
    func add(_ url: URL) { urls.append(url) }
}

/// A PNG of 40 by 30 pixels.
func a1802PNG() throws -> Data {
    let image = NSImage(size: NSSize(width: 40, height: 30))
    let bitmap = try #require(
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 30, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    image.addRepresentation(bitmap)
    return try #require(bitmap.representation(using: .png, properties: [:]))
}

// MARK: - Through a real connection

@MainActor @Test func a1802_listXPostsSyncXAndReadXMediaReachTheHostOnTheWire() async throws {
    let post = a1802Post(XFixtures.onePhoto, savedMinutesAgo: 5, seq: 1)
    let png = try a1802PNG()
    try await withA35(answer: { command in
        switch command.body {
        case .listXPosts?:
            var page = BNXPosts()
            page.posts = [post]
            page.account = a1802Account()
            return .xPosts(page)
        case .syncX?:
            var sync = BNXSync()
            sync.account = a1802Account()
            return .xSync(sync)
        case .readXMedia(let read)?:
            var chunk = BNXMediaChunk()
            chunk.mediaKey = read.mediaKey
            chunk.offset = read.offset
            chunk.totalBytes = UInt64(png.count)
            chunk.data = png
            return .xMediaChunk(chunk)
        default:
            return nil
        }
    }) { bench in
        let dashboard = try #require(bench.window.dock.controller.dashboard)
        let home = try #require(bench.window.shown.hosts.first { $0.id == Fixture.workHostID })
        let connection = bench.connection
        DashboardCommands.register(
            DashboardCommands(
                hosts: { [WorkHost(chip: home, work: WorkState())] }, isReady: { _ in true },
                send: { _, command, done in DashboardCommands.send(command, on: connection, done: done) }),
            for: dashboard.model)
        let x = DashboardX.of(dashboard.model)
        x.refresh()
        try await a35Until("the list and the sync") { x.rows.count == 1 && x.line == .upToDate }
        let row = try #require(x.rows.first)
        let medium = try #require(row.content.media.first)
        DashboardXMedia.of(dashboard.model).want(medium, of: row)
        try await a35Until("the photo") { DashboardXMedia.of(dashboard.model).picture(DashboardXMedia.key(medium, of: row)) != nil }
        let sent = await bench.commands { body -> String? in
            switch body {
            case .listXPosts: "list"
            case .syncX: "sync"
            case .readXMedia(let read): "media \(read.mediaKey)"
            default: nil
            }
        }
        #expect(sent == ["list", "sync", "media \(medium.key)"])
    }
}

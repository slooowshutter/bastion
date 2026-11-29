import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// Card A1803 (CONTRACTS-18.md 4.1, 4.6, 5, 7): the store of the posts of X
// and of the asks on the ideas host: the list, the sync and its line, older
// posts, Build it, Asks, and where the pictures and videos come from.

/// A host for the stores: it records each command and answers with what the
/// test gives it. A `nil` answer throws `ConnectionError.stopped`.
@MainActor
final class A1803Host {
    var ready = true
    var commands: [BNCommand.OneOf_Body] = []
    var work = PhoneXSample.work
    var answer: (BNCommand.OneOf_Body) -> BNCommandResult.OneOf_Result? = A1803Host.samples

    /// The name of each command, in order: "list_x_posts", "sync_x", …
    var names: [String] {
        commands.map { body in
            switch body {
            case .listXPosts(let list): list.beforeSeq == 0 ? "list_x_posts" : "list_x_posts before \(list.beforeSeq)"
            case .syncX: "sync_x"
            case .listAsks: "list_asks"
            case .startBuild: "start_build"
            case .readXMedia(let read): "read_x_media \(read.mediaKey) \(read.offset)\(read.preview ? " preview" : "")"
            case .listIdeas: "list_ideas"
            case .listTalks: "list_talks"
            default: "other"
            }
        }
    }

    var seam: IdeasHost {
        IdeasHost(
            run: { [self] body in
                commands.append(body)
                guard let result = answer(body) else { throw ConnectionError.stopped }
                var answered = BNCommandResult()
                answered.result = result
                return answered
            },
            isReady: { [self] in ready }, name: { "Home Mac" }, wake: {}, work: { [self] in work })
    }

    /// The host of the samples: its posts, a sync with nothing new, its asks.
    nonisolated static func samples(_ body: BNCommand.OneOf_Body) -> BNCommandResult.OneOf_Result? {
        switch body {
        case .listXPosts: return .xPosts(PhoneXSample.page())
        case .syncX:
            var sync = PWXSync()
            sync.reads = 1
            var account = PhoneXSample.account()
            account.lastSyncNew = 0
            sync.account = account
            return .xSync(sync)
        case .listAsks:
            var asks = BNAsks()
            asks.asks = PhoneXSample.asks()
            return .asks(asks)
        case .listIdeas: return .ideas(BNIdeaList())
        case .listTalks: return .talks(BNTalkList())
        default: return nil
        }
    }
}

func a1803_error(_ code: BNErrorCode, _ message: String) -> BNCommandResult.OneOf_Result {
    var error = BNError()
    error.code = code
    error.message = message
    return .error(error)
}

/// The addresses of X that a store read.
actor A1803Fetched {
    private(set) var urls: [URL] = []
    func add(_ url: URL) { urls.append(url) }
}

@MainActor func a1803_store(
    _ host: A1803Host, fetched: A1803Fetched = A1803Fetched(), defaults: UserDefaults = UserDefaults(suiteName: "a1803.\(UUID().uuidString)")!,
    videos: URL = FileManager.default.temporaryDirectory.appendingPathComponent("a1803-videos-\(UUID().uuidString)", isDirectory: true)
) -> XStore {
    XStore(
        host: host.seam,
        fetch: { url in
            await fetched.add(url)
            return Data("from X".utf8)
        }, defaults: defaults, videos: videos)
}

// MARK: The list and the sync

@MainActor @Test func a1803_refreshListsThenSyncsAndListsTheAsks() async {
    let host = A1803Host()
    let store = a1803_store(host)
    await store.refresh()
    #expect(host.names.first == "list_x_posts")
    #expect(Set(host.names.dropFirst()) == ["sync_x", "list_asks"] && host.names.count == 3, "nothing new: no second list")
    #expect(store.list == .loaded && store.asksList == .loaded)
    #expect(store.posts.map(\.seq) == [108, 107, 106, 105, 104, 103, 102, 101], "the host's order, the newest bookmark first")
    #expect(store.folders.map(\.name) == ["Agents", "Design", "Infra"] && store.folders.map(\.count) == [3, 2, 2])
    #expect(store.asks.count == 5)
    #expect(store.line == .upToDate)
}

@MainActor @Test func a1803_aSyncWithNewPostsListsThemAgain() async {
    let host = A1803Host()
    var synced = false
    host.answer = { body in
        switch body {
        case .listXPosts:
            var page = PhoneXSample.page()
            if !synced { page.posts = Array(page.posts.dropFirst(3)) }
            return .xPosts(page)
        case .syncX:
            synced = true
            var sync = PWXSync()
            sync.newPosts = 3
            sync.reads = 4
            sync.account = PhoneXSample.account()
            return .xSync(sync)
        default: return A1803Host.samples(body)
        }
    }
    let store = a1803_store(host)
    await store.refresh()
    #expect(host.names.filter { $0 == "list_x_posts" }.count == 2, "the list again after new posts")
    #expect(store.posts.count == 8 && store.posts.first?.seq == 108)
    #expect(store.line == .newPosts(3))
    #expect(XSyncLine.newPosts(3).text == "3 new posts" && XSyncLine.newPosts(1).text == "1 new post")
}

@MainActor @Test func a1803_theLineOfTheSync() async {
    // Signed out: no sync_x, and the line says where to sign in.
    let host = A1803Host()
    host.answer = { body in
        if case .listXPosts = body {
            var page = PhoneXSample.page()
            page.account.signedIn = false
            page.account.problem = "Sign in to X again."
            return .xPosts(page)
        }
        return A1803Host.samples(body)
    }
    let store = a1803_store(host)
    await store.refresh()
    #expect(!host.names.contains("sync_x"))
    #expect(store.line == .signIn)
    #expect(XSyncLine.signIn.text == "Sign in to X on your Mac: Settings → Vault.")

    // No Client ID at all: the same line.
    host.answer = { body in
        if case .listXPosts = body {
            var page = PhoneXSample.page()
            page.account = PWXAccount()
            return .xPosts(page)
        }
        return A1803Host.samples(body)
    }
    await store.refresh()
    #expect(store.line == .signIn)

    // A sync that stopped early: its problem, in the warning color.
    let waiting = A1803Host()
    waiting.answer = { body in
        if case .syncX = body {
            var sync = PWXSync()
            var account = PhoneXSample.account()
            account.problem = "X asks to wait until 17:05."
            sync.account = account
            return .xSync(sync)
        }
        return A1803Host.samples(body)
    }
    let other = a1803_store(waiting)
    await other.refresh()
    #expect(other.line == .problem("X asks to wait until 17:05.") && other.line?.isWarning == true)

    // The host refuses the sync as not signed in.
    let refused = A1803Host()
    refused.answer = { body in
        if case .syncX = body { return a1803_error(.failedPrecondition, "Sign in to X in Settings → Vault.") }
        return A1803Host.samples(body)
    }
    let third = a1803_store(refused)
    await third.refresh()
    #expect(third.line == .signIn)
    let count = refused.names.filter { $0 == "sync_x" }.count
    await third.sync()
    #expect(refused.names.filter { $0 == "sync_x" }.count == count, "no sync while the host holds no token")

    // Another refusal: said as it is.
    let failing = A1803Host()
    failing.answer = { body in
        if case .syncX = body { return a1803_error(.toolFailed, "X could not be reached.") }
        return A1803Host.samples(body)
    }
    let fourth = a1803_store(failing)
    await fourth.refresh()
    #expect(fourth.line == .problem("X could not be reached."))

    // While a sync runs: "Syncing your bookmarks…".
    #expect(XSyncLine.syncing.text == "Syncing your bookmarks…")
    #expect(XSyncLine.upToDate.text == "Up to date")
}

@MainActor @Test func a1803_anOlderHostGetsNoSyncAndNoAsks() async {
    let host = A1803Host()
    host.answer = { _ in a1803_error(.invalidArgument, "This command needs protocol 2.") }
    let store = a1803_store(host)
    await store.refresh()
    #expect(host.names == ["list_x_posts"])
    #expect(store.olderHost && store.line == .olderHost)
    #expect(XSyncLine.olderHost.text == "Your Mac runs an older Bastion. Update it to get your bookmarks from X.")
    var values = PhoneIdeasSample.values()
    store.fill(&values, now: PhoneIdeasSample.now)
    #expect(values.postsNote == nil && values.asksNote == nil && values.asksOlderHost)
}

@MainActor @Test func a1803_aHostThatIsNotReadyGetsNothing() async {
    let host = A1803Host()
    host.ready = false
    let store = a1803_store(host)
    await store.refresh()
    await store.sync()
    await store.refreshAsks()
    #expect(host.commands.isEmpty)
    #expect(store.list == .notLoaded && store.line == nil)
    await #expect(throws: IdeasError.notConnected(host: "Home Mac")) {
        try await store.startBuild(BuildRequest(source: .xPost("1"), projectID: "p-ide", agent: "claude", note: ""), askID: BastionID.make())
    }
}

@MainActor @Test func a1803_olderPostsComePageAfterPage() async {
    let host = A1803Host()
    host.answer = { body in
        if case .listXPosts(let list) = body {
            var page = PhoneXSample.page()
            page.posts = list.beforeSeq == 0 ? Array(page.posts.prefix(5)) : page.posts.filter { $0.seq < list.beforeSeq }
            page.more = list.beforeSeq == 0
            return .xPosts(page)
        }
        return A1803Host.samples(body)
    }
    let store = a1803_store(host)
    await store.refreshPosts()
    #expect(store.posts.count == 5 && store.more)
    await store.loadMore()
    #expect(host.names.last == "list_x_posts before 104")
    #expect(store.posts.map(\.seq) == [108, 107, 106, 105, 104, 103, 102, 101] && !store.more)
    await store.loadMore()
    #expect(host.names.count == 2, "nothing more to read")
    // The tab comes forward again: the newest page is read, the older one stays.
    await store.refreshPosts()
    #expect(store.posts.count == 8 && !store.more && host.names.count == 3)

    // A page that fails says so, and the list stays.
    let failing = A1803Host()
    failing.answer = { body in
        if case .listXPosts(let list) = body, list.beforeSeq != 0 { return a1803_error(.internal, "The store is busy.") }
        var page = PhoneXSample.page()
        page.more = true
        return .xPosts(page)
    }
    let other = a1803_store(failing)
    await other.refreshPosts()
    await other.loadMore()
    #expect(other.moreFailure == "The store is busy." && other.posts.count == 8 && other.more)
}

@MainActor @Test func a1803_theTabSyncsWithItsLists() async throws {
    // The Ideas tab comes forward and pull to refresh: `refreshAll` reads the
    // ideas, the talks, the posts with a sync, and the asks.
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1803Host()
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam, x: a1803_store(host))
    await store.refreshAll()
    #expect(Set(host.names) == ["list_ideas", "list_talks", "list_x_posts", "sync_x", "list_asks"])
    #expect(store.x.posts.count == 8 && store.list == .loaded)
}

// MARK: Build it

@MainActor @Test func a1803_buildItSendsStartBuildAndRemembersThePicks() async throws {
    let suite = "a1803.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let host = A1803Host()
    host.answer = { body in
        guard case .startBuild(let start) = body else { return A1803Host.samples(body) }
        var ask = BNAsk()
        ask.askID = start.askID
        ask.door = start.xPostID.isEmpty ? "idea" : "x_post"
        ask.sourceID = start.xPostID.isEmpty ? start.ideaID : start.xPostID
        ask.projectID = start.projectID
        ask.agent = start.agent
        ask.note = start.note
        ask.state = "starting"
        ask.createdMs = 1_795_300_000_000
        return .ask(ask)
    }
    let store = a1803_store(host, defaults: defaults)
    #expect(store.buildChoices.project == "p-blend" && store.buildChoices.agent == "claude", "the first project by name, the default agent")

    let askID = BastionID.make()
    let ask = try await store.startBuild(
        BuildRequest(source: .xPost("2124118306529101824"), projectID: "p-fitfight", agent: "codex", note: "Use the review prompt."), askID: askID)
    guard case .startBuild(let sent)? = host.commands.last else {
        Issue.record("no start_build")
        return
    }
    #expect(sent.askID == askID && sent.xPostID == "2124118306529101824" && sent.ideaID.isEmpty)
    #expect(sent.projectID == "p-fitfight" && sent.agent == "codex" && sent.note == "Use the review prompt.")
    #expect(sent.model.isEmpty && sent.effort.isEmpty, "the defaults of create_chat")
    #expect(ask.askID == askID && store.asks.first?.askID == askID)
    // The project and the agent of this Build it come first next time.
    #expect(store.buildChoices.project == "p-fitfight" && store.buildChoices.agent == "codex")

    // From an idea.
    try await store.startBuild(BuildRequest(source: .idea("idea-1"), projectID: "p-ide", agent: "", note: ""), askID: BastionID.make())
    guard case .startBuild(let idea)? = host.commands.last else { return }
    #expect(idea.ideaID == "idea-1" && idea.xPostID.isEmpty)

    // A refusal comes back with the host's words, and the list does not change.
    host.answer = { _ in a1803_error(.notFound, "This post is not on the host.") }
    let count = store.asks.count
    await #expect(throws: IdeasError.refused("This post is not on the host.")) {
        try await store.startBuild(BuildRequest(source: .xPost("9"), projectID: "p-ide", agent: "claude", note: ""), askID: BastionID.make())
    }
    #expect(store.asks.count == count)
    #expect(BuildItSheet.reason(IdeasError.refused("This post is not on the host.")) == "This post is not on the host.")
    #expect(BuildItSheet.reason(ConnectionError.stopped) == "Your Mac is not connected.")
}

@MainActor @Test func a1803_whatBuildItOffers() {
    var work = PhoneXSample.work
    var folder = BNProject()
    folder.projectID = "p-notes"
    folder.name = "aaa notes"
    folder.kind = .folder
    work.projects.append(folder)
    let choices = BuildItChoices.of(work, host: "Home Mac", ready: true, lastProject: "p-gone", lastAgent: "codex")
    #expect(choices.projects.map(\.name) == ["blend", "fitfight", "glossary", "ide", "tie-break"], "git projects only, by name")
    #expect(choices.agents.map(\.name) == ["Claude Code", "Codex", "OpenCode"], "the default first")
    #expect(choices.project == "p-blend", "a project the host lost is not picked")
    #expect(choices.agent == "codex")
    #expect(choices.host == "Home Mac" && choices.ready)
    let bare = BuildItChoices.of(WorkState(), host: "", ready: false, lastProject: nil, lastAgent: nil)
    #expect(bare.projects.isEmpty && bare.project.isEmpty)
    #expect(bare.agents == [BuildChoice(id: "", name: "Default agent")] && bare.agent.isEmpty)
    #expect(BuildItSheet.trimmed("  \n Build the hook.\n ") == "Build the hook.")
}

// MARK: Asks

@MainActor @Test func a1803_theAsksList() {
    let sections = AskRow.sections(PhoneXSample.asks().reversed(), work: PhoneXSample.work, now: PhoneIdeasSample.now)
    #expect(sections.map(\.title) == ["Today", "Yesterday", "Previous 7 days"])
    #expect(sections.map { $0.rows.count } == [3, 1, 1])
    let rows = sections.flatMap(\.rows)
    #expect(rows.map(\.age) == ["1m", "35m", "2h", "23h", "2d"], "newest first")
    let starting = rows[0]
    #expect(starting.fromPost && starting.title == "@samrivera: Claude Code hooks can stop a git push before it happens.")
    #expect(starting.project == "ide" && starting.agent == "Claude Code" && starting.device == "iPhone")
    #expect(starting.state == .starting && starting.state.text == "Starting…" && !starting.opens)
    let review = rows[1]
    #expect(review.state == .started(workspace: "second-review") && review.state.text == "In second-review")
    #expect(review.opens && review.workspaceID == "w-review")
    let leagues = rows[2]
    #expect(!leagues.fromPost && leagues.agent == "Codex" && leagues.note.isEmpty && leagues.device == "Home Mac")
    let failed = rows[3]
    #expect(failed.state == .failed("The workspace was not ready after 10 minutes."))
    #expect(failed.state.text == "Failed: The workspace was not ready after 10 minutes." && !failed.opens)

    // A workspace the phone does not list, a project the host lost, the default agent.
    var ask = PhoneXSample.asks()[1]
    ask.workspaceID = "w-elsewhere"
    ask.projectID = "p-gone"
    ask.agent = ""
    let row = AskRow.sections([ask], work: PhoneXSample.work, now: PhoneIdeasSample.now)[0].rows[0]
    #expect(row.state == .started(workspace: "") && row.state.text == "Started" && row.opens)
    #expect(row.project == "A project no longer on your Mac" && row.agent == "Claude Code")

    var values = PhoneXSample.asksPage
    #expect(values.headSummary(.asks) == "5 asks · 1 starting")
    values.asks = []
    #expect(values.asksSummary == "No asks yet")
    #expect(AsksScreen.spoken(review) == "From a post on X, @lenaortiz_dev: We stopped merging what one agent wrote alone., in ide, with Claude Code, 35m, In second-review, note: A second agent reviews each diff before the merge, as in this post. Start with its prompt.")
}

@MainActor @Test func a1803_theAsksPageLinkAndItsNotes() async {
    let host = A1803Host()
    let store = a1803_store(host)
    var values = PhoneIdeasSample.values()
    store.fill(&values, now: PhoneIdeasSample.now)
    #expect(values.asksRequest == 0)
    store.showAsks()
    store.fill(&values, now: PhoneIdeasSample.now)
    #expect(values.asksRequest == 1, "the link of Started in brings the Asks page")
    #expect(values.asksNote == .loading)
    #expect(IdeasNote.loading.text(.asks) == "Loading your asks…")
    #expect(IdeasNote.notConnected(host: "Home Mac").text(of: "posts") == "Posts kept on Home Mac show here when it is connected.")
    host.answer = { body in
        if case .listAsks = body { return a1803_error(.internal, "The store is busy.") }
        return A1803Host.samples(body)
    }
    await store.refresh()
    store.fill(&values, now: PhoneIdeasSample.now)
    #expect(values.asksNote == .failed("The store is busy."))
}

// MARK: Pictures and videos

@MainActor @Test func a1803_picturesComeFromTheHostElseFromX() async throws {
    let host = A1803Host()
    let chunk = 4
    let bytes = Data((0..<10).map { UInt8($0) })
    host.answer = { body in
        if case .readXMedia(let read) = body {
            var answer = PWXMediaChunk()
            answer.mediaKey = read.mediaKey
            answer.offset = read.offset
            answer.totalBytes = UInt64(bytes.count)
            answer.data = bytes.subdata(in: Int(read.offset)..<min(bytes.count, Int(read.offset) + chunk))
            return .xMediaChunk(answer)
        }
        if case .listXPosts = body {
            var page = PhoneXSample.page()
            // The photo of Yuki is not downloaded yet.
            page.posts[2].media[0].state = "waiting"
            return .xPosts(page)
        }
        return A1803Host.samples(body)
    }
    let fetched = A1803Fetched()
    let store = a1803_store(host, fetched: fetched)
    await store.refreshPosts()

    // A photo the host has: read in chunks.
    let carousel = XPictureID.media("3_2123790100000000001")
    await store.pictures.load(carousel, .large)
    #expect(host.names.filter { $0.hasPrefix("read_x_media") } == [
        "read_x_media 3_2123790100000000001 0", "read_x_media 3_2123790100000000001 4", "read_x_media 3_2123790100000000001 8",
    ])
    // The bytes are no image: the tile says it could not be loaded.
    #expect(store.tile(carousel, width: 1200, height: 900, .large).failed)

    // The still of a video: the preview file of the host.
    await store.pictures.load(XPictureID.preview("13_2124118290011223344"), .thumb)
    #expect(host.names.last == "read_x_media 13_2124118290011223344 8 preview")

    // One the host does not have, the photo of an author, and a quoted photo: from X.
    await store.pictures.load(XPictureID.media("3_2124160430001112223"), .thumb)
    let avatar = try #require(store.posts.first?.content.avatarURL)
    await store.pictures.load(XPictureID.avatar(avatar), .thumb)
    await store.pictures.load(XPictureID.media("3_2123699990000000042"), .thumb)
    #expect(await fetched.urls.map(\.absoluteString) == [
        "https://pbs.twimg.com/media/3_2124160430001112223.jpg",
        "https://pbs.twimg.com/profile_images/44556677/samrivera_400x400.jpg",
        "https://pbs.twimg.com/media/3_2123699990000000042.jpg",
    ])

    // The host fails: X's address then.
    host.ready = false
    await store.pictures.load(XPictureID.media("3_2123790100000000002"), .thumb)
    #expect(await fetched.urls.last?.absoluteString == "https://pbs.twimg.com/media/3_2123790100000000002.jpg")

    // Only X's media are read from the network.
    await #expect(throws: XMediaError.notX) { try await XStore.download(URL(string: "https://example.com/a.jpg")!) }
    await #expect(throws: XMediaError.notX) { try await XStore.download(URL(string: "http://pbs.twimg.com/a.jpg")!) }
}

@MainActor @Test func a1803_aVideoOfTheHostIsWrittenToAFile() async throws {
    let host = A1803Host()
    let bytes = Data((0..<2_000).map { UInt8($0 % 251) })
    host.answer = { body in
        guard case .readXMedia(let read) = body else { return A1803Host.samples(body) }
        var answer = PWXMediaChunk()
        answer.totalBytes = UInt64(bytes.count)
        answer.data = bytes.subdata(in: Int(read.offset)..<min(bytes.count, Int(read.offset) + 700))
        return .xMediaChunk(answer)
    }
    let store = a1803_store(host)
    let key = "13_a1803\(UInt32.random(in: 0...UInt32.max))"
    let file = try await store.videoFile(key)
    defer { try? FileManager.default.removeItem(at: file) }
    #expect(try Data(contentsOf: file) == bytes)
    #expect(file.lastPathComponent == "\(key).mp4")
    #expect(host.names.count == 3)
    // Kept for the run: not read again.
    _ = try await store.videoFile(key)
    #expect(host.names.count == 3)
    // A key that is not one of X's is never a path.
    await #expect(throws: XMediaError.unknown) { try await store.videoFile("../hosts") }
    // A refusal leaves no file behind.
    host.answer = { _ in a1803_error(.notFound, "This media is not on the host.") }
    await #expect(throws: IdeasError.refused("This media is not on the host.")) { try await store.videoFile(key + "b") }
    #expect(!FileManager.default.fileExists(atPath: file.deletingLastPathComponent().appendingPathComponent("\(key)b.part").path))
}

@MainActor @Test func a1803_theActionsOfTheTabAndOfAPost() async throws {
    let host = A1803Host()
    host.answer = { body in
        if case .startBuild(let start) = body {
            var ask = BNAsk()
            ask.askID = start.askID
            ask.state = "starting"
            return .ask(ask)
        }
        return A1803Host.samples(body)
    }
    let store = a1803_store(host)
    var actions = IdeasActions.none
    store.fill(&actions)
    await actions.refreshAsks()
    #expect(host.names == ["list_asks"])
    try await actions.startBuild(BuildRequest(source: .idea("i"), projectID: "p-ide", agent: "claude", note: ""), "a1")
    #expect(host.names.last == "start_build" && store.asks.first?.askID == "a1")

    var backs = 0
    let post = store.postActions(back: { backs += 1 }, showAsks: { store.showAsks() })
    post.back()
    post.showAsks()
    #expect(backs == 1 && store.asksRequest == 1)
    try await post.startBuild(BuildRequest(source: .xPost("p"), projectID: "p-ide", agent: "claude", note: ""), "a2")
    #expect(store.asks.first?.askID == "a2")
    #expect(post.fullTile(IdeaPhotoTile(id: "media|k", width: 3, height: 2)) == IdeaPhotoTile(id: "media|k", width: 3, height: 2))
    #expect(XStore.postGone == "This post is not on this phone any more. Pull the list of ideas to refresh it.")
}

// MARK: The data of the host is not trusted

@MainActor @Test func a1803_onlyXsMediaAddressesLoadOrPlay() async throws {
    for good in ["https://pbs.twimg.com/media/a.jpg", "https://video.twimg.com/amplify_video/1/vid/a.mp4", "HTTPS://PBS.TWIMG.COM/media/a.jpg"] {
        #expect(XMediaAddress.allowed(URL(string: good)) != nil, "\(good)")
    }
    for bad in [
        "http://pbs.twimg.com/media/a.jpg", "https://evil.example/a.jpg", "https://pbs.twimg.com.evil.example/a.jpg",
        "https://user@pbs.twimg.com/a.jpg", "https://pbs.twimg.com:8443/a.jpg", "file:///etc/hosts", "javascript:alert(1)",
    ] {
        #expect(XMediaAddress.allowed(URL(string: bad)) == nil, "\(bad)")
    }
    #expect(XMediaAddress.allowed(nil) == nil)

    // A post whose addresses are not X's: nothing is read from them.
    let json = ##"{"data": {"id": "77", "author_id": "1", "text": "Look", "attachments": {"media_keys": ["3_bad", "13_bad"]}}, "includes": {"users": [{"id": "1", "name": "Eve", "username": "eve", "profile_image_url": "https://evil.example/eve_normal.jpg"}], "media": [{"media_key": "3_bad", "type": "photo", "url": "https://evil.example/a.jpg", "width": 10, "height": 10}, {"media_key": "13_bad", "type": "video", "preview_image_url": "http://pbs.twimg.com/p.jpg", "width": 16, "height": 9, "variants": [{"content_type": "video/mp4", "bit_rate": 1, "url": "https://evil.example/v.mp4"}]}]}}"##
    let host = A1803Host()
    host.answer = { body in
        guard case .listXPosts = body else { return A1803Host.samples(body) }
        var post = PWXPost()
        post.postID = "77"
        post.json = json
        post.seq = 1
        post.media = ["3_bad", "13_bad"].map { key in
            var medium = PWXMedia()
            medium.mediaKey = key
            medium.state = "waiting"
            return medium
        }
        var page = PWXPosts()
        page.posts = [post]
        return .xPosts(page)
    }
    let fetched = A1803Fetched()
    let store = a1803_store(host, fetched: fetched)
    await store.refreshPosts()
    let content = try #require(store.posts.first?.content)
    await store.pictures.load(XPictureID.avatar(try #require(content.avatarURL)), .thumb)
    await store.pictures.load(XPictureID.media("3_bad"), .thumb)
    await store.pictures.load(XPictureID.preview("13_bad"), .thumb)
    #expect(await fetched.urls.isEmpty)
    #expect(store.tile(XPictureID.media("3_bad"), width: 10, height: 10, .thumb).failed)
    // The video does not play from that address: the host's copy, or nothing.
    #expect(content.media[1].bestVideoURL != nil && XMediaAddress.allowed(content.media[1].bestVideoURL) == nil)
}

@MainActor @Test func a1803_theLinksOfAPostOpenOnlyThroughSafeLink() throws {
    let github = try #require(URL(string: "https://github.com/acme/hooks"))
    let plain = try #require(URL(string: "https://example.com/a"))
    let script = try #require(URL(string: "javascript:alert(1)"))
    let spoofed = try #require(URL(string: "https://x.com@evil.example/"))
    let mention = try #require(URL(string: "https://x.com/samrivera"))
    let segments: [XPostContent.Segment] = [
        .text("See "), .link(shown: "github.com/acme/hooks", url: github), .text(", "), .link(shown: "https://example.com/a", url: plain),
        .text(", "), .link(shown: "click me", url: script), .text(", "), .link(shown: "x.com", url: spoofed), .text(" by "),
        .mention("@samrivera", url: mention),
    ]
    let text = XPostText.attributed(segments)
    #expect(String(text.characters) == "See github.com/acme/hooks, https://example.com/a, click me, x.com by @samrivera")
    #expect(text.runs.compactMap(\.link) == [github, plain, mention], "a target SafeLink refuses is plain text")

    // A link whose text is its target opens; one whose text differs shows its target first.
    #expect(XPostText.tap(plain, in: segments) == .open(try #require(SafeLink(plain))))
    #expect(XPostText.tap(github, in: segments) == .confirm(try #require(SafeLink(github))))
    #expect(XPostText.tap(mention, in: segments) == .confirm(try #require(SafeLink(mention))))
    // Never what SafeLink refuses, nor an address that is not a link of the post.
    #expect(XPostText.tap(script, in: segments) == .ignore)
    #expect(XPostText.tap(spoofed, in: segments) == .ignore)
    #expect(XPostText.tap(try #require(URL(string: "https://elsewhere.example/")), in: segments) == .ignore)
}

@MainActor @Test func a1803_aTargetSharedByTwoPartsShowsFirstIfEitherReadsOtherwise() throws {
    let target = try #require(URL(string: "https://example.com/a"))
    let other = try #require(URL(string: "https://example.com/b"))
    let link = try #require(SafeLink(target))
    // The first part reads as its target, the second does not: the target shows first.
    let mixed: [XPostContent.Segment] = [
        .link(shown: "https://example.com/a", url: target), .text(" and "), .link(shown: "your bank", url: target),
        .text(" and "), .link(shown: "https://example.com/b", url: other),
    ]
    #expect(XPostText.tap(target, in: mixed) == .confirm(link))
    // In the other order too.
    let reversed: [XPostContent.Segment] = [.link(shown: "your bank", url: target), .text(" "), .link(shown: "https://example.com/a", url: target)]
    #expect(XPostText.tap(target, in: reversed) == .confirm(link))
    // Every part reads as its target: it opens.
    let plain: [XPostContent.Segment] = [.link(shown: "https://example.com/a", url: target), .text(" "), .link(shown: "https://example.com/a", url: target)]
    #expect(XPostText.tap(target, in: plain) == .open(link))
    #expect(XPostText.tap(other, in: mixed) == .open(try #require(SafeLink(other))))
}

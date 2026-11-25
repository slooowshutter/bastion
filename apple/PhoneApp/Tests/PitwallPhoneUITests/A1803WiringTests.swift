import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Card A1803, its wiring in the root (CONTRACTS-18.md 7): the Ideas tab of the
// app on the fixture host, over the real path of a connection: the posts and
// a sync with the connection, the values and the pictures of the tab, Build
// it to a workspace, and the screens that `--screen` draws.

@MainActor @Test func a1803_theFixtureHostHoldsPostsAndAsksOverTheRealPath() async throws {
    let keys = try FixtureHost.keys()
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { _ in FixtureDialer() }, hasTailnet: { true }, timing: phoneTestTiming)
    let (store, talk) = PhoneRoot.ideasParts(model: model, folder: temp.folder)
    model.start()

    // The connection becomes ready: the posts, a sync that brings three, the asks.
    await phoneEventually("the posts, the sync and the asks come with the connection") {
        store.x.list == .loaded && store.x.asksList == .loaded && store.x.account?.lastSyncNew == 3 && !store.x.syncing
    }
    var values = PhoneRoot.ideasValues(ideas: store, talk: talk, hosts: model.hosts, now: Date())
    #expect(values.posts.count == 8 && values.posts.first?.username == "samrivera")
    #expect(values.xLine == .newPosts(3) && values.folders.map(\.name) == ["Agents", "Design", "Infra"])
    #expect(values.asks.flatMap(\.rows).count == 5 && values.asksNote == nil)
    #expect(values.asks.flatMap(\.rows)[1].state == .started(workspace: "IDE rebuild"), "an ask opens a workspace of the host")
    #expect(values.build.projects.map(\.name) == ["fitfight", "pitwall"] && values.build.agents.map(\.name) == ["Claude Code", "Codex"])
    #expect(values.summary.contains("8 posts"))

    // A photo comes from the host; a video the host has no file of says so.
    let photo = XPictureID.media("3_2124160430001112223")
    await store.x.pictures.load(photo, .thumb)
    #expect(store.x.tile(photo, width: 1600, height: 1000, .thumb).picture != nil)
    await #expect(throws: IdeasError.refused("This media is not on the host.")) { try await store.x.videoFile("13_2124118290011223344") }

    // Build it: the ask answers at once, then starts in a new workspace.
    let askID = PitwallID.make()
    let ask = try await store.x.startBuild(
        BuildRequest(source: .xPost(PhoneXSample.videoPostID), projectID: "proj-fixture", agent: "claude", note: "Start with the prompt."),
        askID: askID)
    #expect(ask.state == "starting" && ask.sourceTitle == "@lenaortiz_dev: We stopped merging what one agent wrote alone.")
    #expect(try await store.x.startBuild(BuildRequest(source: .xPost(PhoneXSample.videoPostID), projectID: "proj-fixture", agent: "", note: ""), askID: askID).askID == askID, "a retry gets the stored ask")
    await store.x.refreshAsks()
    await phoneEventually("the ask started in its workspace") {
        let rows = PhoneRoot.ideasValues(ideas: store, talk: talk, hosts: model.hosts, now: Date()).asks.flatMap(\.rows)
        guard let first = rows.first, first.id == askID, case .started(let workspace) = first.state else { return false }
        return !workspace.isEmpty && first.opens
    }
    await #expect(throws: IdeasError.refused("This post is not on the host.")) {
        try await store.x.startBuild(BuildRequest(source: .xPost("1"), projectID: "proj-fixture", agent: "", note: ""), askID: PitwallID.make())
    }

    // The tab comes forward again: nothing new.
    await store.refreshAll()
    values = PhoneRoot.ideasValues(ideas: store, talk: talk, hosts: model.hosts, now: Date())
    #expect(values.xLine == .upToDate)
    await model.stop()
}

@MainActor @Test func a1803_theScreensOfTheShots() {
    #expect(PhoneScreen.ideasX.ideasSample?.posts.count == 8)
    #expect(PhoneScreen.asks.ideasSample?.page == .asks)
    #expect(PhoneScreen.xPostPhotos.xPostID == PhoneXSample.photosPostID && PhoneScreen.xPostVideo.xPostID == PhoneXSample.videoPostID)
    #expect(PhoneScreen.xPostQuote.xPostID == PhoneXSample.quotePostID && PhoneScreen.buildIt.xPostID == PhoneXSample.videoPostID)
    for screen in [PhoneScreen.xPostPhotos, .xPostVideo, .xPostQuote, .buildIt, .ideasX, .asks] {
        #expect(PhoneRoot.ideasScreen(for: ["--screen", screen.rawValue]) == screen, "\(screen) opens with --screen")
        #expect(PhoneRoot.path(for: ["--screen", screen.rawValue]).isEmpty)
    }
}

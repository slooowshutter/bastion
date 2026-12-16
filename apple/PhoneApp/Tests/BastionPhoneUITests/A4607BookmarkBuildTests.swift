import Foundation
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class Bookmark4607 {
    let lists = A1501Host()
    let builds = A1501Host()
    let record = BastionID.make()
    let mac = BastionID.make()
    let suite = "a4607." + BastionID.make()
    var page = PhoneXSample.page()
    var generation = 1

    var link: PhoneMachineLink.ID {
        .init(source: .init(recordID: record, hostID: mac, connection: ObjectIdentifier(builds), generation: generation),
              commandGeneration: generation, device: "phone", epoch: 1)
    }

    func load() async throws -> XStore {
        let defaults = try #require(UserDefaults(suiteName: suite))
        lists.answer = { [weak self] _ in self.map { .xPosts($0.page) } }
        builds.answer = { body in
            guard case .startBuild(let start) = body else { return nil }
            return .ask(.with {
                $0.askID = start.askID
                $0.state = "starting"
                $0.door = "x_post"
                $0.sourceID = start.xPostID
                $0.projectID = start.projectID
                $0.agent = start.agent
            })
        }
        var host = lists.seam
        host.work = { PhoneXSample.work }
        host.retryMachine = { [weak self] in self?.link }
        host.runReviewedBuild = { [weak self] current, start in
            guard let self, current == self.link else { throw ConnectionError.stopped }
            return try await self.builds.seam.run(.startBuild(start))
        }
        let store = XStore(host: host, defaults: defaults,
                           videos: FileManager.default.temporaryDirectory.appendingPathComponent(suite))
        store.selectHost(record)
        await store.refreshPosts()
        return store
    }

    func close() {
        lists.release()
        builds.release()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    func source(_ store: XStore, at index: Int = 0) -> BuildItSource {
        IdeasScreen.source(XPostRow.of(store.posts[index], folders: store.folders, now: PhoneIdeasSample.now))
    }

    func request(_ store: XStore, _ source: BuildItSource) -> BuildRequest? {
        let choices = store.buildChoices
        return BuildItSheet.request(source, choices: choices, review: choices.review,
                                    project: "p-ide", agent: "codex", note: "Reviewed")
    }
}

@MainActor @Test func a4607_onlyTheSameListedBookmarkStartsOnTheReviewedMac() async throws {
    let scene = Bookmark4607()
    defer { scene.close() }
    let store = try await scene.load()
    let source = scene.source(store)
    let request = try #require(scene.request(store, source))
    #expect(request.bookmark != nil)
    #expect(scene.builds.commands.isEmpty)
    scene.page.posts[0].json += " "
    await store.refreshPosts()
    await #expect(throws: IdeasError.self) { try await store.startBuild(request, askID: BastionID.make()) }
    #expect(scene.builds.commands.isEmpty && !store.buildChoices.rememberedProject)
    let reviewed = try #require(scene.request(store, source))
    let id = BastionID.make()
    let ask = try await store.startBuild(reviewed, askID: id)
    #expect(ask.askID == id && store.asks == [ask])
    try #require(scene.builds.commands.count == 1)
    guard case .startBuild(let start) = scene.builds.commands[0] else {
        Issue.record("Start used another command")
        return
    }
    #expect(start.xPostID == scene.page.posts[0].postID && start.askID == id)
    #expect(start.agent == "codex" && start.projectID == "p-ide" && start.note == "Reviewed")
    #expect(store.buildChoices.rememberedProject && scene.lists.commands.count == 2)
}

@MainActor @Test func a4607_aMarkCannotReplaceTheApprovedDocumentEvenIfItLooksTheSame() async throws {
    let scene = Bookmark4607()
    defer { scene.close() }
    let store = try await scene.load()
    let source = scene.source(store)
    let request = try #require(scene.request(store, source))
    scene.page.posts[0].json += " "
    let id = scene.page.posts[0].postID
    await store.mark(id, .read(true))
    #expect(scene.request(store, source) == nil)
    await #expect(throws: IdeasError.self) { try await store.startBuild(request, askID: BastionID.make()) }
    #expect(scene.builds.commands.isEmpty)
}

@MainActor @Test func a4607_omittedAmbiguousAndConflictingPostIDsCannotBeApproved() async throws {
    let scene = Bookmark4607()
    defer { scene.close() }
    let store = try await scene.load()
    let source = scene.source(store, at: 1)
    let request = try #require(scene.request(store, source))
    let old = scene.page.posts[1]
    scene.page.posts = [scene.page.posts[0]]
    scene.page.more = true
    await store.refreshPosts()
    #expect(store.post(old.postID) != nil)
    #expect(scene.request(store, source) == nil)
    await #expect(throws: IdeasError.self) { try await store.startBuild(request, askID: BastionID.make()) }
    scene.page.more = false
    scene.page.posts = [old, old]
    await store.refreshPosts()
    #expect(scene.request(store, source) == nil)
    var conflict = old
    conflict.postID = "other"
    scene.page.posts = [conflict]
    await store.refreshPosts()
    #expect(store.posts.isEmpty && scene.request(store, source) == nil)
    scene.page.posts = [old]
    await store.setFilter(XPostFilter(folderID: "unrelated"))
    #expect(scene.request(store, source) == nil)
    #expect(scene.builds.commands.isEmpty && !store.buildChoices.rememberedProject)
}

@MainActor @Test func a4607_refusesPendingListOfflineAccountChangeAndReconnection() async throws {
    let scene = Bookmark4607()
    defer { scene.close() }
    let store = try await scene.load()
    let source = scene.source(store)
    let request = try #require(scene.request(store, source))
    scene.lists.ready = false
    await #expect(throws: IdeasError.self) { try await store.startBuild(request, askID: BastionID.make()) }
    scene.lists.ready = true
    scene.lists.holds = { _ in true }
    let reload = Task { await store.refreshPosts() }
    await phoneEventually("waiting for this list") { scene.lists.waiting == 1 }
    await #expect(throws: IdeasError.self) { try await store.startBuild(request, askID: BastionID.make()) }
    scene.page.account.userID = "another"
    scene.lists.release()
    await reload.value
    await #expect(throws: IdeasError.self) { try await store.startBuild(request, askID: BastionID.make()) }
    let again = try #require(scene.request(store, source))
    scene.generation += 1
    #expect(scene.request(store, source) == nil)
    await #expect(throws: IdeasError.self) { try await store.startBuild(again, askID: BastionID.make()) }
    scene.page.account.signedIn = false
    await store.refreshPosts()
    #expect(scene.request(store, source) == nil)
    #expect(scene.builds.commands.isEmpty && !store.buildChoices.rememberedProject)
}

#if os(macOS)
@MainActor @Test func a4607_aMountedSheetCannotSendTwiceOrSaveAStaleReply() async throws {
    let scene = Bookmark4607()
    defer { scene.close() }
    let store = try await scene.load()
    scene.builds.holds = { _ in true }
    let sheet = BuildItSheet(source: scene.source(store), choices: store.buildChoices, start: { request, id in
        try await store.startBuild(request, askID: id)
    })
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    let start = try #require(a3012Nodes(view).first { $0.id == "build.start" })
    #expect(scene.builds.commands.isEmpty)
    try #require(start.press())
    _ = start.press()
    await phoneEventually("only one Start in progress") { scene.builds.waiting == 1 }
    scene.page.posts.removeFirst()
    await store.refreshPosts()
    scene.builds.release()
    await phoneEventually("the old receipt needs a manual check") {
        a3012Nodes(view).contains { $0.id == "build.error" }
    }
    #expect(scene.builds.commands.count == 1 && store.asks.isEmpty && !store.buildChoices.rememberedProject)
}
#endif

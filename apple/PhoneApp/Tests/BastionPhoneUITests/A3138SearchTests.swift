import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func searchIdeas(
    _ ideas: [PhoneIdea], _ query: String, filter: IdeasFilter = .all, posts: [XPostRow] = [], folder: String? = nil, more: Bool = false
) -> [String] {
    let sections = IdeasScreen.sections(ideas, pending: [], now: PhoneIdeasSample.now)
    return IdeasScreen.feed(sections: sections, posts: posts, filter: filter, folder: folder, morePosts: more, query: query)
        .flatMap(\.items).map(\.id)
}

@MainActor @Test func a3138_searchUsesTheFullTextInEachScopeAndClears() throws {
    let idea = PhoneIdea(
        ideaID: "older", title: "Résumé", body: "First line\nMore détails", summary: "Short\nCafé",
        transcript: "Owner: A second agent", source: "voice", createdMs: 1)
    let lena = try #require(PhoneXSample.list().posts.first { $0.username == "lenaortiz_dev" })
    let posts = [lena]
    for query in ["  RESUME\n", "more DETAILS", "CAFE", "SECOND AGENT"] {
        #expect(searchIdeas([idea], query, filter: .ideas, posts: posts, more: true) == ["idea.older"])
    }
    // The old idea is already available even though more bookmarks have yet to load.
    #expect(searchIdeas([idea], "second agent", posts: posts, more: true) == ["post." + lena.id, "idea.older"])
    for query in ["@LÉNAORTIZ_DEV", "Léna", "the DIFF"] {
        #expect(searchIdeas([idea], query, posts: posts) == ["post." + lena.id])
        #expect(searchIdeas([idea], query, filter: .x, posts: posts, folder: PhoneXSample.agents) == ["post." + lena.id])
        #expect(searchIdeas([idea], query, filter: .x, posts: posts, folder: PhoneXSample.design).isEmpty)
    }
    #expect(searchIdeas([idea], "resume", filter: .x, posts: posts).isEmpty)
    #expect(searchIdeas([idea], "xyz", posts: posts).isEmpty)
    #expect(searchIdeas([idea], " \n ", posts: posts, more: true) == ["post." + lena.id])
    #expect(searchIdeas([idea], "", posts: posts) == ["post." + lena.id, "idea.older"])
}

@MainActor @Test func a3138_transcriptsAppearOnlyWhenAvailableAndStayOnTheirMac() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1001Host()
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    let full = a1001_idea(a1001_sample().command)
    var listed = full
    listed.transcript = ""
    var page = BNIdeaList()
    page.ideas = [listed]
    host.answer = { body in
        switch body {
        case .listIdeas: return .ideas(page)
        case .readIdea: return .idea(full)
        default: return nil
        }
    }
    store.x.selectHost("first")
    await store.refresh()
    #expect(searchIdeas(store.all, "leagues").count == 1)
    #expect(searchIdeas(store.all, "Owner: hi").isEmpty)
    #expect(host.commands.count == 1)
    _ = try await store.read(full.ideaID)
    #expect(searchIdeas(store.all, "Owner: hi").count == 1)
    #expect(store.saved.first?.transcript == "")
    await store.refresh()
    #expect(searchIdeas(store.all, "Owner: hi").count == 1)
    #expect(host.commands.count == 3)

    host.holding = true
    let reading = Task { try await store.read(full.ideaID) }
    let refreshing = Task { await store.refresh() }
    await phoneEventually("delayed idea list and transcript") { host.commands.count == 5 }
    store.x.selectHost("second")
    #expect(store.all.isEmpty && store.list == .notLoaded)
    host.release()
    await #expect(throws: XStore.hostChanged) { try await reading.value }
    await refreshing.value
    #expect(store.all.isEmpty && store.list == .notLoaded)
    await store.refresh()
    #expect(searchIdeas(store.all, "leagues").count == 1)
    #expect(searchIdeas(store.all, "Owner: hi").isEmpty, "matching IDs on another Mac must not reuse the old transcript")
    #expect(host.commands.count == 6)
}

@MainActor @Test func a3138_pendingIdeasRemainSearchableOnAHostWithoutBookmarks() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let file = PendingIdeasFile(folder: temp.folder)
    let idea = a1001_sample()
    try file.write([idea])
    let host = A1803Host()
    host.answer = { body in
        if case .listXPosts = body { return a1803_error(.invalidArgument, "the command has no body") }
        return A1803Host.samples(body)
    }
    let store = IdeasStore(file: file, host: host.seam, x: a1803_store(host))
    await store.refresh()
    await store.x.refresh()
    #expect(store.x.line == .olderHost)
    #expect(searchIdeas(store.all, "owner: hi") == ["idea." + idea.ideaID])
    #expect(host.names == ["list_ideas", "list_x_posts"])
    #expect(IdeasScreen.searchNote(empty: false, more: false, filter: .all, olderHost: true) ==
        IdeasScreen.searchNote(empty: false, more: false, filter: .ideas))
    #expect(IdeasScreen.searchNote(empty: true, more: false, filter: .x, olderHost: true) == nil)
}

@MainActor @Test func a3138_pendingEditsReplaceResultsAndLateSavesDoNotMoveAcrossHosts() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1001Host()
    host.answer = { body in
        if case .listIdeas = body { return .ideas(BNIdeaList()) }
        return A1001Host.stores(body)
    }
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    store.x.selectHost("first")
    var idea = a1001_sample("Original")
    store.keep(talkIdea: a1001_idea(idea.command))
    #expect(searchIdeas(store.all, "Owner: hi").count == 1)
    host.holding = true
    idea.title = "Replacement"
    store.save(idea)
    await phoneEventually("save pending on the first Mac") { host.saves.count == 1 }
    #expect(searchIdeas(store.all, "Original").isEmpty)
    #expect(searchIdeas(store.all, "Replacement") == ["idea." + idea.ideaID])
    store.x.selectHost("second")
    host.release()
    await phoneEventually("the first Mac acknowledged the save") { store.pending.isEmpty }
    #expect(store.all.isEmpty)
    await store.refresh()
    #expect(store.list == .loaded && store.all.isEmpty)
}

@MainActor @Test func a3138_scopeLabelsDescribeLoadedResults() {
    #expect(XBookmarkSearch(text: .constant(""), filter: .all).label == "Search ideas and bookmarks")
    #expect(XBookmarkSearch(text: .constant(""), filter: .ideas).label == "Search ideas")
    #expect(XBookmarkSearch(text: .constant(""), filter: .x).label == "Search bookmarks")
    #expect(IdeasScreen.searchNote(empty: true, more: true, filter: .all) == "No matches in loaded ideas, transcripts or bookmarks.")
    #expect(IdeasScreen.searchNote(empty: false, more: true, filter: .all) == "Searching loaded ideas, transcripts and bookmarks only.")
    #expect(IdeasScreen.searchNote(empty: true, more: true, filter: .ideas) == "No matches in loaded ideas or transcripts.")
}

import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3156_loadedResultsUseDistinctRoutesAndNeverRequestOrMarkAnything() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1803Host()
    let fetched = A1803Fetched()
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam, x: a1803_store(host, fetched: fetched))
    let lena = try #require(PhoneXSample.list().posts.first { $0.username == "lenaortiz_dev" })
    let idea = a1001_sample("A second agent for résumé edits", id: lena.id, ms: 1)
    var listed = BNIdeaList()
    listed.ideas = [a1001_idea(idea.command)]
    host.answer = { body in
        if case .listIdeas = body { return .ideas(listed) }
        if case .listXPosts = body {
            var page = PhoneXSample.page()
            page.more = true
            return .xPosts(page)
        }
        return A1803Host.samples(body)
    }
    store.x.selectHost("office")
    await store.refresh()
    await store.x.refreshPosts()
    let before = store.x.posts
    let search = PhoneDrawerSearch.find(" SECOND aGENT\n", in: store)
    #expect(search.rows.map(\.id) == ["post." + lena.id, "idea." + lena.id])
    let postHit = try #require(search.rows.first)
    let ideaHit = try #require(search.rows.last)
    #expect(postHit.title == "We stopped merging what one agent wrote alone.")
    #expect(postHit.detail == "Lena Ortiz on X")
    #expect(ideaHit.title == idea.title && ideaHit.detail == idea.firstLine)
    #expect(ideaHit.spoken.hasPrefix("Idea, ") && postHit.spoken.hasPrefix("Bookmark, "))
    #expect(postHit.route(in: store) == .post(lena.id))
    #expect(ideaHit.route(in: store) == .idea(lena.id))
    #expect(PhoneDrawerSearch.find("resume", in: store).rows == [ideaHit])
    #expect(PhoneDrawerSearch.find("@LÉNAORTIZ_DEV", in: store).rows == [postHit])
    #expect(search.note == IdeasScreen.searchNote(empty: false, more: true, filter: .all))
    for query in ["", " \n "] {
        let cleared = PhoneDrawerSearch.find(query, in: store)
        #expect(cleared.rows.isEmpty && cleared.note == nil)
    }
    host.ready = false
    #expect(PhoneDrawerSearch.find("resume", in: store).note?.contains(IdeasValues.notUpToDate) == true)
    #expect(host.names == ["list_ideas", "list_x_posts"])
    #expect(store.x.posts == before)
    #expect(await fetched.urls.isEmpty)

    host.ready = true
    let answer = host.answer
    host.answer = { _ in nil }
    await store.refresh()
    #expect(PhoneDrawerSearch.find("resume", in: store).note?.contains(IdeasValues.notUpToDate) == true)
    host.answer = answer
    store.x.selectHost("home")
    #expect(PhoneDrawerSearch.find("agent", in: store).rows.isEmpty)
    await store.refresh()
    await store.x.refreshPosts()
    #expect(PhoneDrawerSearch.find("second agent", in: store).rows.count == 2)
    #expect(ideaHit.route(in: store) == nil && postHit.route(in: store) == nil)
}

@MainActor @Test func a3156_lateTapsAfterAnEditOrRemovalCannotOpenAnotherItem() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1803Host()
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam, x: a1803_store(host))
    var page = BNIdeaList()
    page.ideas = [a1001_idea(a1001_sample("Shared plans").command)]
    host.answer = { body in
        if case .listIdeas = body { return .ideas(page) }
        return A1803Host.samples(body)
    }
    await store.refresh()
    await store.x.refreshPosts()
    let post = try #require(PhoneDrawerSearch.find("Lena Ortiz", in: store).rows.first)
    let idea = try #require(PhoneDrawerSearch.find("Shared plans", in: store).rows.first)
    page.ideas[0].title = "New plans"
    host.answer = { body in
        if case .listIdeas = body { return .ideas(page) }
        if case .listXPosts = body { return .xPosts(BNXPosts()) }
        return A1803Host.samples(body)
    }
    await store.refresh()
    await store.x.refreshPosts()
    #expect(post.route(in: store) == nil && idea.route(in: store) == nil)
    #expect(PhoneDrawerSearch.find("New plans", in: store).rows.count == 1)
}

@MainActor @Test func a3156_pendingOnAnOlderHostAndLargeLists() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let file = PendingIdeasFile(folder: temp.folder)
    try file.write([a1001_sample("Offline note")])
    let host = A1803Host()
    var page = BNIdeaList()
    page.ideas = (1...500).map { a1001_idea(a1001_sample("Draft \($0)", ms: Int64($0)).command) }
    host.answer = { body in
        if case .listIdeas = body { return .ideas(page) }
        if case .listXPosts = body { return a1803_error(.invalidArgument, "the command has no body") }
        return nil
    }
    let store = IdeasStore(file: file, host: host.seam, x: a1803_store(host))
    let hit = try #require(PhoneDrawerSearch.find("owner: hi", in: store).rows.first)
    #expect(hit.detail.contains(IdeaRowView.pendingText))
    #expect(host.commands.isEmpty)
    await store.refresh()
    await store.x.refreshPosts()
    let found = PhoneDrawerSearch.find("Draft", in: store)
    #expect(found.rows.count == page.ideas.count)
    #expect(found.rows.first?.title == "Draft 500" && found.rows.last?.title == "Draft 1")
    #expect(found.note == IdeasScreen.searchNote(empty: false, more: false, filter: .ideas))
    #expect(PhoneDrawerSearch.find("Lena Ortiz", in: store).rows.isEmpty)
    #expect(host.names == ["list_ideas", "list_x_posts"])
}

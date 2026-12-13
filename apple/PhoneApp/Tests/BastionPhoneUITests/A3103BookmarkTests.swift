import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func bookmarkRequests(_ commands: [BNCommand.OneOf_Body]) -> [BNListXPosts] {
    commands.compactMap { body in
        if case .listXPosts(let command) = body { return command }
        return nil
    }
}

private func bookmarkPage(_ indices: [Int], more: Bool = false) -> BNXPosts {
    var page = PhoneXSample.page()
    page.posts = indices.map { page.posts[$0] }
    page.more = more
    return page
}

@MainActor private func delayedBookmarks(_ host: A1805SlowHost) -> XStore {
    XStore(host: host.seam, fetch: { _ in Data() }, videos: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
}

@MainActor @Test func a3103_folderCategoryAndUnreadTravelTogetherOnEveryPageAndRefresh() async throws {
    let host = A1803Host()
    let folder = PhoneXSample.design
    let filter = XPostFilter(folderID: folder, category: "Design", unread: true)
    #expect(XPostFilter(folderID: folder).isOn)
    host.answer = { body in
        guard case .listXPosts(let request) = body else { return A1803Host.samples(body) }
        var page = request.beforeSeq == 0 ? bookmarkPage([2], more: true) : bookmarkPage([3])
        page.posts[0].category = "design"
        page.account.signedIn = false
        return .xPosts(page)
    }
    let store = a1803_store(host)
    var actions = IdeasActions.none
    store.fill(&actions)
    await actions.filterPosts(filter)
    let cursor = try #require(store.posts.first?.seq)
    await actions.morePosts()
    await store.refresh()
    let commands = bookmarkRequests(host.commands)
    #expect(commands.map(\.beforeSeq) == [0, cursor, 0])
    #expect(commands.allSatisfy { $0.folderID == folder && $0.category == filter.category && $0.unread })
    #expect(store.posts.map(\.seq) == bookmarkPage([2, 3]).posts.map(\.seq))
    #expect(!host.names.contains("sync_x"))

    var values = IdeasValues(host: .home, hostMuted: false, sections: [], note: nil, talk: .idle)
    store.fill(&values, now: PhoneIdeasSample.now)
    #expect(values.folder == folder && values.postFilter == filter)
    await actions.filterPosts(filter)
    #expect(bookmarkRequests(host.commands).count == commands.count)
    var anyFolder = filter
    anyFolder.folderID = ""
    await actions.filterPosts(anyFolder)
    let allFolders = try #require(bookmarkRequests(host.commands).last)
    #expect(allFolders.folderID.isEmpty && allFolders.unread && allFolders.category == "Design" && allFolders.beforeSeq == 0)
    await actions.filterPosts(XPostFilter())
    let all = try #require(bookmarkRequests(host.commands).last)
    #expect(all.folderID.isEmpty && !all.unread && all.category.isEmpty)
}

@MainActor @Test func a3103_aFastSwitchBackToTheSameFolderIgnoresBothOlderReplies() async {
    let host = A1805SlowHost()
    let store = delayedBookmarks(host)
    let filter = XPostFilter(folderID: PhoneXSample.design)
    let initial = Task { await store.setFilter(filter) }
    await phoneEventually("first folder request") { host.waiting.count == 1 }
    let other = Task { await store.setFilter(XPostFilter(folderID: PhoneXSample.agents)) }
    await phoneEventually("other folder request") { host.waiting.count == 2 }
    let current = Task { await store.setFilter(filter) }
    await phoneEventually("current folder request") { host.waiting.count == 3 }
    host.answer(2, .xPosts(bookmarkPage([2, 3])))
    await current.value
    host.fail(1, ConnectionError.stopped)
    host.answer(0, .xPosts(bookmarkPage([3], more: true)))
    await other.value
    await initial.value
    #expect(store.posts.map(\.seq) == bookmarkPage([2, 3]).posts.map(\.seq))
    #expect(store.list == .loaded && !store.more && store.filter == filter)
    #expect(host.asked.count == 3)
}

@MainActor @Test func a3103_olderPageCannotMoveTheCursorOfARefreshedFolder() async {
    let host = A1805SlowHost()
    let store = delayedBookmarks(host)
    let initial = Task { await store.setFilter(XPostFilter(folderID: PhoneXSample.design)) }
    await phoneEventually("first page") { host.waiting.count == 1 }
    host.answer(0, .xPosts(bookmarkPage([2], more: true)))
    await initial.value
    let older = Task { await store.loadMore() }
    await phoneEventually("older page") { host.waiting.count == 1 }
    let refresh = Task { await store.refreshPosts() }
    await phoneEventually("new top page") { host.waiting.count == 2 }
    host.answer(1, .xPosts(bookmarkPage([2], more: true)))
    await refresh.value
    host.answer(0, .xPosts(bookmarkPage([3])))
    await older.value
    #expect(store.posts.count == 1 && store.more && !store.loadingMore)
    let retry = Task { await store.loadMore() }
    await phoneEventually("current older page") { host.waiting.count == 1 }
    let requests = bookmarkRequests(host.asked)
    #expect(requests.last?.folderID == PhoneXSample.design)
    #expect(requests.last?.beforeSeq == store.posts.last?.seq)
    host.answer(0, .xPosts(bookmarkPage([3])))
    await retry.value
    #expect(store.posts.count == 2 && !store.more)
}

@MainActor @Test func a3103_cancelledPaginationKeepsItsCursorWithoutAnError() async {
    let host = A1805SlowHost()
    let store = delayedBookmarks(host)
    let initial = Task { await store.refreshPosts() }
    await phoneEventually("first page") { host.waiting.count == 1 }
    host.answer(0, .xPosts(bookmarkPage([2], more: true)))
    await initial.value
    let older = Task { await store.loadMore() }
    await phoneEventually("older page") { host.waiting.count == 1 }
    older.cancel()
    host.fail(0, CancellationError())
    await older.value
    #expect(store.moreFailure == nil && store.more && !store.loadingMore)
    let retry = Task { await store.loadMore() }
    await phoneEventually("older posts can be requested again") { host.waiting.count == 1 }
    #expect(bookmarkRequests(host.asked).last?.beforeSeq == store.posts.last?.seq)
    host.answer(0, .xPosts(bookmarkPage([3])))
    await retry.value
    #expect(store.posts.count == 2 && !store.more)
}

@MainActor @Test func a3103_disjointRefreshFillsTheGapAboveAnExhaustedFolder() async {
    let host = A1803Host()
    let filter = XPostFilter(folderID: PhoneXSample.design, category: "Design", unread: true)
    var pages = [
        bookmarkPage([6, 7]), bookmarkPage([0, 1, 2], more: true),
        bookmarkPage([3, 4, 5], more: true), bookmarkPage([6, 7]),
    ]
    host.answer = { body in
        guard case .listXPosts = body, !pages.isEmpty else { return nil }
        var page = pages.removeFirst()
        for i in page.posts.indices {
            page.posts[i].folderIds = [filter.folderID]
            page.posts[i].category = filter.category
            page.posts[i].readMs = 0
        }
        return .xPosts(page)
    }
    let store = a1803_store(host)
    await store.setFilter(filter)
    #expect(store.posts.map(\.seq) == [102, 101] && !store.more)
    await store.refreshPosts()
    #expect(store.posts.map(\.seq) == [108, 107, 106, 102, 101])
    var values = IdeasValues(host: .home, hostMuted: false, sections: [], note: nil, talk: .idle)
    store.fill(&values, now: PhoneIdeasSample.now)
    #expect(!values.posts.contains { $0.matches("@claramendes") })
    #expect(IdeasScreen.searchNote(empty: true, more: store.more) == "No matches in loaded bookmarks.")
    await store.loadMore()
    #expect(store.posts.map(\.seq) == PhoneXSample.page().posts.map(\.seq))
    store.fill(&values, now: PhoneIdeasSample.now)
    #expect(values.posts.contains { $0.matches("@claramendes") })
    await store.loadMore()
    #expect(!store.more && store.posts.allSatisfy(filter.keeps))
    #expect(store.posts.map(\.seq) == PhoneXSample.page().posts.map(\.seq))
    let requests = bookmarkRequests(host.commands)
    #expect(requests.map(\.beforeSeq) == [0, 0, 106, 103])
    #expect(requests.allSatisfy { $0.folderID == filter.folderID && $0.category == filter.category && $0.unread })
}

@MainActor @Test func a3103_switchingHostsClearsTheFolderAndDropsStaleActions() async throws {
    let host = A1803Host()
    let store = a1803_store(host)
    store.selectHost("first")
    var actions = IdeasActions.none
    store.fill(&actions)
    let filter = XPostFilter(folderID: PhoneXSample.agents)
    await actions.filterPosts(filter)
    store.selectHost("first")
    #expect(store.filter == filter)
    store.selectHost("second")
    #expect(!store.filter.isOn && store.posts.isEmpty && store.folders.isEmpty && store.account == nil)
    await actions.filterPosts(filter)
    #expect(host.commands.count == 1)
    await store.refreshPosts()
    let request = try #require(bookmarkRequests(host.commands).last)
    #expect(request.folderID.isEmpty && request.beforeSeq == 0)
}

@MainActor @Test func a3103_oldListAndViewerCannotMarkOrBuildOnANewMac() async throws {
    let host = A1803Host()
    host.answer = { body in
        if case .markXPost = body {
            var page = bookmarkPage([0])
            page.posts[0].category = "Current"
            return .xPosts(page)
        }
        return A1803Host.samples(body)
    }
    let store = a1803_store(host)
    store.selectHost("first")
    await store.refreshPosts()
    let id = try #require(store.posts.first?.id)
    var list = IdeasActions.none
    store.fill(&list)
    let viewer = store.postActions(back: {}, showAsks: {})

    // Both hosts know the same post, so looking it up by ID alone is insufficient.
    store.selectHost("second")
    await store.refreshPosts()
    list.markPost(id, .read(true))
    viewer.mark(id, .category("Old"))
    let request = BuildRequest(source: .xPost(id), projectID: "p-ide", agent: "", note: "")
    await #expect(throws: XStore.hostChanged) { try await list.startBuild(request, BastionID.make()) }
    await #expect(throws: XStore.hostChanged) { try await viewer.startBuild(request, BastionID.make()) }
    store.postActions(back: {}, showAsks: {}).mark(id, .category("Current"))
    await phoneEventually("mark from the new viewer") { store.post(id)?.category == "Current" }
    let marks = host.commands.compactMap { body -> BNMarkXPost? in
        if case .markXPost(let mark) = body { return mark }
        return nil
    }
    #expect(marks.map(\.mark) == [.category("Current")])
    #expect(host.commands.count == 3 && store.asks.isEmpty)
}

@MainActor @Test func a3103_buildReplyFromThePreviousMacCannotPopulateAsks() async {
    let host = A1805SlowHost()
    let store = delayedBookmarks(host)
    store.selectHost("first")
    let viewer = store.postActions(back: {}, showAsks: {})
    let request = BuildRequest(source: .xPost(PhoneXSample.videoPostID), projectID: "p-ide", agent: "", note: "")
    let pending = Task { try await viewer.startBuild(request, BastionID.make()) }
    await phoneEventually("build reached the first Mac") { host.waiting.count == 1 }
    store.selectHost("second")
    host.answer(0, .ask(BNAsk()))
    await #expect(throws: XStore.hostChanged) { try await pending.value }
    #expect(store.asks.isEmpty && host.asked.count == 1)
}

@MainActor @Test func a3103_searchIsLocalAndOlderBookmarksStayReachableAfterAMiss() async throws {
    let host = A1803Host()
    host.answer = { body in
        guard case .listXPosts(let command) = body else { return nil }
        return .xPosts(command.beforeSeq == 0 ? bookmarkPage([0], more: true) : bookmarkPage([1]))
    }
    let store = a1803_store(host)
    var actions = IdeasActions.none
    store.fill(&actions)
    await actions.filterPosts(XPostFilter(folderID: PhoneXSample.agents))
    var values = IdeasValues(host: .home, hostMuted: false, sections: [], note: nil, talk: .idle)
    store.fill(&values, now: PhoneIdeasSample.now)
    func found(_ query: String, filter: IdeasFilter = .x) -> [IdeasItem] {
        IdeasScreen.feed(sections: [], posts: values.posts, filter: filter, folder: values.folder, morePosts: values.morePosts, query: query)
            .flatMap(\.items)
    }
    #expect(found("@lenaortiz_dev").isEmpty)
    #expect(IdeasScreen.searchNote(empty: true, more: values.morePosts) == "No matches in loaded bookmarks.")
    #expect(IdeasScreen.searchNote(empty: false, more: values.morePosts) == "Searching loaded bookmarks only.")
    #expect(host.names == ["list_x_posts"])
    await actions.morePosts()
    store.fill(&values, now: PhoneIdeasSample.now)
    let lena = try #require(values.posts.first { $0.username == "lenaortiz_dev" })
    for query in ["SECOND AGENT", "Léna Ortiz", "@LENAORTIZ_DEV", "ortiz_dev"] {
        #expect(found(query) == [.post(lena)])
    }
    #expect(found("unknown bookmark").isEmpty && !values.morePosts)
    #expect(IdeasScreen.searchNote(empty: true, more: values.morePosts) == "No matching bookmarks.")
    #expect(IdeasScreen.searchNote(empty: false, more: values.morePosts) == nil)
    values.folder = PhoneXSample.design
    #expect(found("").isEmpty)
    #expect(found("unknown bookmark", filter: .all).count == values.posts.count)
    #expect(host.commands.count == 2)
}

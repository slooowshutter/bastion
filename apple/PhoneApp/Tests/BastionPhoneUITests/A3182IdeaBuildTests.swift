import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@Test func a3182_swipeOnlyRevealsAndCancellationClearsTheDrag() {
    var drag = IdeaBuildDrag()
    let width = PhoneTheme.X.swipeButton
    drag.move(-width)
    #expect(!drag.reveals(speed: 0))
    drag.move(width / 3)
    #expect(!drag.reveals(speed: 0))
    drag.move(width * 3)
    #expect(drag.offset == width && drag.reveals(speed: 0))
    drag.settle(false)
    #expect(drag.offset == 0 && drag.start == nil && !drag.reveals(speed: width))
    drag.move(width)
    drag.settle(true)
    drag.move(-width)
    #expect(!drag.reveals(speed: 0))
    drag.invalidate()
    drag.move(width * 3)
    #expect(drag.offset == 0 && !drag.reveals(speed: width))
    drag.settle(false)
    drag.move(width)
    #expect(drag.reveals(speed: 0))
}

@MainActor @Test func a3182_xTotalIsIndependentOfPageFilterAndLastSync() async throws {
    let host = A1803Host()
    let x = a1803_store(host)
    let now = PhoneIdeasSample.now
    var page = PhoneXSample.page(now: now)
    page.account.postCount = 40
    page.posts = Array(page.posts.prefix(1))
    host.answer = { _ in .xPosts(page) }
    var values = PhoneIdeasSample.values()
    await x.refreshPosts()
    x.fill(&values, now: now)
    let facts = try #require(values.bookmarks)
    #expect(facts.title == "40 bookmarks from X")
    #expect(facts.synced == now.addingTimeInterval(-12 * 60))
    #expect(values.posts.count == 1)
    page.posts = []
    await x.setFilter(XPostFilter(unread: true))
    x.fill(&values, now: now)
    #expect(values.bookmarks == facts && values.posts.isEmpty)
    page.account.lastSyncMs = 0
    await x.refreshPosts()
    x.fill(&values, now: now)
    #expect(values.bookmarks?.total == 40 && values.bookmarks?.synced == nil)
    page.account.lastSyncMs = PhoneIdea.milliseconds(now.addingTimeInterval(60))
    page.account.postCount = 1
    await x.refreshPosts()
    x.fill(&values, now: now)
    #expect(values.bookmarks?.title == "1 bookmark from X" && values.bookmarks?.synced == nil)
}

@MainActor @Test func a3182_aDisconnectedOrUnknownAccountDoesNotShowOldSyncFacts() async {
    let host = A1803Host()
    let x = a1803_store(host)
    var page = PhoneXSample.page()
    var values = PhoneIdeasSample.values()
    host.answer = { _ in .xPosts(page) }
    await x.refreshPosts()
    func shown() -> Bool {
        x.fill(&values, now: PhoneIdeasSample.now)
        return values.bookmarks != nil
    }
    #expect(shown())
    host.ready = false
    #expect(!shown())
    host.ready = true
    x.connected()
    #expect(!shown())
    page.account.signedIn = false
    await x.refreshPosts()
    #expect(!shown())
    page.account.signedIn = true
    await x.refreshPosts()
    #expect(shown())
    page.clearAccount()
    await x.refreshPosts()
    #expect(!shown())
    host.answer = { _ in a1803_error(.invalidArgument, "This command needs protocol 2.") }
    await x.refreshPosts()
    #expect(!shown() && values.xLine == .olderHost)
    x.selectHost("office")
    #expect(!shown())
}

@MainActor @Test func a3182_buildReviewUsesTheSwipedIdeaAndRejectsChangedOrPendingIdeas() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1803Host()
    let x = a1803_store(host)
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam, x: x)
    var idea = BNIdea()
    idea.ideaID = PhoneIdeasSample.leaguesID
    idea.title = "Weekly leagues"
    var account = PhoneXSample.account()
    host.answer = { command in
        if case .listIdeas = command {
            var list = BNIdeaList()
            list.ideas = [idea]
            return .ideas(list)
        }
        if case .listXPosts = command {
            var page = PhoneXSample.page()
            page.account = account
            return .xPosts(page)
        }
        return nil
    }
    await store.refresh()
    await x.refreshPosts()
    var values = PhoneIdeasSample.values(ideas: store.all)
    x.fill(&values, now: PhoneIdeasSample.now)
    let row = try #require(values.sections.first?.rows.first)
    let target = try #require(IdeaBuildTarget(row, values: values, filter: .ideas, query: "leagues"))
    #expect(target.source == .idea(id: idea.ideaID, title: idea.title))
    #expect(store.canBuildIdea(target))
    #expect(!target.matches(.all, query: "leagues", request: values.filterRequest))
    #expect(!target.matches(.ideas, query: "week", request: values.filterRequest))
    #expect(!target.matches(.ideas, query: "leagues", request: values.filterRequest.next(.ideas)))
    #expect(IdeaBuildTarget(row, values: values, filter: .ideas, query: "absent") == nil)
    #expect(IdeaBuildTarget(row, values: values, filter: .x, query: "") == nil)
    var pending = row
    pending.pending = true
    #expect(IdeaBuildTarget(pending, values: values, filter: .ideas, query: "") == nil)
    values.note = .failed("Could not reload ideas.")
    #expect(IdeaBuildTarget(row, values: values, filter: .ideas, query: "") == nil)
    values.note = nil
    var request = BuildRequest(source: .idea(idea.ideaID), projectID: values.build.project, agent: values.build.agent, note: "")
    #expect(store.canBuildIdea(target, request: request))
    request.source = .xPost(idea.ideaID)
    #expect(!store.canBuildIdea(target, request: request))
    request.source = target.source.command
    request.projectID = "missing"
    #expect(!store.canBuildIdea(target, request: request))
    idea.body = "Changed since the swipe"
    await store.refresh()
    #expect(!store.canBuildIdea(target))
    idea.body = ""
    await store.refresh()
    #expect(store.canBuildIdea(target))
    account.userID = "another"
    await x.refreshPosts()
    #expect(!store.canBuildIdea(target))
    x.fill(&values, now: PhoneIdeasSample.now)
    let current = try #require(IdeaBuildTarget(row, values: values, filter: .all, query: ""))
    #expect(store.canBuildIdea(current))
    await x.setFilter(XPostFilter(unread: true))
    #expect(!store.canBuildIdea(current))
    await x.setFilter(XPostFilter())
    #expect(!store.canBuildIdea(current))
    x.fill(&values, now: PhoneIdeasSample.now)
    let previous = try #require(IdeaBuildTarget(row, values: values, filter: .all, query: ""))
    x.selectHost("other")
    await store.refresh()
    #expect(!store.canBuildIdea(previous))
    #expect(!host.names.contains("start_build"))
}

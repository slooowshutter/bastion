import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// Card A1805 (CONTRACTS-18.md 11.5): the owner's marks of a post on the
// iPhone. The dot and the label from the values; each control sends the
// right command; the answer replaces the post and the counts; the filters
// send their fields; the post that leaves the filter stays; a refusal puts
// the mark back; the swipe actions' values; the fixture host as the engine.

private let sam = "2124171199002345472"
private let lena = "2124118306529101824"

private func a1805_category(_ name: String, _ count: UInt32, unread: UInt32) -> BNXCategory {
    var category = BNXCategory()
    category.name = name
    category.count = count
    category.unread = unread
    return category
}

/// The sample page with marks: Sam's post read, in "To try"; Lena's in
/// "To try", not read.
private func a1805_page() -> BNXPosts {
    var page = PhoneXSample.page()
    page.posts[0].readMs = 1_000
    page.posts[0].category = "To try"
    page.posts[1].category = "To try"
    page.categories = [a1805_category("To try", 2, unread: 1)]
    page.unread = 7
    return page
}

/// The answer of a host to `mark`: the post as it is now, with the counts
/// a host would give.
private func a1805_answer(_ mark: BNMarkXPost, categories: [BNXCategory], unread: UInt32) -> BNCommandResult.OneOf_Result {
    var answer = a1805_page()
    var post = answer.posts.first { $0.postID == mark.postID } ?? BNXPost()
    switch mark.mark {
    case .read(let read)?: post.readMs = read ? 5_000 : 0
    case .category(let name)?: post.category = name
    case nil: break
    }
    answer.posts = [post]
    answer.categories = categories
    answer.unread = unread
    return .xPosts(answer)
}

@MainActor private func a1805_marks(_ host: A1803Host) -> [BNMarkXPost] {
    host.commands.compactMap {
        if case .markXPost(let mark) = $0 { return mark }
        return nil
    }
}

@MainActor private func a1805_lists(_ host: A1803Host) -> [BNListXPosts] {
    host.commands.compactMap {
        if case .listXPosts(let list) = $0 { return list }
        return nil
    }
}

/// A host whose list is `a1805_page()` and which takes every mark.
@MainActor private func a1805_host() -> A1803Host {
    let host = A1803Host()
    host.answer = { body in
        switch body {
        case .listXPosts: return .xPosts(a1805_page())
        case .markXPost(let mark): return a1805_answer(mark, categories: [a1805_category("To try", 3, unread: 2)], unread: 6)
        default: return A1803Host.samples(body)
        }
    }
    return host
}

// MARK: The values

@MainActor @Test func a1805_theDotAndTheLabelFromTheValues() throws {
    let posts = a1805_page().posts.compactMap(PhoneXPost.init)
    let (read, unread) = (posts[0], posts[1])
    #expect(read.isRead && read.readMs == 1_000 && read.category == "To try")
    #expect(!unread.isRead && unread.category == "To try" && posts[2].category.isEmpty)

    let rows = posts.map { XPostRow.of($0, folders: PhoneXSample.phoneFolders, now: PhoneIdeasSample.now) }
    #expect(!rows[0].unread && rows[0].category == "To try", "read: no dot, its label")
    #expect(rows[1].unread && rows[1].category == "To try", "not read: the dot")
    #expect(rows[2].unread && rows[2].category.isEmpty && rows[2].failure == nil)
    #expect(XPostRowView.spokenMarks(rows[1]) == "Unread, category To try")
    #expect(XPostRowView.spokenMarks(rows[0]) == "category To try")
    let failed = XPostRow.of(posts[0], folders: [], now: PhoneIdeasSample.now, failure: "Not marked as unread. Home Mac is not connected.")
    #expect(failed.failure == "Not marked as unread. Home Mac is not connected.")
    // The words of A1803 stay as they were: the marks are said after them.
    #expect(XPostRowView.spoken(rows[1]).hasPrefix("Post on X by Lena Ortiz, verified"))

    let categories = [PhoneXCategory(name: "To try", count: 2, unread: 1)]
    let screen = XPostValues.of(read, folders: PhoneXSample.phoneFolders, now: PhoneIdeasSample.now, categories: categories, failure: "No.")
    #expect(screen.isRead && screen.category == "To try" && screen.categories == categories && screen.failure == "No.")
    #expect(!XPostValues.of(unread, folders: [], now: PhoneIdeasSample.now).isRead)
}

@Test func a1805_theSwipeActionsValues() {
    let row = XPostRow(
        id: "1", savedMs: 0, section: "Today", name: "Sam", username: "sam", verified: false, date: "1h", text: "", avatar: nil, thumb: nil,
        thumbKind: nil, mediaCount: 0, quoting: nil, folders: [], folderIDs: [], link: URL(string: "https://x.com/sam/status/1")!, unread: true)
    #expect(XSwipeAction.leading(row) == XSwipeAction(title: "Read", symbol: "envelope.open.fill", mark: .read(true)))
    var read = row
    read.unread = false
    #expect(XSwipeAction.leading(read) == XSwipeAction(title: "Unread", symbol: "envelope.badge.fill", mark: .read(false)))
    #expect(XSwipeAction.trailing == XSwipeAction(title: "Category", symbol: "tag.fill", mark: nil), "a menu, not a mark")
    #expect(XMarkWords.toggle(unread: true) == "Mark as Read" && XMarkWords.toggle(unread: false) == "Mark as Unread")
}

@Test func a1805_theItemsOfTheCategoryMenu() {
    let categories = [PhoneXCategory(name: "Design system", count: 2, unread: 1), PhoneXCategory(name: "To try", count: 3, unread: 3)]
    let none = XCategoryItem.items(current: "", categories: categories)
    #expect(none.map(\.title) == ["None", "Design system", "To try", "New category…"])
    #expect(none.map(\.category) == ["", "Design system", "To try", nil])
    #expect(none.map(\.checked) == [true, false, false, false])
    // Its case ignored, as the host matches them.
    #expect(XCategoryItem.items(current: "to TRY", categories: categories).map(\.checked) == [false, false, true, false])
    // A new category whose answer is on its way is offered, checked.
    let fresh = XCategoryItem.items(current: "Later", categories: categories)
    #expect(fresh.map(\.title) == ["None", "Design system", "To try", "Later", "New category…"] && fresh[3].checked)
    #expect(Set(fresh.map(\.id)).count == fresh.count)
}

@Test func a1805_aNewCategoryIsCheckedAsTheHostChecksIt() {
    #expect(XCategoryName.trimmed("  To try \n") == "To try")
    #expect(XCategoryName.problem(String(repeating: "a", count: Limits.xCategoryMaxBytes)) == nil)
    #expect(XCategoryName.problem(String(repeating: "a", count: Limits.xCategoryMaxBytes + 1)) == "This category is too long.")
    // Bytes, not characters: 22 "é" are 44 bytes, 33 are 66.
    #expect(XCategoryName.problem(String(repeating: "é", count: 33)) == "This category is too long.")
    #expect(XCategoryName.problem("To\ttry") == "A category is one line of text.")
    #expect(XCategoryName.problem("Code 👩‍💻") == nil, "a joiner inside an emoji is no control character")
    #expect(XCategoryName.same("Design System", "design system") && !XCategoryName.same("Design", "Design system"))
}

@Test func a1805_theWordsOfAFailureAndOfAnEmptyList() {
    #expect(XMarkWords.failed(.read(true), reason: "Home Mac is not connected.") == "Not marked as read. Home Mac is not connected.")
    #expect(XMarkWords.failed(.read(false), reason: "R.") == "Not marked as unread. R.")
    #expect(XMarkWords.failed(.category("A"), reason: "R.") == "The category did not change. R.")
    #expect(IdeasScreen.noPostsText(folder: nil, filter: XPostFilter()) == IdeasScreen.noPosts)
    #expect(IdeasScreen.noPostsText(folder: "f", filter: XPostFilter()) == IdeasScreen.noPostsInFolder)
    #expect(IdeasScreen.noPostsText(folder: "f", filter: XPostFilter(unread: true)) == "No unread posts.")
    #expect(IdeasScreen.noPostsText(folder: nil, filter: XPostFilter(category: "To try")) == "No post is in this category yet.")
}

// MARK: The store

@MainActor @Test func a1805_eachControlSendsTheRightCommand() async {
    let host = a1805_host()
    let store = a1803_store(host)
    await store.refreshPosts()

    await store.mark(lena, .read(true))
    await store.mark(sam, .read(false))
    await store.mark(lena, .category("Later"))
    await store.mark(lena, .category(""))
    #expect(a1805_marks(host).map(\.postID) == [lena, sam, lena, lena])
    #expect(a1805_marks(host).map(\.mark) == [.read(true), .read(false), .category("Later"), .category("")])

    // The swipes, the long press and the post's bar call the same marks.
    var actions = IdeasActions.none
    store.fill(&actions)
    actions.markPost(sam, .read(true))
    await phoneEventually("the action of the row sends its mark") { a1805_marks(host).count == 5 }
    #expect(a1805_marks(host).last?.mark == .read(true) && a1805_marks(host).last?.postID == sam)
    let post = store.postActions(back: {}, showAsks: {})
    post.mark(lena, .category("To try"))
    await phoneEventually("the action of the post sends its mark") { a1805_marks(host).count == 6 }
    #expect(a1805_marks(host).last?.mark == .category("To try"))
}

@MainActor @Test func a1805_theAnswerReplacesThePostAndTheCounts() async throws {
    let host = A1803Host()
    host.answer = { body in
        switch body {
        case .listXPosts: return .xPosts(a1805_page())
        case .markXPost(let mark):
            var answer = BNXPosts()
            var post = a1805_page().posts[1]
            post.readMs = 7_000
            // The JSON never changes: the phone keeps what it read of it.
            post.json = "{}"
            post.postID = mark.postID
            answer.posts = [post]
            answer.folders = PhoneXSample.folders
            answer.categories = [a1805_category("Reference", 1, unread: 0), a1805_category("To try", 2, unread: 0)]
            answer.unread = 5
            answer.account = PhoneXSample.account()
            return .xPosts(answer)
        default: return A1803Host.samples(body)
        }
    }
    let store = a1803_store(host)
    await store.refreshPosts()
    #expect(store.unread == 7 && store.categories == [PhoneXCategory(name: "To try", count: 2, unread: 1)])
    let content = try #require(store.post(lena)).content

    await store.mark(lena, .read(true))
    let marked = try #require(store.post(lena))
    #expect(marked.readMs == 7_000, "the host's time, not the phone's")
    #expect(marked.content == content, "the content read before stays")
    #expect(store.unread == 5)
    #expect(store.categories.map(\.name) == ["Reference", "To try"] && store.categories.map(\.unread) == [0, 0])
    #expect(store.posts.count == 8 && store.markFailures.isEmpty)

    var values = PhoneXSample.list()
    store.fill(&values, now: PhoneIdeasSample.now)
    #expect(values.unreadPosts == 5 && values.categories.map(\.name) == ["Reference", "To try"] && values.postFilter == XPostFilter())
    #expect(values.posts.first { $0.id == lena }?.unread == false)
    #expect(store.values(ofPost: lena, now: PhoneIdeasSample.now)?.categories.count == 2)
}

@MainActor @Test func a1805_aMarkShowsAtOnce() async {
    let host = A1805SlowHost()
    let store = XStore(host: host.seam, fetch: { _ in Data() }, videos: FileManager.default.temporaryDirectory.appendingPathComponent("a1805-\(UUID())"))
    let list = Task { await store.refreshPosts() }
    await phoneEventually("the list is asked") { host.waiting.count == 1 }
    host.answer(0, .xPosts(a1805_page()))
    await list.value

    // On the row before the host answers.
    let mark = Task { await store.mark(lena, .category("Later")) }
    await phoneEventually("the mark is sent") { host.waiting.count == 1 }
    #expect(store.post(lena)?.category == "Later")
    // The connection stops: the mark goes back, and says why.
    host.fail(0, ConnectionError.stopped)
    await mark.value
    #expect(store.post(lena)?.category == "To try")
    #expect(store.markFailures[lena] == "The category did not change. Home Mac is not connected.")
}

@MainActor @Test func a1805_aRefusalPutsTheMarkBackAndSaysWhy() async {
    let host = a1805_host()
    let store = a1803_store(host)
    await store.refreshPosts()
    host.answer = { body in
        if case .markXPost = body { return a1803_error(.notFound, "This post is not on this Mac.") }
        return .xPosts(a1805_page())
    }
    await store.mark(sam, .read(false))
    #expect(store.post(sam)?.readMs == 1_000, "back to read, with its time")
    #expect(store.markFailures[sam] == "Not marked as unread. This post is not on this Mac.")
    var values = IdeasValues(host: PhoneMachine.home, hostMuted: false, sections: [], note: nil, talk: .idle)
    store.fill(&values, now: PhoneIdeasSample.now)
    #expect(values.posts.first { $0.id == sam }?.failure == "Not marked as unread. This post is not on this Mac.")
    #expect(store.values(ofPost: sam, now: PhoneIdeasSample.now)?.failure == "Not marked as unread. This post is not on this Mac.")

    // The next mark of the post takes the line away; so does the next read of the list.
    host.answer = { body in
        if case .markXPost(let mark) = body { return a1805_answer(mark, categories: [], unread: 8) }
        return .xPosts(a1805_page())
    }
    await store.mark(sam, .read(false))
    #expect(store.markFailures[sam] == nil && store.post(sam)?.isRead == false)

    // An older host knows no mark.
    host.answer = { body in
        if case .markXPost = body { return a1803_error(.invalidArgument, "the command has no body") }
        return .xPosts(a1805_page())
    }
    await store.mark(lena, .read(true))
    #expect(store.post(lena)?.isRead == false)
    #expect(store.markFailures[lena] == "Not marked as read. Your Mac runs an older Bastion. Update it to mark posts.")
    await store.refreshPosts()
    #expect(store.markFailures.isEmpty)

    // A host that is not connected gets nothing; the post says why.
    host.ready = false
    let sent = host.commands.count
    await store.mark(lena, .category("Later"))
    #expect(host.commands.count == sent && store.post(lena)?.category == "To try")
    #expect(store.markFailures[lena] == "The category did not change. Home Mac is not connected.")
}

@MainActor @Test func a1805_aNewCategoryIsRefusedAtOnceOrTakesTheSpellingInUse() async {
    let host = a1805_host()
    let store = a1803_store(host)
    await store.refreshPosts()

    await store.mark(lena, .category(String(repeating: "x", count: Limits.xCategoryMaxBytes + 1)))
    #expect(a1805_marks(host).isEmpty, "refused before it is sent")
    #expect(store.markFailures[lena] == "The category did not change. This category is too long.")
    #expect(store.post(lena)?.category == "To try")
    await store.mark(lena, .category("A\u{7}"))
    #expect(a1805_marks(host).isEmpty && store.markFailures[lena] == "The category did not change. A category is one line of text.")

    // Trimmed, and a category in use keeps its spelling.
    await store.mark(sam, .category("  to TRY \n"))
    #expect(a1805_marks(host).last?.mark == .category("To try"))
    await store.mark(sam, .category(" Later "))
    #expect(a1805_marks(host).last?.mark == .category("Later"))
}

@MainActor @Test func a1805_theFiltersSendTheirFields() async {
    let host = A1803Host()
    host.answer = { body in
        if case .listXPosts(let list) = body {
            var page = a1805_page()
            page.posts = page.posts.filter {
                (list.beforeSeq == 0 || $0.seq < list.beforeSeq) && (!list.unread || $0.readMs == 0)
                    && (list.category.isEmpty || XCategoryName.same($0.category, list.category))
            }
            // Pages of three.
            page.more = page.posts.count > 3
            page.posts = Array(page.posts.prefix(3))
            return .xPosts(page)
        }
        return A1803Host.samples(body)
    }
    let store = a1803_store(host)
    await store.refreshPosts()
    #expect(a1805_lists(host).last?.unread == false && a1805_lists(host).last?.category == "")

    await store.setFilter(XPostFilter(unread: true))
    #expect(store.filter == XPostFilter(unread: true))
    #expect(a1805_lists(host).last?.unread == true && a1805_lists(host).last?.beforeSeq == 0)
    #expect(store.posts.allSatisfy { !$0.isRead } && store.posts.count == 3 && store.more)
    #expect(!store.posts.contains { $0.id == sam }, "the posts of the other filters went")

    // Older pages are asked with the same filters.
    await store.loadMore()
    let older = a1805_lists(host).last
    #expect(older?.beforeSeq != 0 && older?.unread == true && older?.category == "")

    await store.setFilter(XPostFilter(category: "to try", unread: true))
    #expect(a1805_lists(host).last?.category == "to try" && a1805_lists(host).last?.unread == true)
    #expect(store.posts.map(\.id) == [lena])

    // The same filters again: nothing is read.
    let asked = a1805_lists(host).count
    await store.setFilter(XPostFilter(category: "to try", unread: true))
    #expect(a1805_lists(host).count == asked)

    // The tab comes forward: the list is read with them, as the sync's.
    await store.refresh()
    #expect(a1805_lists(host).last?.category == "to try" && a1805_lists(host).last?.unread == true)

    // All filters off.
    await store.setFilter(XPostFilter())
    #expect(store.posts.count == 3 && a1805_lists(host).last?.unread == false && a1805_lists(host).last?.category == "")

    // The filter row's choice goes through the action of the tab.
    var actions = IdeasActions.none
    store.fill(&actions)
    await actions.filterPosts(XPostFilter(category: "To try"))
    #expect(store.filter.category == "To try" && a1805_lists(host).last?.category == "To try")
}

@MainActor @Test func a1805_thePostThatLeavesTheFilterStays() async {
    let host = A1803Host()
    var read: Set<String> = [sam]
    host.answer = { body in
        switch body {
        case .listXPosts(let list):
            var page = a1805_page()
            for index in page.posts.indices { page.posts[index].readMs = read.contains(page.posts[index].postID) ? 1_000 : 0 }
            page.posts = page.posts.filter { !list.unread || $0.readMs == 0 }
            return .xPosts(page)
        case .markXPost(let mark):
            read.insert(mark.postID)
            return a1805_answer(mark, categories: [], unread: UInt32(8 - read.count))
        default: return A1803Host.samples(body)
        }
    }
    let store = a1803_store(host)
    await store.setFilter(XPostFilter(unread: true))
    #expect(store.posts.count == 7 && store.post(lena) != nil)

    await store.mark(lena, .read(true))
    #expect(store.post(lena)?.isRead == true, "read now, still listed")
    var values = PhoneXSample.list()
    store.fill(&values, now: PhoneIdeasSample.now)
    let feed = IdeasScreen.feed(sections: [], posts: values.posts, filter: .x, folder: nil, morePosts: false)
    #expect(feed.flatMap(\.items).contains { $0.id == "post." + lena }, "nothing moves under the finger")
    #expect(values.unreadPosts == 6)

    // The next read of the list leaves it out.
    await store.refreshPosts()
    #expect(store.post(lena) == nil && store.posts.count == 6)
}

@MainActor @Test func a1805_aFilterChangedOnTheWayReadsTheListAgain() async {
    let host = A1805SlowHost()
    let store = XStore(host: host.seam, fetch: { _ in Data() }, videos: FileManager.default.temporaryDirectory.appendingPathComponent("a1805-\(UUID())"))
    let first = Task { await store.refreshPosts() }
    await phoneEventually("the first list is asked") { host.waiting.count == 1 }
    // The owner picks Unread while the list is on its way.
    let second = Task { await store.setFilter(XPostFilter(unread: true)) }
    await phoneEventually("the filter is set") { store.filter.unread }
    host.answer(0, .xPosts(a1805_page()))
    await phoneEventually("the list is asked again with the filter") { host.waiting.count == 1 && host.asked.count == 2 }
    if case .listXPosts(let list)? = host.asked.last { #expect(list.unread) } else { Issue.record("no second list") }
    var unread = a1805_page()
    unread.posts = unread.posts.filter { $0.readMs == 0 }
    host.answer(0, .xPosts(unread))
    await first.value
    await second.value
    #expect(store.posts.count == 7 && store.list == .loaded, "the answer of the old filters was dropped")
}

@MainActor @Test func a1805_theNewestMarkOfAPostHolds() async {
    let host = A1805SlowHost()
    let store = XStore(host: host.seam, fetch: { _ in Data() }, videos: FileManager.default.temporaryDirectory.appendingPathComponent("a1805-\(UUID())"))
    let list = Task { await store.refreshPosts() }
    await phoneEventually("the list is asked") { host.waiting.count == 1 }
    host.answer(0, .xPosts(a1805_page()))
    await list.value

    // Read, then unread at once: the answer of the first does not undo the second.
    let first = Task { await store.mark(lena, .read(true)) }
    await phoneEventually("the first mark is sent") { host.waiting.count == 1 }
    let second = Task { await store.mark(lena, .read(false)) }
    await phoneEventually("the second mark is sent") { host.waiting.count == 2 }
    #expect(store.post(lena)?.isRead == false)
    var mark = BNMarkXPost()
    mark.postID = lena
    mark.read = true
    host.answer(0, a1805_answer(mark, categories: [], unread: 6))
    await first.value
    #expect(store.post(lena)?.isRead == false && store.unread == 6, "the counts come, the post keeps the newest mark")
    // The second is refused: the post goes back to what the first left.
    host.answer(0, a1803_error(.internal, "The store is busy."))
    await second.value
    #expect(store.post(lena)?.isRead == true)
    #expect(store.markFailures[lena] == "Not marked as unread. The store is busy.")
}

@MainActor @Test func a1805_overlappingMarksThatBothFailRollBackToConfirmed() async {
    let host = A1805SlowHost()
    let store = XStore(host: host.seam, fetch: { _ in Data() }, videos: FileManager.default.temporaryDirectory.appendingPathComponent("a1805-\(UUID())"))
    let list = Task { await store.refreshPosts() }
    await phoneEventually("the list is asked") { host.waiting.count == 1 }
    host.answer(0, .xPosts(a1805_page()))
    await list.value

    // Lena starts unread. Read then Unread both fail on disconnect: post stays unread.
    let first = Task { await store.mark(lena, .read(true)) }
    await phoneEventually("first mark sent") { host.waiting.count == 1 }
    let second = Task { await store.mark(lena, .read(false)) }
    await phoneEventually("second mark sent") { host.waiting.count == 2 }
    host.fail(0, ConnectionError.stopped)
    await first.value
    host.fail(0, ConnectionError.stopped)
    await second.value
    #expect(store.post(lena)?.isRead == false && store.post(lena)?.readMs == 0)
    #expect(store.markFailures[lena] == "Not marked as unread. Home Mac is not connected.")
}

@MainActor @Test func a1805_outOfOrderMarkRepliesKeepNewerHostCounts() async {
    let host = A1805SlowHost()
    let store = XStore(host: host.seam, fetch: { _ in Data() }, videos: FileManager.default.temporaryDirectory.appendingPathComponent("a1805-\(UUID())"))
    let list = Task { await store.refreshPosts() }
    await phoneEventually("the list is asked") { host.waiting.count == 1 }
    host.answer(0, .xPosts(a1805_page()))
    await list.value

    let first = Task { await store.mark(lena, .read(true)) }
    await phoneEventually("first mark sent") { host.waiting.count == 1 }
    let second = Task { await store.mark(sam, .read(false)) }
    await phoneEventually("second mark sent") { host.waiting.count == 2 }

    var secondMark = BNMarkXPost()
    secondMark.postID = sam
    secondMark.read = false
    host.answer(1, a1805_answer(secondMark, categories: [a1805_category("Later", 1, unread: 1)], unread: 7))
    await second.value
    #expect(store.unread == 7 && store.categories.map(\.name) == ["Later"])

    var firstMark = BNMarkXPost()
    firstMark.postID = lena
    firstMark.read = true
    host.answer(0, a1805_answer(firstMark, categories: [a1805_category("To try", 2, unread: 0)], unread: 6))
    await first.value
    #expect(store.unread == 7 && store.categories.map(\.name) == ["Later"], "stale reply does not overwrite newer host counts")
    #expect(store.post(lena)?.isRead == true && store.post(sam)?.isRead == false)
}

@MainActor @Test func a1805_overlappingReadAndCategoryMarksTrackEachKindSeparately() async {
    let host = A1805SlowHost()
    let store = XStore(host: host.seam, fetch: { _ in Data() }, videos: FileManager.default.temporaryDirectory.appendingPathComponent("a1805-\(UUID())"))
    let list = Task { await store.refreshPosts() }
    await phoneEventually("the list is asked") { host.waiting.count == 1 }
    host.answer(0, .xPosts(a1805_page()))
    await list.value

    // Read fails while Category succeeds (in order): read rolls back and reports its failure; category holds.
    let readFail = Task { await store.mark(lena, .read(true)) }
    await phoneEventually("read mark sent") { host.waiting.count == 1 }
    let catOk = Task { await store.mark(lena, .category("Later")) }
    await phoneEventually("category mark sent") { host.waiting.count == 2 }
    host.answer(0, a1803_error(.internal, "The store is busy."))
    await readFail.value
    #expect(store.post(lena)?.isRead == false && store.post(lena)?.category == "Later")
    #expect(store.markFailures[lena] == "Not marked as read. The store is busy.")

    var catMark = BNMarkXPost()
    catMark.postID = lena
    catMark.category = "Later"
    host.answer(0, a1805_answer(catMark, categories: [a1805_category("Later", 1, unread: 1)], unread: 7))
    await catOk.value
    #expect(store.post(lena)?.isRead == false && store.post(lena)?.category == "Later")
    #expect(store.markFailures[lena] == "Not marked as read. The store is busy.")

    // Category answers before Read: optimistic read stays until Read answers, and late Read does not clobber Category.
    let readOk = Task { await store.mark(lena, .read(true)) }
    await phoneEventually("read mark sent again") { host.waiting.count == 1 }
    let catSecond = Task { await store.mark(lena, .category("Design")) }
    await phoneEventually("category mark sent again") { host.waiting.count == 2 }

    var catAnswer = a1805_page()
    var catPost = catAnswer.posts[1]
    catPost.readMs = 0
    catPost.category = "Design"
    catAnswer.posts = [catPost]
    catAnswer.unread = 7
    host.answer(1, .xPosts(catAnswer))
    await catSecond.value
    #expect(store.post(lena)?.isRead == true && store.post(lena)?.category == "Design", "in-flight read stays")

    var readAnswer = a1805_page()
    var readPost = readAnswer.posts[1]
    readPost.readMs = 9_000
    readPost.category = "Later"
    readAnswer.posts = [readPost]
    readAnswer.unread = 6
    host.answer(0, .xPosts(readAnswer))
    await readOk.value
    #expect(store.post(lena)?.readMs == 9_000 && store.post(lena)?.category == "Design", "late read updates readMs without clobbering newer category")
    #expect(store.unread == 7, "stale read reply does not clobber newer unread count")
}

@MainActor @Test func a1805_olderPagesLosePostsMarkedOutOfTheFilterOnRefresh() async throws {
    let host = A1803Host()
    var read: Set<String> = [sam]
    host.answer = { body in
        switch body {
        case .listXPosts(let list):
            var page = a1805_page()
            for index in page.posts.indices { page.posts[index].readMs = read.contains(page.posts[index].postID) ? 1_000 : 0 }
            let filtered = page.posts.filter { (list.beforeSeq == 0 || $0.seq < list.beforeSeq) && (!list.unread || $0.readMs == 0) }
            page.more = filtered.count > 3
            page.posts = Array(filtered.prefix(3))
            return .xPosts(page)
        case .markXPost(let mark):
            read.insert(mark.postID)
            return a1805_answer(mark, categories: [], unread: UInt32(8 - read.count))
        default: return A1803Host.samples(body)
        }
    }
    let store = a1803_store(host)
    await store.setFilter(XPostFilter(unread: true))
    await store.loadMore()
    #expect(store.posts.count == 6)
    let olderID = try #require(store.posts.last?.id)

    await store.mark(olderID, .read(true))
    #expect(store.post(olderID)?.isRead == true, "stays until the next read of the list")

    await store.refreshPosts()
    #expect(store.post(olderID) == nil, "older-page post marked read is dropped on refresh")
    #expect(store.posts.count == 5)
}

/// A host that answers each command when the test says so.
@MainActor
final class A1805SlowHost {
    private(set) var asked: [BNCommand.OneOf_Body] = []
    private(set) var waiting: [CheckedContinuation<BNCommandResult, any Error>] = []

    var seam: IdeasHost {
        IdeasHost(
            run: { [self] body in
                asked.append(body)
                return try await withCheckedThrowingContinuation { waiting.append($0) }
            },
            isReady: { true }, name: { "Home Mac" }, wake: {})
    }

    func answer(_ index: Int, _ result: BNCommandResult.OneOf_Result) {
        var answered = BNCommandResult()
        answered.result = result
        waiting.remove(at: index).resume(returning: answered)
    }

    func fail(_ index: Int, _ error: any Error) {
        waiting.remove(at: index).resume(throwing: error)
    }
}

// MARK: The fixture host

@Test func a1805_theFixtureHostMarksAsTheEngine() async throws {
    let now = Date()
    let world = FixtureWorld(now: now)
    let all = await world.xPosts(beforeSeq: 0, folderID: "")
    #expect(all.posts.count == 8 && all.unread == 4, "both states in the pictures")
    #expect(all.categories.map(\.name) == ["Design system", "Reference", "To try"])
    #expect(all.categories.map(\.count) == [2, 2, 2] && all.categories.map(\.unread) == [1, 1, 2])
    #expect(await world.xPosts(beforeSeq: 0, folderID: "", unread: true).posts.allSatisfy { $0.readMs == 0 })
    #expect(await world.xPosts(beforeSeq: 0, folderID: "", category: "to TRY").posts.map(\.postID) == [sam, lena])
    let designUnread = await world.xPosts(beforeSeq: 0, folderID: PhoneXSample.design, category: "design system", unread: true)
    #expect(designUnread.posts.map(\.postID) == ["2123790123488317440"], "the filters with a folder")

    func mark(_ postID: String, _ kind: XMark?) async -> Result<BNXPosts, FixtureRefusal> {
        var mark = BNMarkXPost()
        mark.postID = postID
        mark.mark = kind
        return await world.markXPost(mark, now: now)
    }
    // Read keeps the time of a post read already; unread is 0.
    let readBefore = all.posts.first { $0.postID == "2124160442118455296" }?.readMs
    #expect(try await mark("2124160442118455296", .read(true)).get().posts.first?.readMs == readBefore)
    let lenaRead = try await mark(lena, .read(true)).get()
    #expect(lenaRead.posts.map(\.postID) == [lena] && lenaRead.posts.first?.readMs == PhoneIdea.milliseconds(now))
    #expect(lenaRead.unread == 3 && !lenaRead.more && lenaRead.folders.count == 3 && lenaRead.hasAccount)
    #expect(try await mark(lena, .read(false)).get().posts.first?.readMs == 0)
    // A category: trimmed, the spelling in use, empty for none.
    #expect(try await mark(lena, .category("  reference ")).get().posts.first?.category == "Reference")
    let fresh = await mark(sam, .category("Later"))
    #expect(try fresh.get().categories.map(\.name) == ["Design system", "Later", "Reference"])
    #expect(try await mark(sam, .category("")).get().posts.first?.category == "")
    // The refusals, in the engine's words.
    func refusal(_ result: Result<BNXPosts, FixtureRefusal>) -> String? {
        if case .failure(let refusal) = result { return refusal.message }
        return nil
    }
    #expect(refusal(await mark(sam, nil)) == "Say what to mark.")
    #expect(refusal(await mark("1", .read(true))) == "This post is not on this Mac.")
    #expect(refusal(await mark(sam, .category(String(repeating: "a", count: 65)))) == "This category is too long.")
    #expect(refusal(await mark(sam, .category("a\nb"))) == "A category is one line of text.")
}

@MainActor @Test func a1805_theMarksOverTheRealPath() async throws {
    let keys = try FixtureHost.keys()
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { _ in FixtureDialer() }, hasTailnet: { true }, timing: phoneTestTiming)
    let (store, talk) = PhoneRoot.ideasParts(model: model, folder: temp.folder)
    model.start()
    await phoneEventually("the posts and the sync come with the connection") {
        store.x.list == .loaded && store.x.asksList == .loaded && store.x.account?.lastSyncNew == 3 && !store.x.syncing
    }
    #expect(store.x.unread == 4 && store.x.categories.map(\.name) == ["Design system", "Reference", "To try"])

    await store.x.setFilter(XPostFilter(unread: true))
    #expect(store.x.posts.count == 4)
    await store.x.mark(lena, .read(true))
    #expect(store.x.post(lena)?.isRead == true && store.x.unread == 3 && store.x.posts.count == 4)
    await store.x.mark(lena, .category("design SYSTEM"))
    #expect(store.x.post(lena)?.category == "Design system")
    await store.x.mark(lena, .category(String(repeating: "a", count: 70)))
    #expect(store.x.markFailures[lena] == "The category did not change. This category is too long.")

    let values = PhoneRoot.ideasValues(ideas: store, talk: talk, hosts: model.hosts, now: Date())
    #expect(values.postFilter == XPostFilter(unread: true) && values.unreadPosts == 3)
    #expect(values.posts.first { $0.id == lena }.map { !$0.unread && $0.category == "Design system" } == true)
    await store.x.setFilter(XPostFilter())
    #expect(store.x.posts.count == 8)
    await model.stop()
}

// MARK: The screens

#if os(macOS)
@MainActor @Test func a1805_theScreensDraw() throws {
    var list = PhoneXSample.list(filter: .x)
    let marks: [String: (unread: Bool, category: String)] = [
        sam: (true, "To try"), lena: (true, "To try"), "2124160442118455296": (false, "Design system"),
    ]
    list.posts = list.posts.map { row in
        var row = row
        if let mark = marks[row.id] {
            row.unread = mark.unread
            row.category = mark.category
        }
        return row
    }
    list.posts[2].failure = "Not marked as read. Home Mac is not connected."
    list.categories = [PhoneXCategory(name: "Design system", count: 1, unread: 0), PhoneXCategory(name: "To try", count: 2, unread: 2)]
    list.unreadPosts = 2
    list.postFilter = XPostFilter(unread: true)
    var post = try #require(PhoneXSample.values(ofPost: PhoneXSample.photosPostID))
    post.category = "Design system"
    post.categories = list.categories
    post.failure = "The category did not change. This category is too long."
    let screens: [(String, AnyView)] = [
        ("the list with marks", AnyView(IdeasScreen(values: list).phoneTabBar(.ideas))),
        ("a post with marks", AnyView(XPostScreen(values: post, build: PhoneXSample.build))),
    ]
    for (name, screen) in screens {
        let png = try PhoneSnapshot.png(drawing: screen, dynamicTypeSize: .large)
        #expect(png.count > 50_000, "\(name) draws")
        _ = try PhoneSnapshot.png(drawing: screen, dynamicTypeSize: .accessibility1)
    }
}
#endif

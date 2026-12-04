import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A1804 (CONTRACTS-18.md 11.4): a post from X marked read or
// not, and filed in a category, on the Ideas page. The two hosts in memory
// of card A1802's tests (`A1802Hosts`), answered by hand: the dot and the
// label from the marks; each control sends its mark, at once on the page;
// the answer replaces the post, the categories and the counts; a failure
// puts the mark back and says why; the filters Unread and Category send
// their fields, as the folder menu does; a post that a mark takes out of
// the filter stays until the list is read again. Then the fixture's host,
// which marks as the engine does, and the pictures, into
// /tmp/a1804-shots.

private let a1804Shots = URL(fileURLWithPath: "/tmp/a1804-shots", isDirectory: true)

/// A post as a host lists it, with the owner's marks.
private func a1804Post(_ json: String, seq: Int64, readMs: Int64 = 0, category: String = "", folders: [String] = []) -> BNXPost {
    var post = a1802Post(json, savedMinutesAgo: 100 - seq, seq: seq, folders: folders)
    post.readMs = readMs
    post.category = category
    return post
}

private func a1804Category(_ name: String, _ count: UInt32, unread: UInt32) -> BNXCategory {
    var category = BNXCategory()
    category.name = name
    category.count = count
    category.unread = unread
    return category
}

/// A page of `x_posts` with the marks' counts of the whole host.
private func a1804Page(
    _ posts: [BNXPost], categories: [BNXCategory] = [], unread: UInt32 = 0, more: Bool = false, account: BNXAccount = a1802Account(signedIn: false)
) -> DashboardCommands.Answer {
    var page = BNXPosts()
    page.posts = posts
    page.categories = categories
    page.unread = unread
    page.more = more
    page.account = account
    return .success(.xPosts(page))
}

private func isMarkXPost(_ body: BNCommand.OneOf_Body) -> Bool { if case .markXPost = body { true } else { false } }

private extension A1802Hosts {
    var marks: [(hostID: String, value: BNMarkXPost)] { commands { if case .markXPost(let mark) = $0 { mark } else { nil } } }
}

/// The page read: `home` lists `posts` with its counts, `work` nothing.
@MainActor
private func a1804Read(
    _ hosts: A1802Hosts, posts: [BNXPost], categories: [BNXCategory] = [], unread: UInt32 = 0, ideas: [BNIdea] = [], more: Bool = false
) throws -> (DashboardIdeas, DashboardX) {
    let model = a1802Model(hosts)
    let page = DashboardIdeas.of(model)
    let x = DashboardX.of(model)
    page.refresh()
    x.refresh()
    try hosts.answerLast("home", a1802Ideas(ideas), isListIdeasA1802)
    try hosts.answerLast("work", a1802Ideas([]), isListIdeasA1802)
    try hosts.answerLast("home", a1804Page(posts, categories: categories, unread: unread, more: more), isListXPosts)
    try hosts.answerLast("work", a1804Page([]), isListXPosts)
    return (page, x)
}

private let a1804Text = "2124171199002345472"
private let a1804Photo = "2124160442118455296"
private let a1804Long = "2124050001112223334"
private let a1804Video = "2124099901234567890"

private func home(_ id: String) -> DashboardRowKey { DashboardRowKey(hostID: "home", id: id) }

// MARK: - The row

@MainActor @Test func a1804_aRowHasTheDotWhileNotReadAndItsCategoryAsALabel() throws {
    let hosts = A1802Hosts()
    let (_, x) = try a1804Read(
        hosts,
        posts: [
            a1804Post(XFixtures.text, seq: 3), a1804Post(XFixtures.onePhoto, seq: 2, readMs: a1802NowMs - 60_000, category: "Design system"),
            a1804Post(XFixtures.longPost, seq: 1, category: "To\ntry"),
        ])
    let rows = x.rows
    #expect(rows.map(\.isRead) == [false, true, false], "the dot shows while a post is not read")
    #expect(rows[0].category == nil && rows[1].category == "Design system")
    // A name is drawn on one line, its controls as their marks (the engine refuses them; an old store may hold one).
    #expect(rows[2].category == PairSheetModel.shown("To\ntry") && rows[2].category?.contains("\n") == false)
    #expect(DashboardXWords.markButton(isRead: false) == "Mark as read" && DashboardXWords.markButton(isRead: true) == "Mark as unread")
    #expect(DashboardXWords.markItem(isRead: false) == "Mark as Read" && DashboardXWords.markItem(isRead: true) == "Mark as Unread")
}

// MARK: - The controls

@MainActor @Test func a1804_eachControlSendsItsMarkAndTheMarkShowsAtOnce() throws {
    let hosts = A1802Hosts()
    let (_, x) = try a1804Read(
        hosts, posts: [a1804Post(XFixtures.text, seq: 2), a1804Post(XFixtures.onePhoto, seq: 1, category: "To try")],
        categories: [a1804Category("To try", 1, unread: 1)], unread: 2)
    let key = home(a1804Text)

    // Mark as read: the other way each time.
    x.toggleRead(key)
    #expect(hosts.marks.last?.hostID == "home" && hosts.marks.last?.value.postID == a1804Text && hosts.marks.last?.value.mark == .read(true))
    #expect(x.row(key)?.isRead == true && x.row(key)?.post.readMs == a1802NowMs, "read at once, at the page's clock")
    x.toggleRead(key)
    #expect(hosts.marks.last?.value.mark == .read(false) && x.row(key)?.isRead == false)

    // A category of the menu, in the host's spelling whatever the case; None.
    x.mark(key, .category("  to TRY "))
    #expect(hosts.marks.last?.value.mark == .category("To try") && x.row(key)?.post.category == "To try")
    x.mark(key, .category(""))
    #expect(hosts.marks.last?.value.mark == .category("") && x.row(key)?.category == nil)

    // New category…: Return keeps it, trimmed; the field closes.
    x.naming = key
    #expect(x.keep(category: "  Research \n", for: key) == nil)
    #expect(x.naming == nil && hosts.marks.last?.value.mark == .category("Research") && x.row(key)?.category == "Research")
    // A name the engine would refuse stays in the field, in the engine's words; nothing is sent.
    let sent = hosts.marks.count
    x.naming = key
    #expect(x.keep(category: String(repeating: "é", count: 33), for: key) == "This category is too long.")
    #expect(x.keep(category: "Read\tlater", for: key) == "A category is one line of text.")
    #expect(x.naming == key && hosts.marks.count == sent)
    // 64 bytes is the most it takes.
    #expect(DashboardXWords.refusal(String(repeating: "é", count: 32)) == nil && Limits.xCategoryMaxBytes == 64)
    // Nothing typed: nothing to keep.
    #expect(x.keep(category: "   ", for: key) == nil)
    #expect(x.naming == nil && hosts.marks.count == sent)
    // A post the lists do not hold is not marked.
    x.mark(home("not-listed"), .read(true))
    #expect(hosts.marks.count == sent)
}

@MainActor @Test func a1804_theAnswerReplacesThePostTheCategoriesAndTheCounts() throws {
    let hosts = A1802Hosts()
    let (page, x) = try a1804Read(
        hosts, posts: [a1804Post(XFixtures.text, seq: 2), a1804Post(XFixtures.onePhoto, seq: 1, category: "To try")],
        categories: [a1804Category("To try", 1, unread: 1)], unread: 2)
    let key = home(a1804Text)
    let content = try #require(x.row(key)?.content)
    #expect(x.unreadCount == 2 && x.categories == [a1804Category("To try", 1, unread: 1)])

    x.mark(key, .category("to try"))
    var answered = a1804Post(XFixtures.text, seq: 2, readMs: 0, category: "To try")
    answered.media = []
    try hosts.answerLast("home", a1804Page([answered], categories: [a1804Category("To try", 2, unread: 2)], unread: 2), isMarkXPost)
    #expect(x.row(key)?.post == answered, "the post as the host has it now")
    #expect(x.row(key)?.content == content, "its JSON is read once: it never changes")
    #expect(x.categories == [a1804Category("To try", 2, unread: 2)] && x.unreadCount == 2)

    x.toggleRead(key)
    answered.readMs = a1802NowMs - 5000
    try hosts.answerLast("home", a1804Page([answered], categories: [a1804Category("To try", 2, unread: 1)], unread: 1), isMarkXPost)
    #expect(x.row(key)?.post.readMs == a1802NowMs - 5000 && x.unreadCount == 1 && x.categories.first?.unread == 1)
    #expect(page.items.count == 2)

    // A failure puts back what its mark changed, and only that, and says why under the post.
    x.toggleRead(key)
    x.mark(key, .category("Later"))
    #expect(x.row(key)?.isRead == false && x.row(key)?.post.category == "Later")
    let reads = try #require(hosts.sent.firstIndex { if case .markXPost(let mark) = $0.command { mark.mark == .read(false) } else { false } })
    hosts.sent[reads].done(.failure(DashboardCommandFailure("This post is not on this Mac.")))
    #expect(x.row(key)?.post.readMs == a1802NowMs - 5000, "the read mark goes back")
    #expect(x.row(key)?.post.category == "Later", "the category on its way stays")
    #expect(x.markErrors[key] == "This post is not on this Mac.")
    #expect(DashboardXWords.notMarked("This post is not on this Mac.") == "This post was not marked: This post is not on this Mac.")
    try hosts.answerLast("home", .success(.ideas(BNIdeaList())), isMarkXPost)
    #expect(x.row(key)?.post.category == "To try" && x.markErrors[key] == DashboardCommandFailure.unexpected.text)
    // The next mark of the post starts anew; so does Refresh.
    x.toggleRead(key)
    #expect(x.markErrors[key] == nil)
    try hosts.answerLast("home", .failure(DashboardCommandFailure("Not connected.")), isMarkXPost)
    #expect(x.markErrors[key] == "Not connected.")
    x.refresh(again: true)
    #expect(x.markErrors.isEmpty)
}

// MARK: - The filters

@MainActor @Test func a1804_unreadAndCategorySendTheirFieldsAsTheFolderMenuDoes() throws {
    let hosts = A1802Hosts()
    let (page, x) = try a1804Read(
        hosts, posts: [a1804Post(XFixtures.text, seq: 2), a1804Post(XFixtures.onePhoto, seq: 1, readMs: 1, category: "To try")],
        categories: [a1804Category("To try", 4, unread: 3)], unread: 9, ideas: [a1802Idea("i-1", "An idea", minutesAgo: 30)], more: true)
    #expect(x.hasPosts && x.unreadCount == 9 && x.filter == DashboardXFilter())
    #expect(page.count(.ideas) == 1)

    // Unread: the lists of every host read again with it, from the newest, no sync; posts only.
    hosts.sent = []
    page.show(unread: true)
    #expect(page.kind == .x && x.filter.unread)
    #expect(hosts.lists.map(\.hostID) == ["home", "work"] && hosts.lists.allSatisfy { $0.value.unread && $0.value.category.isEmpty && $0.value.beforeSeq == 0 })
    #expect(hosts.syncs.isEmpty)
    try hosts.answerLast("home", a1804Page([a1804Post(XFixtures.text, seq: 2)], categories: [a1804Category("To try", 4, unread: 3)], unread: 9, more: true), isListXPosts)
    try hosts.answerLast("work", a1804Page([]), isListXPosts)
    #expect(page.items.map(\.id) == [.post(home(a1804Text))] && page.count(.ideas) == 0, "an idea has no mark")
    #expect(page.count(.x) == 9, "the posts not read, as the host counts them")

    // A category too: both fields.
    hosts.sent = []
    page.show(category: "To try")
    #expect(hosts.lists.count == 2 && hosts.lists.allSatisfy { $0.value.unread && $0.value.category == "To try" })
    try hosts.answerLast("home", a1804Page([a1804Post(XFixtures.longPost, seq: 1, category: "To try")], categories: [a1804Category("To try", 4, unread: 3)], unread: 9, more: true), isListXPosts)
    try hosts.answerLast("work", a1804Page([]), isListXPosts)
    #expect(page.count(.x) == 3, "the category's posts not read")
    // Older posts are read with both.
    hosts.sent = []
    x.readOlder()
    #expect(hosts.lists.map(\.hostID) == ["home"] && hosts.lists.first?.value.beforeSeq == 1)
    #expect(hosts.lists.first?.value.unread == true && hosts.lists.first?.value.category == "To try")

    // Unread off, then All: every post again, and the ideas.
    hosts.sent = []
    page.show(unread: false)
    #expect(page.kind == .x && hosts.lists.allSatisfy { !$0.value.unread && $0.value.category == "To try" })
    hosts.sent = []
    page.show(kind: .all)
    #expect(x.filter == DashboardXFilter() && hosts.lists.count == 2 && hosts.lists.allSatisfy { !$0.value.unread && $0.value.category.isEmpty })
    // The same filter again reads nothing.
    hosts.sent = []
    page.show(category: "")
    #expect(hosts.lists.isEmpty)
}

@MainActor @Test func a1804_theCategoriesOfEveryHostAreOneMenuWithTheirCounts() throws {
    let hosts = A1802Hosts()
    let model = a1802Model(hosts)
    let x = DashboardX.of(model)
    x.refresh()
    try hosts.answerLast(
        "home", a1804Page([a1804Post(XFixtures.text, seq: 1)], categories: [a1804Category("Design", 2, unread: 1), a1804Category("To try", 1, unread: 0)], unread: 4),
        isListXPosts)
    try hosts.answerLast("work", a1804Page([], categories: [a1804Category("to TRY", 3, unread: 2)], unread: 2), isListXPosts)
    // One category by its name, its case ignored, in the first host's spelling; the counts added.
    #expect(x.categories == [a1804Category("Design", 2, unread: 1), a1804Category("To try", 4, unread: 2)])
    #expect(x.unreadCount == 6)
    // A post's own menu holds the categories of its host.
    #expect(x.categoryNames(onHost: "work") == ["to TRY"])
    #expect(DashboardX.category("  TO TRY", among: x.categoryNames(onHost: "work")) == "to TRY")
}

@MainActor @Test func a1804_aPostThatAMarkTakesOutOfTheFilterStaysUntilTheListIsReadAgain() throws {
    let hosts = A1802Hosts()
    hosts.chips = [hosts.chips[0]]
    let model = a1802Model(hosts)
    let page = DashboardIdeas.of(model)
    let x = DashboardX.of(model)
    x.refresh()
    try hosts.answerLast("home", a1804Page([]), isListXPosts)
    page.show(unread: true)
    let unread = [a1804Post(XFixtures.text, seq: 4), a1804Post(XFixtures.onePhoto, seq: 3)]
    try hosts.answerLast("home", a1804Page(unread, unread: 4, more: true), isListXPosts)
    x.readOlder()
    try hosts.answerLast("home", a1804Page([a1804Post(XFixtures.video, seq: 2), a1804Post(XFixtures.longPost, seq: 1)], unread: 4, more: true), isListXPosts)
    #expect(page.items.count == 4)

    // Read, from the list of the posts not read: it stays where it is, without its dot.
    x.toggleRead(home(a1804Text))
    var read = unread[0]
    read.readMs = a1802NowMs
    try hosts.answerLast("home", a1804Page([read], unread: 3), isMarkXPost)
    #expect(page.items.map(\.id.key.id) == [a1804Text, a1804Photo, a1804Video, a1804Long], "nothing moves under the pointer")
    #expect(x.row(home(a1804Text))?.isRead == true)
    x.toggleRead(home(a1804Long))
    var long = a1804Post(XFixtures.longPost, seq: 1)
    long.readMs = a1802NowMs
    try hosts.answerLast("home", a1804Page([long], unread: 2), isMarkXPost)
    #expect(page.items.count == 4)

    // The next read of the list: the host leaves them out, and the older pages kept under it lose the one read too.
    x.refresh(again: true)
    try hosts.answerLast("home", a1804Page([unread[1]], unread: 2, more: true), isListXPosts)
    #expect(page.items.map(\.id.key.id) == [a1804Photo, a1804Video])
}

// MARK: - The fixture's host

@MainActor @Test func a1804_theFixturesHostMarksAPostAsTheEngineDoes() throws {
    let host = DashboardXSampleHost.fixture()
    let home = Fixture.workHostID
    func list(_ change: (inout BNListXPosts) -> Void = { _ in }) throws -> BNXPosts {
        var request = BNListXPosts()
        change(&request)
        guard case .success(.xPosts(let page))? = host.answer(.listXPosts(request), onHost: home) else { throw DashboardCommandFailure("no list") }
        return page
    }
    func mark(_ id: String, _ mark: BNMarkXPost.OneOf_Mark?) -> DashboardCommands.Answer? {
        var request = BNMarkXPost()
        request.postID = id
        request.mark = mark
        return host.answer(.markXPost(request), onHost: home)
    }
    _ = host.answer(.syncX(BNSyncX()), onHost: home)
    // Three posts read, four in three categories; the two the sync brought have no mark.
    let all = try list()
    #expect(all.posts.map { $0.readMs > 0 } == [false, false, true, false, true, true, false])
    #expect(all.posts.map(\.category) == ["", "", "Design system", "Fitfight", "To try", "", "To try"])
    #expect(all.unread == 4)
    #expect(all.categories == [a1804Category("Design system", 1, unread: 0), a1804Category("Fitfight", 1, unread: 1), a1804Category("To try", 2, unread: 1)])
    // The filters, alone, together and with a folder.
    #expect(try list { $0.unread = true }.posts.map(\.seq) == [7, 6, 4, 1])
    #expect(try list { $0.category = "to TRY" }.posts.map(\.seq) == [3, 1])
    #expect(try list { $0.category = "To try"; $0.unread = true }.posts.map(\.seq) == [1])
    #expect(try list { $0.folderID = "1590000000000000002"; $0.unread = true }.posts.map(\.seq) == [7, 4])

    // Read: now, or the time it was read already; not read: 0.
    guard case .success(.xPosts(let read))? = mark(a1804Text, .read(true)) else { Issue.record("no answer"); return }
    #expect(read.posts.map(\.postID) == [a1804Text] && read.posts.first?.readMs == DashboardSamples.nowMs)
    #expect(read.unread == 3 && !read.more && read.account.signedIn && read.folders.count == 3)
    guard case .success(.xPosts(let photo))? = mark(a1804Photo, .read(true)) else { Issue.record("no answer"); return }
    #expect(photo.posts.first?.readMs == all.posts[2].readMs, "a post read already keeps its time")
    guard case .success(.xPosts(let unread))? = mark(a1804Text, .read(false)) else { Issue.record("no answer"); return }
    #expect(unread.posts.first?.readMs == 0 && unread.unread == 4)

    // A category: trimmed, in the spelling of one in use; empty leaves it.
    guard case .success(.xPosts(let filed))? = mark(a1804Text, .category("  to TRY \n")) else { Issue.record("no answer"); return }
    #expect(filed.posts.first?.category == "To try" && filed.categories.last == a1804Category("To try", 3, unread: 2))
    guard case .success(.xPosts(let none))? = mark(a1804Text, .category("")) else { Issue.record("no answer"); return }
    #expect(none.posts.first?.category == "" && none.categories.last?.count == 2)
    // What it refuses, in the engine's words.
    #expect(mark(a1804Text, .category(String(repeating: "x", count: 65))) == .failure(DashboardCommandFailure("This category is too long.")))
    #expect(mark(a1804Text, .category("To\u{7}try")) == .failure(DashboardCommandFailure("A category is one line of text.")))
    #expect(mark(a1804Text, nil) == .failure(DashboardCommandFailure("Say what to mark.")))
    #expect(mark("2999999999999999999", .read(true)) == .failure(DashboardCommandFailure("This post is not on this Mac.")))
    var other = BNMarkXPost()
    other.postID = a1804Text
    other.read = true
    #expect(host.answer(.markXPost(other), onHost: "this") == .failure(DashboardCommandFailure("This post is not on this Mac.")))
}

// MARK: - The page

/// The fixture's window with its Dashboard on the Ideas page, the X filter on, every picture read.
@MainActor
private func a1804Fixture(size: NSSize = NSSize(width: 1440, height: 900)) async throws -> (DockWindowController, DashboardController) {
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    window.attachDashboardSample()
    let dashboard = try #require(window.dashboard)
    dashboard.model.refresh()
    window.window?.setContentSize(size)
    window.openDashboard(page: .ideas, alone: true)
    dashboard.view.layoutSubtreeIfNeeded()
    _ = try Snapshotter.png(of: dashboard.view, size: dashboard.view.bounds.size)
    let x = DashboardX.of(dashboard.model)
    let media = DashboardXMedia.of(dashboard.model)
    for row in x.rows {
        for medium in row.content.media + (row.content.quoted?.media ?? []) { media.want(medium, of: row) }
    }
    try await a35Until("the pictures drawn") { !media.isBusy }
    DashboardIdeas.of(dashboard.model).show(kind: .x)
    return (window, dashboard)
}

/// The Dashboard of `window` at `size`, as a PNG in the shots' folder; the share of its pixels that are not the tab's
/// background.
@MainActor
private func a1804Draw(_ window: DockWindowController, _ dashboard: DashboardController, size: NSSize = NSSize(width: 1440, height: 900), name: String) async throws
    -> Double
{
    window.window?.setContentSize(size)
    dashboard.view.layoutSubtreeIfNeeded()
    _ = try Snapshotter.png(of: dashboard.view, size: dashboard.view.bounds.size)
    let media = DashboardXMedia.of(dashboard.model)
    try await a35Until("the large pictures drawn") { !media.isBusy }
    let png = try Snapshotter.png(of: dashboard.view, size: dashboard.view.bounds.size)
    try FileManager.default.createDirectory(at: a1804Shots, withIntermediateDirectories: true)
    try png.write(to: a1804Shots.appendingPathComponent(name))
    return inkShare(of: png, background: dashboard.model.look.tokens.work.color())
}

@MainActor @Test func a1804_shotsOfTheMarksOnTheIdeasPage() async throws {
    let (window, dashboard) = try await a1804Fixture()
    defer { withExtendedLifetime(window) {} }
    let model = dashboard.model
    let ideas = DashboardIdeas.of(model)
    let x = DashboardX.of(model)
    #expect(x.unreadCount == 4 && x.categories.map(\.name) == ["Design system", "Fitfight", "To try"])
    let onboarding = DashboardRowKey(hostID: Fixture.workHostID, id: "2124118306529101824")
    let long = DashboardRowKey(hostID: Fixture.workHostID, id: a1804Long)

    // The posts of X: the dots, the labels; a post not read in front, with its marks.
    ideas.pickPost(onboarding)
    #expect(try await a1804Draw(window, dashboard, name: "x-list-unread-post.png") > 0.05)
    // A read post in front, in a category.
    ideas.pickPost(DashboardRowKey(hostID: Fixture.workHostID, id: a1804Video))
    #expect(try await a1804Draw(window, dashboard, name: "x-list-read-post.png") > 0.05)
    // Narrow: the marks under the post's line.
    ideas.pickPost(onboarding)
    #expect(try await a1804Draw(window, dashboard, size: NSSize(width: 900, height: 900), name: "x-list-narrow.png") > 0.05)

    // Unread on, then a post read in it: it stays.
    ideas.show(unread: true)
    ideas.pickPost(long)
    x.toggleRead(long)
    #expect(ideas.items.contains { $0.id == .post(long) } && x.row(long)?.isRead == true && x.unreadCount == 3)
    #expect(try await a1804Draw(window, dashboard, name: "unread-filter.png") > 0.05)
    x.toggleRead(long)

    // A category chosen.
    ideas.show(unread: false)
    ideas.show(category: "To try")
    #expect(ideas.items.count == 2)
    #expect(try await a1804Draw(window, dashboard, name: "category-filter.png") > 0.05)

    // New category…, refused; then a mark the host refused, under the post.
    ideas.show(category: "")
    ideas.pickPost(onboarding)
    x.naming = onboarding
    #expect(try await a1804Draw(window, dashboard, name: "new-category.png") > 0.05)
    x.naming = nil
    x.mark(onboarding, .category(String(repeating: "x", count: 65)))
    #expect(x.markErrors[onboarding] == "This category is too long." && x.row(onboarding)?.category == "Fitfight")
    #expect(try await a1804Draw(window, dashboard, name: "mark-failed.png") > 0.05)

    // The next mark starts anew. The mixed list keeps its dots and labels.
    x.mark(onboarding, .category("fitfight"))
    #expect(x.markErrors.isEmpty && x.row(onboarding)?.category == "Fitfight")
    ideas.show(kind: .all)
    #expect(try await a1804Draw(window, dashboard, name: "mixed-list.png") > 0.05)
}

@MainActor @Test func a1804_aCategoryWithACompoundEmojiIsAccepted() throws {
    #expect(DashboardXWords.refusal("Code 👩‍💻") == nil)
    let hosts = A1802Hosts()
    let (_, x) = try a1804Read(hosts, posts: [a1804Post(XFixtures.text, seq: 1)], unread: 1)
    let key = home(a1804Text)
    x.naming = key
    #expect(x.keep(category: "Code 👩‍💻", for: key) == nil)
    #expect(x.naming == nil && hosts.marks.last?.value.mark == .category("Code 👩‍💻"))
}

@MainActor @Test func a1804_overlappingMarksKeepTheNewestStateAndRollBackToConfirmed() throws {
    let hosts = A1802Hosts()
    let (_, x) = try a1804Read(hosts, posts: [a1804Post(XFixtures.text, seq: 1)], unread: 1)
    let key = home(a1804Text)

    // Read then Unread, both fail: rolls back to the original unread state, not the first optimistic mark.
    hosts.sent = []
    x.toggleRead(key)
    x.toggleRead(key)
    #expect(hosts.sent.count == 2)
    hosts.sent[0].done(.failure(DashboardCommandFailure("Not connected.")))
    #expect(x.markErrors[key] == nil, "stale failure ignored while newer mark is in flight")
    hosts.sent[1].done(.failure(DashboardCommandFailure("Not connected.")))
    #expect(x.row(key)?.post.readMs == 0 && x.markErrors[key] == "Not connected.")

    // Read succeeds with host time, Unread fails: rolls back to the host-confirmed read time.
    hosts.sent = []
    x.toggleRead(key)
    x.toggleRead(key)
    var readPost = a1804Post(XFixtures.text, seq: 1, readMs: 5_000)
    hosts.sent[0].done(a1804Page([readPost], unread: 0))
    #expect(x.row(key)?.isRead == false && x.unreadCount == 0)
    hosts.sent[1].done(.failure(DashboardCommandFailure("The store is busy.")))
    #expect(x.row(key)?.post.readMs == 5_000 && x.markErrors[key] == "The store is busy.")

    // Unread succeeds first, stale Read arrives late: newer post state and counts stay.
    hosts.sent = []
    x.toggleRead(key)
    x.toggleRead(key)
    readPost.readMs = 9_000
    hosts.sent[1].done(a1804Page([readPost], unread: 0))
    hosts.sent[0].done(a1804Page([a1804Post(XFixtures.text, seq: 1, readMs: 0)], unread: 1))
    #expect(x.row(key)?.post.readMs == 9_000 && x.unreadCount == 0)

    // Read succeeds while a category mark is still in flight: the optimistic category stays.
    hosts.sent = []
    x.toggleRead(key)
    x.mark(key, .category("Later"))
    hosts.sent[0].done(a1804Page([a1804Post(XFixtures.text, seq: 1, readMs: 0, category: "")], unread: 1))
    #expect(x.row(key)?.post.readMs == 0 && x.row(key)?.post.category == "Later")
    hosts.sent[1].done(a1804Page([a1804Post(XFixtures.text, seq: 1, readMs: 0, category: "Later")], unread: 1))
    #expect(x.row(key)?.post.category == "Later")
}

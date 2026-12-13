import AppKit
import BastionKit
@testable import BastionMacUI
import Testing

@MainActor @Test func a3105_bookmarksCommandOpensThePostListAndClearsOldFilters() throws {
    _ = NSApplication.shared
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { window.close() }
    window.attachDashboardSample()
    let dashboard = try #require(window.dashboard?.model)
    let ideas = DashboardIdeas.of(dashboard)
    ideas.show(folder: "earlier")
    ideas.search("search from earlier")
    let command = try #require(window.palette.commands().first { $0.id == "bookmarks.open" })
    command.run()
    #expect(dashboard.page == .ideas)
    #expect(ideas.kind == .x && ideas.query.isEmpty)
    #expect(DashboardX.of(dashboard).filter == DashboardXFilter())
}

@MainActor @Test func a3105_eachMachineReportsItsOwnSavedTotalAndSyncAge() {
    let model = DashboardModel(style: StyleModel(defaults: MemoryDefaults()), defaults: MemoryDefaults())
    var laptop = BNXAccount()
    #expect(DashboardXWords.bookmarks(laptop, in: model) == nil)
    laptop.signedIn = true
    laptop.postCount = 1
    #expect(DashboardXWords.bookmarks(laptop, in: model) == "1 bookmark")
    var home = laptop
    home.postCount = 875
    home.lastSyncMs = Int64(model.nowMs) - 7 * 60_000
    #expect(DashboardXWords.bookmarks(home, in: model) == "875 bookmarks · synced 7m ago")
    laptop.lastSyncMs = Int64(model.nowMs)
    #expect(DashboardXWords.bookmarks(laptop, in: model) == "1 bookmark · synced just now")
}

@MainActor @Test func a3105_clearingAFolderOnEntryRetainsTheNormalSync() throws {
    let hosts = A1802Hosts()
    hosts.ready = ["home"]
    let x = DashboardX.of(a1802Model(hosts))
    x.choose(folder: "earlier")
    x.clearFiltersForBookmarks()
    x.refresh()
    #expect(hosts.sent.filter { isListXPosts($0.command) }.count == 2)
    try hosts.answerLast("home", a1802Page([]), isListXPosts)
    #expect(hosts.sent.filter { isSyncX($0.command) }.count == 1)
    #expect(x.filter == DashboardXFilter())
}

@MainActor @Test func a3105_newBookmarksDoNotHideOlderUnloadedPages() throws {
    let hosts = A1802Hosts()
    hosts.ready = ["home"]
    let x = DashboardX.of(a1802Model(hosts))
    let newest = a1802Post(XFixtures.text, savedMinutesAgo: 1, seq: 100)
    let middle = a1802Post(XFixtures.onePhoto, savedMinutesAgo: 2, seq: 50)
    let oldest = a1802Post(XFixtures.quotePostOldNames, savedMinutesAgo: 3, seq: 1)
    x.refresh()
    try hosts.answerLast("home", a1802Page([oldest]), isListXPosts)
    x.refresh(again: true)
    try hosts.answerLast("home", a1802Page([newest], more: true), isListXPosts)
    #expect(x.hasMore)
    x.readOlder()
    guard case .listXPosts(let read) = hosts.sent.last?.command else { Issue.record("Missing page"); return }
    #expect(read.beforeSeq == newest.seq)
    try hosts.answerLast("home", a1802Page([middle, oldest]), isListXPosts)
    #expect(x.rows.map(\.post.seq) == [100, 50, 1])
    #expect(!x.hasMore)
}

import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4209_chiefAndBookmarksUseOnlyTheDisplayedMacs() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let fixture = try FixtureHost.folder(in: folder.url)
    let wire = NeedsYouFixture.dialer(FixtureDialer(world: FixtureWorld()), setupFailed: false)
    let model = PhoneModel(
        records: fixture.records, pairing: fixture.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in wire },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("paired drawer") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let hosts = PhoneDrawerGroups.live(model)
    let first = try #require(hosts.first)
    let host = A1803Host()
    let store = IdeasStore(file: PendingIdeasFile(folder: folder.folder), host: host.seam, x: a1803_store(host))
    store.x.selectHost(first.recordID)
    var values = PhoneDrawerValues(chiefWorking: true, bookmarksUnread: 2, groupHosts: hosts, ideasHostVersion: store.x.hostVersion)
    var events: [String] = []
    let actions = PhoneDrawerActions(
        openChief: { events.append("chief") }, openBookmarks: { events.append("bookmarks") },
        searchIdeas: { PhoneDrawerSearch.find($0, in: store) }, canOpenPlaces: { true },
        searchIdea: PhoneDrawerSearchIdea(store: store, owner: first, version: store.x.hostVersion,
                                          live: { $0 == first }, confirm: { _ in Issue.record("Unexpected save") }),
        searchActions: PhoneDrawerActionSearch(model: model, talkReady: { false }, start: { _ in Issue.record("Unexpected start") }))
    func results(_ query: String) -> PhoneDrawerSearchResults {
        PhoneDrawerSearchResults(query: query, values: values, actions: actions, grouping: .status)
    }
    let chief = try #require(results("thrÉad").places.first)
    let bookmarks = try #require(results("post sav").places.first)
    #expect(chief.id == .chief && chief.detail.contains("Working"))
    #expect(bookmarks.id == .bookmarks && bookmarks.detail.contains("2 unread"))
    #expect(results("X book").places.first == bookmarks)
    #expect(results("Home").places.first?.id == .dashboard)
    #expect(results("Ideas").places.first?.id == .ideas)
    let selection = try #require(results("chief").first(mergedExpanded: true))
    #expect(events.isEmpty && host.commands.isEmpty)
    var scoped = values
    scoped.groupHosts = [first, first]
    #expect(PhoneDrawerSearchPlace.find("chief", in: scoped, loadedIdeas: 0).isEmpty)
    #expect(PhoneDrawerSearchPlace.find("bookmarks", in: scoped, loadedIdeas: 0).isEmpty)
    let offline = PhoneDrawerGroups(NeedsYouChiefSample.host, machine: "Offline", connection: nil)
    scoped.groupHosts = [offline, first]
    #expect(PhoneDrawerSearchPlace.find("chief", in: scoped, loadedIdeas: 0).first?.id == .chief)
    #expect(PhoneDrawerSearchPlace.find("bookmarks", in: scoped, loadedIdeas: 0).isEmpty)
    func enter() {
        selection.submit(current: selection, query: "chief", term: "chief", actions: actions) { events.append("dismiss") }
    }
    func tap() {
        actions.openPlace(.bookmarks, query: "post sav", term: "post sav", source: bookmarks) { events.append("dismiss") }
    }
    enter()
    tap()
    #expect(events == ["dismiss", "chief", "dismiss", "bookmarks"])
    events.removeAll()
    host.ready = false
    #expect(results("bookmarks").places.isEmpty)
    tap()
    host.ready = true
    store.x.selectHost("replacement")
    store.x.selectHost(first.recordID)
    tap()
    #expect(results("bookmarks").places.isEmpty)
    model.modelListsConnection[first.recordID, default: 0] += 1
    enter()
    #expect(results("Chief").places.isEmpty)
    values.groupHosts = PhoneDrawerGroups.live(model)
    let refreshed = try #require(results("Chief").first(mergedExpanded: true))
    #expect(!selection.matches(refreshed))
    await model.stop()
    refreshed.submit(current: refreshed, query: "Chief", term: "Chief", actions: actions) { events.append("dismiss") }
    #expect(events.isEmpty && host.commands.isEmpty)
}

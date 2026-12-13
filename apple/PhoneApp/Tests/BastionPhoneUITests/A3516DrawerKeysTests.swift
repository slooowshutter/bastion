import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3516_onlyTheDisplayedSafeDestinationRunsAndStaleResultsCannotRetarget() async throws {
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
    let original = model.hosts.first?.work.workspaces
    var events: [String] = []
    let actions = PhoneDrawerActions(
        openDashboard: { events.append("home") }, talk: { Issue.record("Return must not start recording") },
        openWorkspace: { row, chat in events.append(chat ?? row.workspace.id) },
        workspaceAction: { action, row, _ in
            if case .ship = action { events.append("review " + row.workspace.id) }
            else { Issue.record("Return must not write or archive") }
        },
        canOpenPlaces: { true },
        searchActions: PhoneDrawerActionSearch(model: model, talkReady: { true }, start: { events.append("start " + $0.id.projectID) }))
    let values = PhoneDrawerValues(
        rows: PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date()),
        groupHosts: PhoneDrawerGroups.live(model))
    func results(_ query: String, _ grouping: PhoneDrawerGrouping = .status) -> PhoneDrawerSearchResults {
        PhoneDrawerSearchResults(query: query, values: values, actions: actions, grouping: grouping)
    }
    func enter(_ result: PhoneDrawerSearchResults) {
        let first = result.first(mergedExpanded: true)
        first?.submit(current: first, query: result.term, term: result.term, actions: actions) { events.append("dismiss") }
    }
    enter(results("  \n"))
    enter(results("archive challenge"))
    enter(results("Mark admin"))
    enter(results("does not exist"))
    let talk = try #require(results("Talk").commands.first)
    let forbidden = PhoneDrawerSelection.command(talk)
    forbidden.submit(current: forbidden, query: "Talk", term: "Talk", actions: actions) { events.append("dismiss") }
    #expect(events.isEmpty)
    #expect(results("adge").chats.isEmpty)
    #expect(results("ossary").empty)
    #expect(results(" badge   COP ").chats.map(\.chat.id) == ["tab-badge"])
    enter(results("dashboard"))
    enter(results("badge cop"))
    enter(results("people cha", .stages))
    enter(results("view pr 212"))
    enter(results("new bastion"))
    #expect(events == [
        "dismiss", "home", "dismiss", "tab-badge", "dismiss", "ws-cap",
        "dismiss", "review ws-admin", "dismiss", "start proj-fixture"
    ])
    events.removeAll()
    let shown = try #require(results("badge").first(mergedExpanded: true))
    shown.submit(current: results("people").first(mergedExpanded: true), query: "badge", term: "badge", actions: actions) {}
    shown.submit(current: shown, query: "next", term: "badge", actions: actions) {}
    let challenge = results("people cha", .stages)
    #expect(challenge.first(mergedExpanded: false) == nil)
    var pinned = values
    let row = try #require(values.rows.first { $0.workspace.id == "ws-cap" })
    pinned.pinned = [row.id]
    let sorted = PhoneDrawerSearchResults(query: "bern", values: pinned, actions: actions, grouping: .status)
    #expect(sorted.first(mergedExpanded: false)?.mark == .workspace(row.id))
    #expect(model.hosts.first?.work.workspaces == original)
    await model.stop()
    shown.submit(current: shown, query: "badge", term: "badge", actions: actions) { events.append("dismiss") }
    #expect(events.isEmpty)
}

@MainActor @Test func a3516_loadedItemsUseCurrentLocalDataOnlyAndDoNotMarkOrSave() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = A1803Host()
    let store = IdeasStore(file: PendingIdeasFile(folder: folder.folder), host: host.seam, x: a1803_store(host))
    let idea = a1001_sample("Shared plans")
    var page = BNIdeaList()
    page.ideas = [a1001_idea(idea.command)]
    host.answer = { body in
        if case .listIdeas = body { return .ideas(page) }
        return A1803Host.samples(body)
    }
    await store.refresh()
    await store.x.refreshPosts()
    let seen = store.x.posts
    let calls = host.names
    var opened: [IdeasRoute] = []
    let actions = PhoneDrawerActions(
        searchIdeas: { PhoneDrawerSearch.find($0, in: store) },
        openResult: { if let route = $0.route(in: store) { opened.append(route) } },
        canOpenPlaces: { true },
        searchIdea: PhoneDrawerSearchIdea(
            store: store, owner: nil, version: store.x.hostVersion, live: { _ in false },
            confirm: { _ in Issue.record("Return must not save an idea") }))
    func selection(_ text: String) throws -> PhoneDrawerSelection {
        let list = PhoneDrawerSearchResults(query: text, values: PhoneDrawerValues(), actions: actions, grouping: .status)
        return try #require(list.first(mergedExpanded: true))
    }
    let saved = try selection("Shared plans")
    let post = try selection("Lena Ortiz")
    let id = try #require(seen.first { $0.content.username == "lenaortiz_dev" }?.id)
    saved.submit(current: saved, query: "Shared plans", term: "Shared plans", actions: actions) {}
    post.submit(current: post, query: "Lena Ortiz", term: "Lena Ortiz", actions: actions) {}
    #expect(opened == [.idea(idea.ideaID), .post(id)])
    #expect(host.names == calls && store.x.posts == seen && store.pending.isEmpty)
    store.x.selectHost("next")
    saved.submit(current: saved, query: "Shared plans", term: "Shared plans", actions: actions) { Issue.record("Stale idea") }
    post.submit(current: post, query: "Lena Ortiz", term: "Lena Ortiz", actions: actions) { Issue.record("Stale post") }
    #expect(opened.count == 2)
}

@MainActor @Test func a3516_markedRowStaysAccessibleAtLargestTextSize() throws {
    let place = try #require(PhoneDrawerSearchPlace.find("settings", in: PhoneDrawerSample.values, loadedIdeas: 0).first)
    var tapped = false
    let row = PhoneDrawerSearchRow(place: place, marked: true) { tapped = true }
    let (window, view) = PhoneSnapshot.laidOutView(of: row.frame(width: 280), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let node = try #require(a3012Nodes(view).first { $0.id == "drawer.place.settings" })
    #expect(row.marked && row.spoken.contains(place.title) && row.spoken.contains(place.detail))
    #expect(node.press())
    #expect(tapped)
}

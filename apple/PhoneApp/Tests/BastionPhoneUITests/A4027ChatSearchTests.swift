import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4027_mixChatAndWorkspacePrefixesOnTheSameLiveMac() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    var snapshot = phoneSnapshot(name: "Café standings")
    snapshot.projects[0].kind = .git
    snapshot.workspaces[0].createdMs = 1
    snapshot.chats[0].createdMs = 2
    var child = snapshot.chats[0]
    child.chatID = "badge"
    child.createdMs = 3
    child.title = "Review badges"
    snapshot.chats.append(child)
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current drawer") { model.hosts.first?.work.chats.count == 2 && model.hosts.first?.catchingUp == false }
    let watches = await setup.host.subscribes
    var opened: [String] = []
    let actions = PhoneDrawerActions(
        openWorkspace: { row, chat in opened.append(chat ?? row.workspace.id) },
        canOpenPlaces: { true },
        searchActions: PhoneDrawerActionSearch(model: model, talkReady: { false }, start: { _ in Issue.record("Unexpected workspace") }))
    let values = PhoneDrawerValues(rows: PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date()),
                                   groupHosts: PhoneDrawerGroups.live(model))
    func search(_ query: String, _ scope: PhoneDrawerValues) -> PhoneDrawerSearchResults {
        PhoneDrawerSearchResults(query: query, values: scope, actions: actions, grouping: .status)
    }
    let matches = search("CAFE badg", values)
    let hit = try #require(matches.chats.first)
    #expect(matches.chats.map(\.chat.id) == [child.chatID])
    #expect(search("  BADG\nstand  ", values).chats.map(\.id) == [hit.id])
    #expect(search("home badg", values).chats.map(\.id) == [hit.id])
    #expect(search("other badg", values).chats.isEmpty)
    #expect(search("cafe adge", values).chats.isEmpty)
    #expect(search("cafe", values).first(mergedExpanded: true)?.mark == .workspace(hit.row.id))
    let label = PhoneDrawerSearchRow(chat: hit) {}
    #expect(label.detail == hit.detail && label.spoken.contains(hit.detail))
    let terms = try #require(matches.terms)
    #expect(terms.prefixes(in: label.title).count == 1 && terms.prefixes(in: label.detail).count == 1)

    var stale = values
    stale.rows[0].fromSyncedHost = false
    #expect(search(matches.term, stale).chats.isEmpty)
    stale = values
    stale.groupHosts += values.groupHosts
    #expect(search(matches.term, stale).chats.isEmpty)
    stale = values
    stale.rows = []
    #expect(search(matches.term, stale).chats.isEmpty)
    stale = values
    stale.rows[0].chats.append(hit.chat)
    #expect(search(matches.term, stale).chats.isEmpty)

    let first = try #require(matches.first(mergedExpanded: true))
    #expect(first.mark == .chat(hit.id))
    first.submit(current: first, query: matches.term, term: matches.term, actions: actions) {}
    hit.open(actions: actions) {}
    #expect(opened == [child.chatID, child.chatID])
    let record = setup.record.id
    let generation = model.modelListsConnection[record]
    model.modelListsConnection[record, default: 0] += 1
    hit.open(actions: actions) { Issue.record("Dismissed after reconnection") }
    model.modelListsConnection[record] = generation
    child.title = "Review badges renamed"
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = child })
    await phoneEventually("Renamed chat") { model.hosts.first?.work.chats.contains(child) == true }
    hit.open(actions: actions) { Issue.record("Dismissed a renamed target") }
    first.submit(current: first, query: matches.term, term: matches.term, actions: actions) {}
    #expect(opened.count == 2)
    #expect(await setup.host.subscribes == watches)
}

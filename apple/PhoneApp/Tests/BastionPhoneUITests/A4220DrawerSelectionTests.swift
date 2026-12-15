import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4220_recentsAndReturnRecheckTheExactDisplayedChatBeforeDismissal() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    var snapshot = phoneSnapshot(name: "Winter summit")
    snapshot.projects[0].kind = .git
    snapshot.workspaces[0].createdMs = 1
    var sibling = snapshot.chats[0]
    sibling.chatID = "sibling"
    sibling.title = "Review badges"
    sibling.createdMs = 2
    sibling.activeMs = 3
    snapshot.chats.append(sibling)
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("current drawer") {
        model.hosts.first?.work.chats.count == 2 && model.hosts.first?.catchingUp == false
    }
    let record = setup.record.id
    let values = PhoneDrawerValues(
        rows: PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date()),
        place: .workspace(recordID: record, workspaceID: sibling.workspaceID, chatID: snapshot.chats[0].chatID),
        groupHosts: PhoneDrawerGroups.live(model))
    var events = [String]()
    var actions = PhoneDrawerActions(
        openWorkspace: { row, chat in events.append(chat ?? row.workspace.id) }, canOpenPlaces: { true },
        searchActions: PhoneDrawerActionSearch(model: model, talkReady: { false }, start: { _ in Issue.record("Unexpected start") }))
    func results(_ query: String, _ scope: PhoneDrawerValues) -> PhoneDrawerSearchResults {
        PhoneDrawerSearchResults(query: query, values: scope, actions: actions, grouping: .status)
    }
    let found = results("badge", values)
    let hit = try #require(found.chats.first)
    let first = try #require(found.first(mergedExpanded: true))
    let recent = try #require(PhoneCommandRecent.list(in: values, at: Date()).first)
    func activate() {
        recent.open(at: values.place, actions: actions) { events.append("dismiss") }
        first.submit(current: first, query: found.term, term: found.term, actions: actions) { events.append("dismiss") }
        hit.open(actions: actions) { events.append("dismiss") }
    }
    activate()
    #expect(events == ["dismiss", "sibling", "dismiss", "sibling", "dismiss", "sibling"])
    events.removeAll()
    actions.canOpenPlaces = { false }
    activate()
    actions.canOpenPlaces = { true }
    let generation = model.modelListsConnection[record]
    model.modelListsConnection[record, default: 0] += 1
    activate()
    model.modelListsConnection[record] = generation
    #expect(events.isEmpty)

    for edit: (inout PhoneDrawerValues) -> Void in [
        { $0.groupHosts += values.groupHosts }, { $0.rows += values.rows },
        { $0.rows[0].chats.append(hit.chat) },
        { var other = hit.row; other.workspace.id = "another"; $0.rows.append(other) }
    ] {
        var duplicate = values
        edit(&duplicate)
        #expect(results("badge", duplicate).first(mergedExpanded: true) == nil)
        #expect(results("winter", duplicate).first(mergedExpanded: true) == nil)
        #expect(PhoneCommandRecent.list(in: duplicate, at: Date()).isEmpty)
    }
    let original = try #require(model.hosts.first)
    let connection = try #require(model.connection(ofRecord: record))
    let other = Connection(dialer: FixtureDialer(world: FixtureWorld()), credentials: Credentials(
        deviceID: BastionID.make(), token: "", build: "fixture"))
    var replaced = original
    replaced.record.firstHostID = BastionID.make()
    for source in [
        PhoneDrawerGroups(original, machine: recent.source.machine, connection: other, recordGeneration: generation),
        PhoneDrawerGroups(replaced, machine: recent.source.machine, connection: connection, recordGeneration: generation)
    ] {
        recent.row.openSelection(recent.chat, source: source, actions: actions) { events.append("dismiss") }
    }
    var changed = snapshot.workspaces[0]
    changed.createdMs += 1
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = changed })
    await phoneEventually("workspace was replaced") { model.hosts.first?.work.workspaces.first?.createdMs == changed.createdMs }
    activate()
    #expect(events.isEmpty)
}

import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3949_statusOrderIsStableInEachOwnerSectionAndDoneFoldsPerMac() throws {
    func owner(_ record: String) -> PhoneDrawerGroups {
        var host = NeedsYouChiefSample.host
        host.record.id = record
        host.work.workspaceGroups = [.with { $0.groupID = "team"; $0.name = "Team" }]
        return PhoneDrawerGroups(host, machine: record, connection: nil)
    }
    func row(_ id: String, _ stage: BNWorkspaceStage?, group: String = "team", mac: String = "Home") -> PhoneDrawerRow {
        var space = PhoneSample.chatWorkspace
        space.id = id
        space.name = id
        return PhoneDrawerRow(recordID: mac, workspace: space, projectID: "repo", stage: stage, chats: [], groupID: group)
    }
    let pin = row("pinned", .merged)
    let rows = [
        row("review", .inReview), row("started", .building), row("waiting", .readyToMerge),
        row("new", nil), row("before", .idea), row("loose-review", .readyToMerge, group: ""),
        row("unknown", .readyForPr, group: "deleted"), row("loose", .building, group: ""),
        pin, row("shipped", .merged), row("closed", .closed, group: ""),
        row("shipped", .merged, mac: "Office")
    ]
    var values = PhoneDrawerValues(rows: rows, pinned: [pin.id], groupHosts: [owner("Home"), owner("Office")])
    func grouped() -> PhoneDrawerSearchResults {
        PhoneDrawerSearchResults(query: "", values: values, actions: PhoneDrawerActions(), grouping: .groups)
    }
    let results = grouped()
    #expect(results.pinned == [pin])
    let groups = results.groups
    #expect(groups.map(\.title) == ["Team · 5 · Home", "No group · 3 · Home", "Done · 2 · Home", "Done · 1 · Office"])
    #expect(groups.map { $0.rows.map(\.workspace.id) } == [
        ["started", "new", "before", "review", "waiting"], ["unknown", "loose", "loose-review"],
        ["shipped", "closed"], ["shipped"]
    ])
    func visible(_ expanded: Set<String>, searching: Bool = false) -> [Bool] {
        groups.map { $0.showsRows(expandedDone: expanded, searching: searching) }
    }
    #expect(visible([]) == [true, true, false, false])
    #expect(visible(["Home"]) == [true, true, true, false])
    #expect(visible(["Office"]) == [true, true, false, true])
    #expect(visible([], searching: true) == [true, true, true, true])
    values.rows[0].stage = .merged
    let updated = grouped().groups
    #expect(updated.map(\.title) == ["Team · 4 · Home", "No group · 3 · Home", "Done · 3 · Home", "Done · 1 · Office"])
    #expect(updated.flatMap(\.rows).count(where: { $0.id == rows[0].id }) == 1)
    #expect(updated.first(where: { $0.id == .done(recordID: "Home") })?.rows.first?.id == rows[0].id)
}

@MainActor @Test func a3949_returnCanOpenTheFinishedSearchMatchWithoutExpandingAnotherSection() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    var snapshot = phoneSnapshot(name: "Winter summit")
    snapshot.workspaceGroups = [.with { $0.groupID = "team"; $0.name = "Team" }]
    snapshot.workspaces[0].groupID = "team"
    snapshot.workspaceProgress = [.with { $0.workspaceID = snapshot.workspaces[0].workspaceID; $0.stage = .closed }]
    await setup.host.set(snapshot: snapshot)
    let model = setup.model
    model.start()
    await phoneEventually("Current workspace") {
        model.hosts.first?.work.workspaces.first?.name == "Winter summit" && model.hosts.first?.catchingUp == false
    }
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
    try #require(rows.count == 1)
    var events = [String]()
    let values = PhoneDrawerValues(rows: rows, groupHosts: PhoneDrawerGroups.live(model))
    let actions = PhoneDrawerActions(
        openWorkspace: { row, _ in events.append(row.id) }, canOpenPlaces: { true },
        searchActions: PhoneDrawerActionSearch(model: model, talkReady: { false }, start: { _ in Issue.record("Unexpected start") }))
    let matches = PhoneDrawerSearchResults(query: "Winter summit", values: values, actions: actions, grouping: .groups)
        .displaying(expanded: [], mergedExpanded: false)
    let section = try #require(matches.groups.first)
    #expect(!section.showsRows(expandedDone: [], searching: false))
    #expect(section.showsRows(expandedDone: [], searching: true))
    let result = try #require(matches.first(mergedExpanded: false))
    #expect(result.mark == .workspace(rows[0].id))
    result.submit(current: result, query: matches.term, term: matches.term, actions: actions) { events.append("dismiss") }
    #expect(events == ["dismiss", rows[0].id])
}

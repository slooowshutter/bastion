import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3513Values(_ model: PhoneModel) -> PhoneDrawerValues {
    PhoneDrawerValues(
        rows: PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date()),
        groupHosts: PhoneDrawerGroups.live(model))
}

@MainActor @Test func a3513_searchUsesReportedStagesAndOnlyRoutesAfterAnExplicitPick() async throws {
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
    var started: PhoneWorkspaceProject?
    let search = PhoneDrawerActionSearch(model: model, talkReady: { true }, start: { started = $0 })
    let values = a3513Values(model)
    let workspaces = model.hosts.first?.work.workspaces
    func find(_ query: String) -> [PhoneDrawerSearchAction] { search.find(query, in: values) }
    #expect(find("   \n").isEmpty)
    #expect(find("erminal").isEmpty)
    #expect(find("home mac").isEmpty)
    #expect(find("home new bastion").map(\.id.item) == ["proj-fixture"])
    #expect(find("  MÉR  glos \n").map(\.id.item) == ["ws-glossary"])
    #expect(find("create pr").contains { $0.id.item == "ws-images" })
    #expect(find("Open term").map(\.id.item) == ["ws-tie"])
    #expect(find("Mark admin").map(\.id.item) == ["ws-admin"])
    #expect(find("Archive").map(\.id.item) == ["ws-cap"])
    #expect(find("Archive Admin").isEmpty)
    #expect(find("Merge Admin").isEmpty)
    #expect(find("new work").count == 2)

    let review = try #require(find("view pr #212").first)
    #expect(review.title == "View PR #212 of Admin charts")
    #expect(review.spoken.contains("Home Mac"))
    let project = try #require(find("new bastion").first)
    let talk = try #require(find("talk").first)
    var sheet: PhoneRootSheet?
    var talking = false
    var dismissed = false
    let actions = PhoneDrawerActions(talk: { talking = true }, workspaceAction: { action, row, source in
        if case .ship = action, let host = row.currentHost(source, in: model) { sheet = row.shipSheet(on: host) }
    }, canOpenPlaces: { true })
    func pick(_ item: PhoneDrawerSearchAction, _ term: String) {
        search.open(item, query: " \(term) ", term: term, actions: actions) { dismissed = true }
    }
    #expect(sheet == nil && started == nil && !talking)
    var hidden = actions
    hidden.canOpenPlaces = { false }
    search.open(project, query: "new", term: "new", actions: hidden) { dismissed = true }
    let busy = PhoneDrawerActionSearch(model: model, talkReady: { false }, start: search.start)
    busy.open(talk, query: "talk", term: "talk", actions: actions) { dismissed = true }
    #expect(busy.find("talk", in: values).isEmpty)
    search.open(review, query: "new", term: "view", actions: actions) { dismissed = true }
    #expect(!dismissed && !talking && sheet == nil && started == nil)
    pick(review, "view")
    #expect(dismissed && sheet == .ship(.init(recordID: "fixture", workspaceID: "ws-admin")))
    pick(project, "new bastion")
    #expect(started?.choice.name == "bastion" && started?.id.recordID == "fixture")
    #expect(model.hosts.first?.work.workspaces == workspaces && model.chat == nil)
    await model.stop()
    dismissed = false
    pick(review, "view")
    #expect(!dismissed)
    #expect(search.find("view", in: a3513Values(model)).isEmpty)
}

@MainActor @Test func a3513_matchingWorkspaceIDsStayOnTheSelectedMacAndOldActionsExpire() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let host = PhoneTestHost()
    let other = PhoneTestHost()
    var snapshot = phoneSnapshot(lastSeq: 5)
    snapshot.projects[0].kind = .git
    let workspace = snapshot.workspaces[0]
    snapshot.workspaceProgress = [.with { $0.workspaceID = workspace.workspaceID; $0.stage = .merged }]
    await host.set(snapshot: snapshot)
    await other.set(snapshot: snapshot)
    let url = try #require(URL(string: "ws://127.0.0.1:7434/v1/socket"))
    let home = try await pairedRecord(id: "home", host: other, keys: keys)
    let office = try await pairedRecord(id: "office", name: "Office", url: url, host: host, keys: keys)
    try folder.records.save([home, office])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { PhoneTestDialer(host: $0 == url ? host : other, url: $0) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("both Macs") { model.hosts.count == 2 && model.hosts.allSatisfy { $0.state == .ready && !$0.catchingUp } }
    let source = PhoneDrawerActionSearch(model: model, talkReady: { false }, start: { _ in Issue.record("Unexpected project") })
    let original = a3513Values(model)
    let matches = source.find("mark", in: original)
    #expect(Set(matches.map(\.id.record)) == ["home", "office"])
    let read = try #require(source.find("mark office", in: original).first)
    let archive = try #require(source.find("archive office", in: original).first)
    var duplicate = original
    duplicate.rows += original.rows
    #expect(source.find("mark", in: duplicate).isEmpty)
    var opened: [String] = []
    let actions = PhoneDrawerActions(workspaceAction: { action, row, source in
        opened.append(source.recordID)
        if case .read = action { model.markRead(row, on: source) }
    }, canOpenPlaces: { true })
    func pick(_ item: PhoneDrawerSearchAction, _ term: String) {
        source.open(item, query: term, term: term, actions: actions) {}
    }
    pick(read, "mark")
    pick(read, "mark")
    #expect(opened == ["office"])
    #expect(source.find("mark", in: a3513Values(model)).map(\.id.record) == ["home"])
    var replacement = workspace
    replacement.createdMs += 1
    try await host.pushHostEvent(.with { $0.workspaceUpserted = replacement })
    await phoneEventually("workspace replaced") {
        model.hosts.first { $0.id == "office" }?.work.workspaces.first?.createdMs == replacement.createdMs
    }
    pick(archive, "archive")
    #expect(opened == ["office"])
    let writes = await host.commands.filter {
        switch $0 {
        case .archiveWorkspace, .createWorkspace, .mergePullRequest, .createPullRequest: true
        default: false
        }
    }
    #expect(writes.isEmpty)
    await model.stop()
}

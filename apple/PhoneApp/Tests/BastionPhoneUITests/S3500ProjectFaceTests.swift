import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func s3500_matchingProjectAndWorkspaceIDsKeepTheFaceOfTheirOwnMac() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let home = PhoneTestHost()
    let office = PhoneTestHost()
    let image = Data("project image".utf8)
    var records: [HostRecord] = []
    for (name, port, host) in [("home", 7433, home), ("office", 7434, office)] {
        var snapshot = phoneSnapshot()
        snapshot.projects[0].kind = .git
        snapshot.projects[0].icon.image = image
        snapshot.projects[0].icon.pick = name == "home" ? "upload" : "letter"
        await host.set(snapshot: snapshot)
        await host.set(session: phoneSession(), for: "chat-1")
        let url = try #require(URL(string: "ws://127.0.0.1:\(port)/v1/socket"))
        records.append(try await pairedRecord(id: name, url: url, host: host, keys: keys))
    }
    try folder.records.save(records)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { PhoneTestDialer(host: $0.port == 7433 ? home : office, url: $0) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    let draft = PhoneWorkspaceStart(model: model)
    await phoneEventually("Both Macs have the same project ID") { draft.projects.count == 2 }
    func dashboard() -> PhoneHomeValues {
        let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
        return .of(rows: rows, needsYou: 0, machines: [])
    }
    let expected: [String: ProjectFace] = ["home": .image(image), "office": .letter(of: "bastion")]
    let projects = PhoneRoot.dashboardProjects(model.hosts)
    let needs = NeedsYouValues.of(hosts: model.hosts, facts: [:], answers: .init(), now: Date())
    for record in records {
        let id = record.id
        let project = try #require(draft.projects.first { $0.id.recordID == id })
        draft.select(project)
        #expect(draft.target?.choice.face == expected[id])
        #expect(projects.first { $0.recordID == id }?.face == expected[id])
        let key = PhoneGitKey(recordID: id, workspaceID: "ws-1")
        #expect(needs.projects[key]?.face == expected[id])
        let row = try #require(dashboard().rows.first { $0.recordID == id })
        #expect(row.face == expected[id])
        #expect(row.archive?.id.recordID == id)
        #expect(PhoneRoot.canOpenAgent(row, chatID: "chat-1", in: model.hosts))
        model.watchChat("chat-1", on: id)
        func chat() -> ChatValues? { PhoneRoot.chatValues(of: model, recordID: id, workspaceID: "ws-1") }
        await phoneEventually("The selected Mac's chat is current") { !model.chatCatchingUp && chat() != nil }
        #expect(chat()?.workspace.projectFace == expected[id])
        model.unwatchChat()
    }
    try await home.pushHostEvent(.with { $0.projectRemoved.id = "proj-1" })
    await phoneEventually("Only one Mac still lists the project") { draft.projects.count == 1 }
    let rows = dashboard().rows
    let detached = try #require(rows.first { $0.recordID == "home" })
    #expect(detached.face == nil)
    #expect(rows.first { $0.recordID == "office" }?.face == expected["office"])
    await model.stop()
}

@MainActor @Test func s3500_snapshotCountsDoNotGrantShipAccessOrOverrideDisconnectedHosts() throws {
    var host = NeedsYouChiefSample.host
    host.record.id = "snapshot"
    let snapshot = phoneSnapshot()
    host.work.chief = ChiefState()
    host.work.workspaces = snapshot.workspaces
    host.work.projects = snapshot.projects
    host.work.chats = snapshot.chats
    func home(_ machines: [PhoneMachineRow]) throws -> PhoneHomeValues {
        var row = try #require(PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date()).first)
        row.stage = .readyForPr
        return .of(rows: [row], needsYou: 0, machines: machines)
    }
    let summary = try home(PhoneSample.machines)
    let row = try #require(summary.ship.first)
    #expect(!summary.canShip(row))
    let offline = PhoneMachineRow(recordID: host.id, machine: .home, address: "", link: .connecting)
    let listed = try home([offline])
    #expect(listed.ship.isEmpty)
    host.catchingUp = true
    let stale = try home([])
    #expect(stale.ship.isEmpty)
}

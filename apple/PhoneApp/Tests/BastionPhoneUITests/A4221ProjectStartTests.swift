import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4221_projectStartRequiresTheDisplayedMacAndUniqueCurrentProject() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let home = PhoneTestHost()
    let office = PhoneTestHost()
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    await home.set(snapshot: snapshot)
    await office.set(snapshot: snapshot)
    let url = try #require(URL(string: "ws://127.0.0.1:7434/v1/socket"))
    let local = try await pairedRecord(id: "home", host: home, keys: keys)
    let remote = try await pairedRecord(id: "office", name: "Office", url: url, host: office, keys: keys)
    try folder.records.save([local, remote])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { PhoneTestDialer(host: $0 == url ? office : home, url: $0) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop() } }
    await phoneEventually("Both Macs ready") {
        model.hosts.count == 2 && model.hosts.allSatisfy { $0.state == .ready && !$0.catchingUp }
    }
    let values = PhoneDrawerValues(
        rows: PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date()),
        place: .workspace(recordID: local.id, workspaceID: "ws-1", chatID: "chat-1"), groupHosts: PhoneDrawerGroups.live(model))
    let projects = PhoneRailProject.list(values, hosts: model.hosts)
    let first = try #require(projects.first { $0.id.record == local.id })
    let selected = try #require(projects.first { $0.id.record == remote.id })
    let target = try #require(selected.startTarget(in: model, busy: false))
    var rail = PhoneRail(
        shown: false, place: values.place, projects: projects, needs: 0,
        pick: { _ in Issue.record("Unexpected navigation") }, close: {}, target: target)
    #expect(rail.panelTarget(selected, in: model) == nil)
    rail.panel = selected.id
    #expect(rail.panelTarget(selected, in: model) == target)
    #expect(target.id.recordID == remote.id && first.id.project == selected.id.project)
    rail.target = first.startTarget(in: model, busy: false)
    #expect(rail.panelTarget(selected, in: model) == nil)
    rail.target = target
    let generation = model.modelListsConnection[remote.id]
    model.modelListsConnection[remote.id, default: 0] += 1
    #expect(rail.panelTarget(selected, in: model) == nil)
    model.modelListsConnection[remote.id] = generation
    var duplicate = snapshot.projects[0]
    duplicate.projectID = "second"
    try await office.pushHostEvent(.with { $0.projectUpserted = duplicate })
    await phoneEventually("Two projects with the same name") { target.current(model)?.work.projects.count == 2 }
    #expect(rail.panelTarget(selected, in: model) == nil)
    duplicate.name = "Different"
    try await office.pushHostEvent(.with { $0.projectUpserted = duplicate })
    await phoneEventually("Unambiguous again") { rail.panelTarget(selected, in: model) == target }
    await office.hold("host")
    await office.dropAll()
    await phoneEventually("Disconnected") { target.current(model) == nil }
    #expect(rail.panelTarget(selected, in: model) == nil)
    try await office.release("host")
    for host in [office, home] {
        let writes = await host.commands.filter {
            switch $0 {
            case .createWorkspace, .createChat, .sendPrompt: true
            default: false
            }
        }
        #expect(writes.isEmpty)
    }
}

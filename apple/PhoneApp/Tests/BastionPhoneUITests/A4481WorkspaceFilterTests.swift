import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4481_filteringNeverRetargetsDraftOrAuthorizesAHiddenSelection() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let home = PhoneTestHost()
    let work = PhoneTestHost()
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    var extra = snapshot.projects[0]
    extra.projectID = "proj-2"
    snapshot.projects.append(extra)
    await home.set(snapshot: snapshot)
    await work.set(snapshot: snapshot)
    let endpoint = try #require(URL(string: "ws://127.0.0.1:7434/v1/socket"))
    let a = try await pairedRecord(id: "home", host: home, keys: keys)
    let b = try await pairedRecord(id: "work", url: endpoint, host: work, keys: keys)
    try folder.records.save([a, b])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { PhoneTestDialer(host: $0.port == endpoint.port ? work : home, url: $0) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    let start = PhoneWorkspaceStart(model: model)
    await phoneEventually("matching projects on two paired Macs") { start.projects.count == 4 }
    let projects = start.projects
    let macs = start.machines(in: projects)
    #expect(macs.map(\.id) == [a.id, b.id])
    let first = try #require(macs.first)
    let last = try #require(macs.last)
    #expect(first.label != last.label)
    let one = try #require(projects.first { $0.id.recordID == a.id && $0.id.projectID == extra.projectID })
    let two = try #require(projects.first { $0.id.recordID == b.id && $0.id.projectID == extra.projectID })
    let firstTitle = start.projectTitle(one, in: projects)
    let secondTitle = start.projectTitle(two, in: projects)
    #expect(firstTitle == "bastion (2) · " + first.label)
    #expect(secondTitle == "bastion (2) · " + last.label)
    start.filterProjects(on: first)
    #expect(start.target == nil && start.visibleProjects(in: projects) == projects.filter { $0.id.recordID == a.id })
    start.choose(one, titled: firstTitle, on: first)
    start.draft = "For the first Mac"
    await start.loadModels()
    #expect(start.canCreate && start.canReview)
    let modelChoice = start.choice

    start.filterProjects(on: last)
    #expect(start.target == one && start.hidesTarget && start.choice == modelChoice)
    #expect(start.draft == "For the first Mac" && !start.canCreate && !start.canReview)
    start.create()
    #expect(start.phase == .editing)
    start.filterProjects(on: nil)
    #expect(start.canCreate && start.visibleProjects(in: projects) == projects)
    start.choose(two, titled: secondTitle, on: last)
    #expect(start.target == one)
    start.choose(two, titled: secondTitle, on: nil)
    #expect(start.target == two && start.draft.isEmpty && !start.canCreate)
    start.draft = "  "
    #expect(start.projectTitle(two, in: projects) == secondTitle)
    start.draft = "For the second Mac"
    #expect(start.projectTitle(one, in: projects) == firstTitle + " · Draft")
    #expect(start.projectTitle(two, in: projects) == secondTitle + " · Draft")
    start.choose(one, titled: firstTitle + " · Draft", on: nil)
    #expect(start.target == one && start.draft == "For the first Mac")

    // The remaining project is still current, but its old number no longer describes it.
    try await work.pushHostEvent(.with { $0.projectRemoved.id = snapshot.projects[0].projectID })
    await phoneEventually("one fewer work project") { start.projects.count == 3 }
    start.choose(two, titled: secondTitle + " · Draft", on: nil)
    #expect(start.target == one && two.current(model) != nil)
    let revised = start.projectTitle(two, in: start.projects)
    start.choose(two, titled: revised, on: nil)
    #expect(start.target == two && start.draft == "For the second Mac")

    model.modelListsConnection[a.id, default: 0] += 1
    start.filterProjects(on: first)
    #expect(start.filter == nil)
    start.choose(one, titled: firstTitle + " · Draft", on: nil)
    #expect(start.target == two && start.draft == "For the second Mac")
    for host in [home, work] {
        let commands = await host.commands
        #expect(!commands.contains {
            switch $0 {
            case .createWorkspace, .createChat, .sendPrompt: true
            default: false
            }
        })
    }
    await model.stop()
}

@MainActor @Test func a4481_aRepairedMacCannotAdvertiseOrRestoreAnEarlierPairingsDraft() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let fixture = try FixtureHost.folder(in: folder.url)
    let wire = FixtureDialer(world: FixtureWorld())
    let model = PhoneModel(
        records: fixture.records, pairing: fixture.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in wire }, hasTailnet: { true }, timing: phoneTestTiming)
    let start = PhoneWorkspaceStart(model: model)
    model.start()
    await phoneEventually("two projects on the same Mac") { start.projects.count == 2 }
    let original = try #require(start.projects.first)
    let record = try #require(model.hosts.first?.record)
    let only = try #require(start.machines(in: start.projects).first)
    start.filterProjects(on: only)
    #expect(start.filter == nil)
    let title = start.projectTitle(original, in: start.projects)
    start.choose(original, titled: title, on: nil)
    start.draft = "For the original pairing"

    var replacement = record
    replacement.deviceID = BastionID.make()
    model.add(replacement)
    await phoneEventually("replacement pairing") { start.projects.first?.id.deviceID == replacement.deviceID }
    let current = try #require(start.projects.first { $0.id.projectID == original.id.projectID })
    #expect(!start.canReview && !start.canCreate)
    #expect(start.projectTitle(current, in: start.projects) == title)
    start.choose(current, titled: title, on: nil)
    #expect(start.target == current && start.draft.isEmpty)
    start.choose(original, titled: title + " · Draft", on: nil)
    #expect(start.target == current && start.draft.isEmpty)

    model.add(record)
    await phoneEventually("original pairing") { start.projects.first?.id.deviceID == record.deviceID }
    let resumed = try #require(start.projects.first { $0.id.projectID == original.id.projectID })
    #expect(start.projectTitle(resumed, in: start.projects) == title + " · Draft")
    start.choose(resumed, titled: title + " · Draft", on: nil)
    #expect(start.draft == "For the original pairing" && start.canReview)
    await model.stop()
}

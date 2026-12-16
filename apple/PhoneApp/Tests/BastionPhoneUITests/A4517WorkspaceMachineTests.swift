import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4517_unavailablePreferenceCanBeClearedWithoutAskingTheHost() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let suite = BastionID.make()
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = setup.model
    model.loadModelPreferences(defaults)
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    await setup.host.set(snapshot: snapshot)
    model.start()
    let start = PhoneWorkspaceStart(model: model)
    await phoneEventually("Verified workspace Mac") { PhoneWorkspaceMachineDefault(model)?.machines.count == 1 }
    let initial = try #require(PhoneWorkspaceMachineDefault(model))
    let mac = try #require(initial.machines.first)
    let visit = UUID()
    #expect(!initial.choose(mac, in: model, visit: visit, current: nil))
    #expect(!initial.choose(mac, in: model, visit: visit, current: UUID()))
    #expect(initial.choose(mac, in: model, visit: visit, current: visit))
    let entries = try #require(defaults.persistentDomain(forName: suite))
    #expect(entries.count == 1 && entries.values.first as? String == mac.fingerprint)
    start.applyInitialMachine()
    #expect(start.filter == nil && start.target == nil && !start.canCreate)
    let prior = try #require(PhoneWorkspaceMachineDefault(model))
    #expect(prior.selected == mac)
    model.modelListsConnection[mac.link.source.recordID, default: 0] += 1
    #expect(!prior.choose(nil, in: model, visit: visit, current: visit))
    #expect(PhoneWorkspaceMachineDefault(model)?.selected?.fingerprint == mac.fingerprint)
    let commands = await setup.host.commands
    #expect(!commands.contains {
        switch $0 {
        case .createWorkspace, .createChat, .sendPrompt: true
        default: false
        }
    })
    await model.stop()
    let unavailable = try #require(PhoneWorkspaceMachineDefault(model))
    #expect(unavailable.saved == mac.fingerprint && unavailable.selected == nil)
    #expect(!unavailable.choose(mac, in: model, visit: visit, current: visit))
    #expect(unavailable.choose(nil, in: model, visit: visit, current: visit))
    #expect(PhoneWorkspaceMachineDefault(model)?.saved == nil)
}

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a4517_sameNameMacFiltersOnlyANewUnscopedSheetAndCannotFollowAReplacementPair() async throws {
    let folder = try PhoneTempFolder().make()
    var work = FixtureToolComparison.record
    work.name = FixtureHost.record.name
    try folder.records.save([FixtureHost.record, work])
    let homeWorld = FixtureWorld()
    let workWorld = FixtureWorld()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { url in
            url == FixtureHost.awayEndpoint ? FixtureDialer(world: workWorld, comparison: .work) :
                FixtureDialer(world: homeWorld, comparison: .home)
        }, hasTailnet: { true }, timing: phoneTestTiming)
    let suite = BastionID.make()
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    model.loadModelPreferences(defaults)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    let start = PhoneWorkspaceStart(model: model)
    await phoneEventually("Two live project destinations") { start.machines(in: start.projects).count == 2 }
    let original = try #require(PhoneWorkspaceMachineDefault(model))
    let home = try #require(original.machines.first { $0.link.source.recordID == FixtureHost.recordID })
    let other = try #require(original.machines.first { $0.link.source.recordID == work.id })
    let visit = UUID()
    #expect(home.label != other.label)
    #expect(original.choose(other, in: model, visit: visit, current: visit))
    #expect(!original.choose(home, in: model, visit: visit, current: visit))
    start.applyInitialMachine()
    #expect(start.filter?.label == other.label && start.target == nil && !start.canCreate)
    let project = try #require(start.visibleProjects(in: start.projects).first)
    #expect(project.id.recordID == work.id && !start.canReview)
    start.choose(project, titled: start.projectTitle(project, in: start.projects), on: start.filter)
    start.draft = "For Work"
    start.filterProjects(on: nil)
    let picked = try #require(PhoneWorkspaceMachineDefault(model))
    #expect(picked.choose(home, in: model, visit: visit, current: visit))
    start.applyInitialMachine()
    #expect(start.target == project && start.draft == "For Work" && start.filter == nil)
    let fresh = PhoneWorkspaceStart(model: model)
    fresh.applyInitialMachine()
    #expect(fresh.filter?.label == home.label && fresh.target == nil)
    let before = try #require(PhoneWorkspaceMachineDefault(model))
    var replacement = FixtureHost.record
    replacement.deviceID = BastionID.make()
    model.add(replacement)
    await phoneEventually("Fresh pair with matching Mac and project IDs") {
        PhoneWorkspaceMachineDefault(model)?.machines.contains { $0.link.device == replacement.deviceID } == true
    }
    let replaced = try #require(PhoneWorkspaceMachineDefault(model))
    #expect(replaced.saved == home.fingerprint && replaced.selected == nil)
    #expect(!before.choose(other, in: model, visit: visit, current: visit))
    #expect(fresh.visibleProjects(in: fresh.projects).isEmpty)
    let unscoped = PhoneWorkspaceStart(model: model)
    unscoped.applyInitialMachine()
    #expect(unscoped.filter == nil && unscoped.target == nil)
    #expect(start.target == project && start.draft == "For Work")
}
#endif

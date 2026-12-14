import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor private func a4139Setup() async throws -> A710Setup {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    var snapshot = phoneSnapshot(workspace: BastionID.make())
    snapshot.projects[0].projectID = BastionID.make()
    snapshot.projects[0].createdMs = 1
    snapshot.projects[0].kind = .git
    snapshot.workspaces[0].projectID = snapshot.projects[0].projectID
    snapshot.workspaces[0].createdMs = 2
    snapshot.workspaces[0].state = .archived
    snapshot.workspaces[0].archivedMs = 3
    snapshot.chats = []
    await setup.host.set(snapshot: snapshot)
    setup.model.start()
    setup.model.setActive(true, chatID: nil)
    await phoneEventually("Mac with only an archived workspace") {
        setup.model.hosts.first?.work.workspaces.first?.state == .archived && setup.model.hosts.first?.catchingUp == false
    }
    return setup
}

private func a4139Commands(_ host: PhoneTestHost) async -> [BNCommand.OneOf_Body] {
    await host.commands.filter {
        switch $0 {
        case .listSavedArtifacts, .changeSavedArtifact, .readSavedArtifact, .readWorkspaceArtifact, .readFile,
             .listArchivedArtifacts, .readArchivedArtifact, .saveArchivedArtifact, .restoreWorkspace: true
        default: false
        }
    }
}

@MainActor @Test func a4139_archivedOnlyMacNeedsAnExplicitVisitAndValidatesEachArchive() async throws {
    let setup = try await a4139Setup()
    defer { Task { await setup.end() } }
    let model = setup.model
    let store = PhoneMachineHealth.live(model)
    let values = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date())
    let mac = try #require(values.machines.first)
    let choice = try #require(PhoneMachineDetails.Selection(mac, store: store))
    let visit = try #require(PhoneMachineArtifacts(choice, model: model))
    let watches = await setup.host.subscribes
    var active = visit.id
    let access = visit.library { active == visit.id }
    #expect(access.workspace == nil && values.workspaces.isEmpty && model.chat == nil)
    let archive = try #require(access.archives().first)
    let space = archive.workspace
    let browser = ArchivedArtifactBrowser(source: archive, access: access)
    #expect(browser.current && access.resolve(space.workspaceID) == space)
    #expect(try await access.check(space) == choice.link.commandGeneration)
    #expect(await a4139Commands(setup.host).isEmpty)
    var changed = space
    changed.archivedMs += 1
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = changed })
    await phoneEventually("Newer archive") { access.archives().first?.workspace == changed }
    #expect(!browser.current)
    await #expect(throws: ConnectionError.stopped) { try await browser.load() }
    await #expect(throws: ConnectionError.stopped) { try await access.check(space) }
    active = try #require(PhoneMachineArtifacts(choice, model: model)).id
    #expect(access.archives().isEmpty && access.resolve(changed.workspaceID) == nil)
    await #expect(throws: ConnectionError.stopped) { try await access.checkLibrary() }

    let current = visit.library { true }
    model.setActive(false, chatID: nil)
    #expect(!visit.current && current.archives().isEmpty)
    await #expect(throws: ConnectionError.stopped) { try await current.checkLibrary() }
    model.setActive(true, chatID: nil)
    #expect(await setup.host.subscribes == watches)
    model.add(setup.record)
    await phoneEventually("Replacement connection") {
        guard let next = PhoneMachineDetails.Selection(mac, store: store) else { return false }
        return next.link.source.connection != choice.link.source.connection
    }
    #expect(PhoneMachineArtifacts(choice, model: model) == nil)
    await #expect(throws: ConnectionError.stopped) { try await current.checkLibrary() }
    #expect(await a4139Commands(setup.host).isEmpty)
}

#if os(macOS)
@MainActor @Observable private final class A4139Presentation {
    var selected: PhoneMachineArtifacts?
    var visible = true
}

@MainActor @Test func a4139_narrowMachineControlOpensOnlySavedAndClosesOnCoverage() async throws {
    let setup = try await a4139Setup()
    defer { Task { await setup.end() } }
    let model = setup.model
    let store = PhoneMachineHealth.live(model)
    let values = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date())
    let mac = try #require(values.machines.first)
    let choice = try #require(PhoneMachineDetails.Selection(mac, store: store))
    var details = try #require(PhoneMachineDetails(mac, selection: choice, store: store))
    let owner = A4139Presentation()
    details.artifacts = { owner.selected = PhoneMachineArtifacts(choice, model: model) }
    let (window, root) = PhoneSnapshot.laidOutView(of: details.frame(width: 248), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let button = try #require(a3012Nodes(root).first { $0.id == "machines.details." + mac.id + ".artifacts" })
    #expect(button.object.accessibilityLabel?()?.contains(mac.machine.name) == true)
    #expect(owner.selected == nil)
    #expect(await a4139Commands(setup.host).isEmpty)
    #expect(button.press())
    let visit = try #require(owner.selected)
    let sheet = PhoneMachineArtifactsSheet(visit: visit, presented: Binding(get: { owner.selected }, set: { owner.selected = $0 }),
                                           visible: { owner.visible })
        .environment(\.scenePhase, .active)
    let (library, screen) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: .large)
    defer { library.orderOut(nil) }
    await phoneEventually("Saved metadata requested once") {
        screen.layoutSubtreeIfNeeded()
        return await !a4139Commands(setup.host).isEmpty
    }
    #expect(await a4139Commands(setup.host) == [.listSavedArtifacts(.init())])
    owner.visible = false
    await phoneEventually("A covering presentation dismisses the library") {
        screen.layoutSubtreeIfNeeded()
        return owner.selected == nil
    }
    #expect(model.chat == nil)
}
#endif

#if os(macOS) && DEBUG
@MainActor @Test func a4139_switchingMacsMovesTheArtifactsControlButNeverOpensIt() async throws {
    let folder = try PhoneTempFolder().make()
    try folder.records.save([FixtureHost.record, FixtureToolComparison.record])
    let metrics = FixtureMachineLoad(factsEnabled: true)
    let home = FixtureWorld(machineLoad: metrics)
    let work = FixtureWorld(machineLoad: metrics)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { url in
            url == FixtureHost.awayEndpoint ? FixtureDialer(world: work, comparison: .work) :
                FixtureDialer(world: home, comparison: .home)
        }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    model.setActive(true, chatID: nil)
    defer { Task { await model.stop(); folder.remove() } }
    await phoneEventually("Two Macs") {
        model.hosts.count == 2 && model.hosts.allSatisfy { $0.state == .ready && !$0.catchingUp }
    }
    let rows = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    var actions = WorkspacesActions.none
    actions.machineHealth = PhoneMachineHealth.live(model)
    let list = MachinesSheetList(machines: rows, actions: actions, terminalModel: model, visible: { true })
        .environment(\.scenePhase, .active).frame(width: 320)
    let (window, root) = PhoneSnapshot.laidOutView(of: list, dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    func controls() -> [String] {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).compactMap(\.id).filter { $0.hasSuffix(".artifacts") }
    }
    #expect(controls().isEmpty)
    for mac in rows {
        let button = try #require(a3012Nodes(root).first { $0.id == "machines.row." + mac.id })
        #expect(button.press())
        await phoneEventually("Only the selected Mac offers Artifacts") {
            controls() == ["machines.details." + mac.id + ".artifacts"]
        }
    }
    #expect(await metrics.reads == 0)
    #expect(model.chat == nil && model.terminal == nil)
}
#endif

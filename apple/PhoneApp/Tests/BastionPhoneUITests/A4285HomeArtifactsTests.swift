import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor private func a4285Setup() async throws -> A710Setup {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    await setup.host.set(snapshot: BNHostSnapshot())
    setup.model.start()
    setup.model.setActive(true, chatID: nil)
    await phoneEventually("paired Mac with no workspaces") {
        guard let host = setup.model.hosts.first else { return false }
        return host.state == .ready && !host.catchingUp && host.host.epoch != nil && host.commandGeneration > 0
    }
    return setup
}

private func a4285Commands(_ host: PhoneTestHost) async -> [BNCommand.OneOf_Body] {
    await host.commands.filter {
        switch $0 {
        case .listSavedArtifacts, .changeSavedArtifact, .readSavedArtifact, .readWorkspaceArtifact, .readFile,
             .listArchivedArtifacts, .readArchivedArtifact, .saveArchivedArtifact, .restoreWorkspace: true
        default: false
        }
    }
}

@MainActor @Test func a4285_pickerRejectsAmbiguousOrStaleRowsAndRenewedConnections() async throws {
    let setup = try await a4285Setup()
    defer { Task { await setup.end() } }
    let model = setup.model
    let store = PhoneMachineHealth.live(model)
    let rows = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let mac = try #require(rows.first)
    func choices(_ machines: [PhoneMachineRow]) -> [PhoneMachineDetails.Selection] {
        PhoneHomeArtifacts(model: model, machines: machines, store: store, visible: { true }).choices
    }
    let original = try #require(choices(rows).first)
    #expect(choices([mac, mac]).isEmpty)
    var duplicate = mac
    duplicate.recordID = "another"
    duplicate.machine.name = mac.machine.name.uppercased()
    duplicate.link = .connecting
    #expect(choices([mac, duplicate]).isEmpty)
    var stale = mac
    stale.address += "-old"
    #expect(choices([stale]).isEmpty)
    stale = mac
    stale.link = .connecting
    #expect(choices([stale]).isEmpty)
    #expect(PhoneHomeArtifacts(model: model, machines: rows, store: nil, visible: { true }).choices.isEmpty)
    let visit = try #require(PhoneMachineArtifacts(original, model: model))
    let library = visit.library { true }
    #expect(library.workspace == nil && library.archives().isEmpty)
    model.add(setup.record)
    await phoneEventually("fresh Mac identity") {
        guard let fresh = choices(rows).first else { return false }
        return fresh.link.source.connection != original.link.source.connection
    }
    #expect(!visit.current && PhoneMachineArtifacts(original, model: model) == nil)
    await #expect(throws: ConnectionError.stopped) { try await library.checkLibrary() }
    model.setActive(false, chatID: nil)
    #expect(choices(rows).isEmpty)
    #expect(await a4285Commands(setup.host).isEmpty)
}

#if os(macOS)
@MainActor @Observable private final class A4285Coverage {
    var visible = true
}

@MainActor @Test func a4285_narrowHomeShowsOneShortcutAndOnlyATapOnTheMacReadsSaved() async throws {
    let setup = try await a4285Setup()
    defer { Task { await setup.end() } }
    let model = setup.model
    let store = PhoneMachineHealth.live(model)
    let rows = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let mac = try #require(rows.first)
    let values = PhoneHomeValues.of(rows: [], needsYou: 1, machines: rows)
    let home = PhoneHomeScreen(values: values, memoryModel: model, machineHealth: store)
        .environment(\.phoneCommandOpen, {}).frame(width: 284)
    let (window, root) = PhoneSnapshot.laidOutView(of: home, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.close() }
    let buttons = a3012Nodes(root)
    for id in ["home.memory", "home.habits", "home.artifacts", "home.commands", "home.talk", "home.needsYou"] {
        #expect(buttons.count { $0.id == id } == 1)
    }
    let cover = A4285Coverage()
    let page = PhoneHomeArtifacts(model: model, machines: rows, store: store, visible: { cover.visible })
        .environment(\.scenePhase, .active).frame(width: 284)
    let (sheet, view) = PhoneSnapshot.laidOutView(of: page, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { sheet.close() }
    @MainActor func node(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == id }
    }
    let choice = "home.artifacts.machine." + mac.id
    let button = try #require(node(choice))
    #expect(button.object.accessibilityLabel?()?.contains(mac.machine.name) == true)
    #expect(node("home.artifacts.done") != nil && node("artifacts.close") == nil)
    #expect(await a4285Commands(setup.host).isEmpty)
    try #require(button.press())
    await phoneEventually("Saved opened with the existing Archived control") { node("artifacts.archived") != nil }
    try #require(node("artifacts.archived")?.press() == true)
    await phoneEventually("Archived workspaces") { node("artifacts.library") != nil }
    try #require(node("artifacts.close")?.press() == true)
    await phoneEventually("Back to the picker") { node(choice) != nil && node("artifacts.close") == nil }
    #expect(await a4285Commands(setup.host) == [.listSavedArtifacts(.init())])
    try #require(node(choice)?.press() == true)
    await phoneEventually("a new, explicit Saved visit") { node("artifacts.archived") != nil }
    cover.visible = false
    await phoneEventually("retire the covered visit") { node("home.artifacts.unavailable") != nil }
    cover.visible = true
    await phoneEventually("no automatic selection on return") { node(choice) != nil && node("artifacts.close") == nil }
    #expect(await a4285Commands(setup.host) == [.listSavedArtifacts(.init()), .listSavedArtifacts(.init())])
    #expect(!window.isVisible && !sheet.isVisible && model.chat == nil && model.terminal == nil)
}
#endif

#if os(macOS) && DEBUG
@MainActor @Test func a4285_eachExplicitSelectionShowsOnlyTheChosenMac() async throws {
    let folder = try PhoneTempFolder().make()
    try folder.records.save([FixtureHost.record, FixtureToolComparison.record])
    let home = FixtureWorld(), work = FixtureWorld()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { url in
            url == FixtureHost.awayEndpoint ? FixtureDialer(world: work, comparison: .work) :
                FixtureDialer(world: home, comparison: .home)
        }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    model.setActive(true, chatID: nil)
    defer { Task { await model.stop(); folder.remove() } }
    let store = PhoneMachineHealth.live(model)
    func picker() -> PhoneHomeArtifacts {
        let rows = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
        return PhoneHomeArtifacts(model: model, machines: rows, store: store, visible: { true })
    }
    await phoneEventually("two independently verified Macs") { picker().choices.count == 2 }
    let page = picker()
    let (window, root) = PhoneSnapshot.laidOutView(of: page.environment(\.scenePhase, .active), dynamicTypeSize: .large)
    defer { window.close() }
    @MainActor func nodes() -> [A3012Node] {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root)
    }
    for choice in page.choices {
        let id = "home.artifacts.machine." + choice.link.source.recordID
        await phoneEventually("picker without a retained page") { nodes().contains { $0.id == id } }
        try #require(nodes().first { $0.id == id }?.press() == true)
        await phoneEventually("the selected Mac's library") {
            let shown = nodes()
            return shown.contains { $0.id == "artifacts.close" } && shown.contains { node in
                let value: String? = node.object.accessibilityValue?() ?? nil
                return value == choice.machine.name || node.object.accessibilityLabel?() == choice.machine.name
            }
        }
        try #require(nodes().first { $0.id == "artifacts.close" }?.press() == true)
    }
    #expect(!window.isVisible && model.chat == nil && model.terminal == nil)
}
#endif

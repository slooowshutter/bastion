import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

private func sample4232() -> BNHostSnapshot {
    let workspace = BastionID.make()
    var snapshot = phoneSnapshot(workspace: workspace, name: "Checkout")
    snapshot.projects[0].projectID = BastionID.make()
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].projectID = snapshot.projects[0].projectID
    snapshot.workspaces[0].createdMs = 2
    snapshot.terminals = [.with {
        $0.terminalID = BastionID.make()
        $0.workspaceID = workspace
        $0.epoch = 1
        $0.createdMs = 3
        $0.state = .running
        $0.title = "Private title"
        $0.name = "Private tab"
        $0.folder = "/private/folder"
        $0.foregroundCommand = true
    }]
    var older = snapshot.terminals[0]
    older.terminalID = BastionID.make()
    older.createdMs = 4
    older.workspaceID = ""
    older.clearForegroundCommand()
    snapshot.terminals.append(older)
    return snapshot
}

@MainActor @Test func a4232_liveChecksArePassiveAndSeparateFromWorkingChats() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let snapshot = sample4232()
    await setup.host.set(snapshot: snapshot)
    let model = setup.model
    let store = PhoneMachineHealth.live(model)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current terminals") {
        model.hosts.first?.catchingUp == false && model.hosts.first?.host.terminals.count == 2
    }
    let machines = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let mac = try #require(machines.first)
    let selection = try #require(PhoneMachineDetails.Selection(mac, store: store))
    func details() -> PhoneMachineDetails? { PhoneMachineDetails(mac, selection: selection, store: store) }
    func summary() -> String? { store.detailsLink(mac)?.host.host.terminalActivity()?.machinesLine }
    let initial = try #require(details())
    #expect(initial.activity.isEmpty && mac.working == 0 && mac.workLine == "1 workspace")
    #expect(initial.terminals.map(\.line) == ["Terminal 1 · Checkout · Running at last check"])
    #expect(summary() == "1 terminal running a command · partial check")
    let watches = await setup.host.subscribes
    #if os(macOS)
    var actions = WorkspacesActions.none
    actions.machineHealth = store
    let list = MachinesSheetList(machines: machines, actions: actions)
        .environment(\.scenePhase, .active).frame(width: 320)
    let (window, root) = PhoneSnapshot.laidOutView(of: list, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }
    }
    let rowID = "machines.row." + mac.id
    let itemID = "machines.details.\(mac.id).terminal." + snapshot.terminals[0].terminalID
    let button = try #require(node(rowID))
    #expect(button.object.accessibilityLabel?()?.contains("1 terminal running a command · partial check") == true)
    try #require(button.press())
    await phoneEventually("Running terminal") { node(itemID) != nil }
    let item = try #require(node(itemID))
    #expect(item.object.accessibilityLabel?() == "Terminal 1 · Checkout · Running at last check")
    #expect(!item.press())
    #endif

    var second = snapshot.terminals[1]
    second.foregroundCommand = true
    try await setup.host.pushHostEvent(.with { $0.terminalUpserted = second })
    await phoneEventually("Both terminals checked") { summary() == "2 terminals running commands at last check" }
    #expect(details()?.terminals.last?.line == "Terminal 2 · Running at last check")
    for var terminal in snapshot.terminals {
        terminal.foregroundCommand = false
        try await setup.host.pushHostEvent(.with { $0.terminalUpserted = terminal })
    }
    await phoneEventually("Complete check") { summary() == "No terminal commands running at last check" }
    #expect(details()?.terminals.isEmpty == true)
    #if os(macOS)
    await phoneEventually("Updated row") {
        node(itemID) == nil && node(rowID)?.object.accessibilityLabel?()?.contains("No terminal commands running") == true
    }
    #endif
    try await setup.host.pushHostEvent(.with { $0.terminalUpserted = snapshot.terminals[1] })
    await phoneEventually("No confirmed positives") { summary() == "Terminal check incomplete" }
    var first = snapshot.terminals[0]
    first.clearForegroundCommand()
    try await setup.host.pushHostEvent(.with { $0.terminalUpserted = first })
    await phoneEventually("Missing samples") { summary() == nil }
    #expect(await setup.host.subscribes == watches)
    let commands = await setup.host.commands.filter { if case .setPresence = $0 { false } else { true } }
    #expect(commands.isEmpty)
    #expect(model.terminal == nil && model.chat == nil)
    var offline = mac
    offline.link = .problem(.unreachable)
    #expect(PhoneMachineDetails(offline, selection: selection, store: store) == nil)
    model.modelListsConnection[mac.id, default: 0] += 1
    #expect(details() == nil)
}

@MainActor @Test func a4232_unverifiedWorkspaceLeavesOnlyNeutralTerminalLabels() throws {
    let sample = sample4232()
    var mac = NeedsYouChiefSample.host
    mac.record.firstHostID = "paired"
    mac.host.epoch = 1
    mac.host.terminals = sample.terminals.map { TerminalRecord($0) }
    mac.work.workspaces = sample.workspaces
    mac.work.projects = sample.projects
    let link = Connection(dialer: FixtureDialer(), credentials: Credentials(deviceID: BastionID.make(), token: "", build: "test"))
    let changes: [(inout PhoneHost) -> Void] = [
        { $0.work.workspaces += $0.work.workspaces }, { $0.work.projects += $0.work.projects },
        { $0.work.workspaces[0].title = "/not/a/workspace" }, { $0.work.workspaces[0].createdMs = 5 },
        { $0.work.workspaces[0].moveID = BastionID.make() }, { $0.work.workspaces[0].state = .archived }
    ]
    for edit in changes {
        var host = mac
        edit(&host)
        let current = try #require(PhoneMachineLink(host.id, hosts: [host], connection: link, generation: 1))
        #expect(PhoneMachineDetails.Terminal.running(on: current).map(\.line) == ["Terminal 1 · Running at last check"])
    }
}

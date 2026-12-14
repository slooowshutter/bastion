import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

private func a3835Sample() -> BNHostSnapshot {
    var sample = phoneSnapshot(workspace: BastionID.make(), name: "Preview")
    sample.projects[0].projectID = BastionID.make()
    sample.projects[0].kind = .git
    sample.projects[0].createdMs = 1
    sample.workspaces[0].projectID = sample.projects[0].projectID
    sample.workspaces[0].createdMs = 2
    sample.ports = [.with { report in
        report.workspaceID = sample.workspaces[0].workspaceID
        report.ports = [.with { $0.port = 3000; $0.pid = 74; $0.command = "node"; $0.address = "127.0.0.1" }]
        report.sources = [.with { $0.port = 3000; $0.pid = 74; $0.tree = .terminal }]
    }]
    return sample
}

@Test func a3835_neverUseArgumentsPathsOrLongCommandsInALabel() {
    for name in ["", "/tmp/service", "node private.js", "https://example.invalid", "name\u{202e}",
                 String(repeating: "A", count: Limits.portCommandMaxChars + 1)] {
        let listener = BNListeningPort.with { $0.command = name }
        #expect(PhoneRunningServers.Listener(listener, tree: nil).command == "Server")
    }
}

@MainActor @Test func a3835_useOnlyTheVerifiedMachineAndCurrentWorkspaceAndDiscardAGap() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let snapshot = a3835Sample()
    await setup.host.set(snapshot: snapshot)
    let model = setup.model
    let record = setup.record
    model.start()
    model.setActive(true, chatID: nil)
    setup.notifier.sceneChanged(active: true)
    await phoneEventually("Running servers in host reset") { model.hosts.first?.runningServers != nil }
    var host = try #require(model.hosts.first)
    let saved = try #require(host.runningServers)
    let connection = try #require(model.connection(ofRecord: record.id))
    let revision = model.modelListsConnection[record.id, default: 0]
    func current(_ change: (inout PhoneHost) -> Void) -> [PhoneRunningServers.Workspace] {
        var changed = host
        change(&changed)
        guard let link = PhoneMachineLink(record.id, hosts: [changed], connection: connection, generation: revision) else { return [] }
        return saved.rows(on: link)
    }
    let row = try #require(current { _ in }.first)
    #expect(row.name == "Preview" && row.project == "bastion")
    #expect(row.listeners.first?.command == "node" && row.listeners.first?.tree == "Terminal process")
    let edits: [(inout PhoneHost) -> Void] = [
        { $0.state = .disconnected }, { $0.catchingUp = true }, { $0.record.deviceID = "another" },
        { $0.record.firstHostID = BastionID.make() }, { $0.commandGeneration += 1 },
        { $0.host.epoch = ($0.host.epoch ?? 0) &+ 1 },
        { $0.work.projects[0].createdMs += 1 }, { $0.work.projects[0].chief = true },
        { $0.work.projects.append(snapshot.projects[0]) }, { $0.work.workspaces.append(snapshot.workspaces[0]) },
        { $0.work.workspaces[0].createdMs += 1 }, { $0.work.workspaces[0].archivedMs = 123 },
        { $0.work.workspaces[0].movedToHostID = BastionID.make() }, { $0.work.workspaces[0].state = .moving },
        { $0.work.workspaces[0].portBase += 1 }, { $0.work.workspaces[0].name = "https://example.invalid" }
    ]
    for edit in edits { #expect(current(edit).isEmpty) }

    let original = host.host.seq
    func receive(_ message: BNHostMessage) {
        let previous = host.host.seq
        let effect = HostStore.reduce(&host.host, message)
        host.receiveServers(message, previousSequence: previous, effect: effect, connection: connection, generation: revision)
    }
    var removed = BNHostMessage()
    removed.hostEvent.seq = original
    removed.hostEvent.workspaceRemoved.id = row.id
    receive(removed)
    #expect(host.runningServers == saved)
    removed.hostEvent.seq = original + 2
    receive(removed)
    #expect(host.runningServers == nil)
    removed.hostEvent.seq = original + 1
    receive(removed)
    #expect(host.runningServers == nil)
    var reset = BNHostMessage()
    reset.resumeReset.host.snapshot = snapshot
    reset.resumeReset.host.seq = original + 3
    reset.resumeReset.epoch = host.host.epoch ?? 0
    receive(reset)
    #expect(host.runningServers == saved)
    reset.resumeReset.host.snapshot.ports.append(snapshot.ports[0])
    receive(reset)
    #expect(host.runningServers?.workspaces.isEmpty == true)
}

@MainActor @Test func a3835_liveMetadataChangesDoNotRequestMoreHealthOrNetworkData() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let snapshot = a3835Sample()
    await setup.host.set(snapshot: snapshot)
    let model = setup.model
    let record = setup.record
    model.start()
    setup.model.setActive(true, chatID: nil)
    setup.notifier.sceneChanged(active: true)
    let id = snapshot.workspaces[0].workspaceID
    func first() -> PhoneRunningServers.Listener? {
        model.hosts.first?.runningServers?.workspaces[id]?.listeners.first
    }
    await phoneEventually("Terminal listener from host reset") { first()?.tree == "Terminal process" }
    let subscriptions = await setup.host.subscribes
    #if os(macOS)
    let row = PhoneMachineRow(recordID: record.id, machine: PhoneRoot.machine(of: record),
                              address: PairingAddress.text(of: record.endpoint), link: .connected)
    let panel = PhoneRunningPanel(mac: row, model: model).environment(\.scenePhase, .active).frame(width: 320)
    let (window, view) = PhoneSnapshot.laidOutView(of: panel, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == id }
    }
    let button = "machines.running." + record.id
    let port = "running.port.\(id).3000"
    await phoneEventually("Running button") { node(button) != nil }
    #expect(node(port) == nil)
    let toggle = try #require(node(button))
    #expect(toggle.press())
    await phoneEventually("Expanded") { node(port) != nil }
    #endif
    var report = snapshot.ports[0]
    report.sources[0].tree = .agent
    try await setup.host.pushHostEvent(.with { $0.workspacePorts = report })
    await phoneEventually("Metadata-only update") { first()?.tree == "Agent process" }
    report.sources[0].pid = 999
    try await setup.host.pushHostEvent(.with { $0.workspacePorts = report })
    await phoneEventually("Unmatched PID") { first()?.command == "node" && first()?.tree == nil }
    #if os(macOS)
    #expect(node(port) != nil)
    #endif
    var space = snapshot.workspaces[0]
    space.state = .archived
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = space })
    await phoneEventually("Workspace archived") { first() == nil }
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = snapshot.workspaces[0] })
    await phoneEventually("Workspace restored") { model.hosts.first?.work.workspaces.first?.state == .ready }
    #expect(first() == nil)
    #expect(await setup.host.subscribes == subscriptions)
    let reads = await setup.host.commands.filter { command in
        switch command {
        case .readMachineHealth, .readMachineLoad, .readMachineFacts: true
        default: false
        }
    }
    #expect(reads.isEmpty)
    await model.stop()
    #expect(model.hosts.first?.runningServers == nil)
}

import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

private func a4349Snapshot() -> BNHostSnapshot {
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

@MainActor @Test func a4349_duplicateNamesAndPortNumbersStayScopedToVerifiedMacs() throws {
    var sample = a4349Snapshot()
    var project = sample.projects[0]
    project.projectID = BastionID.make()
    project.name = "Atlas"
    sample.projects.append(project)
    var second = sample.workspaces[0]
    second.workspaceID = BastionID.make()
    second.projectID = project.projectID
    sample.workspaces.append(second)
    var report = sample.ports[0]
    report.workspaceID = second.workspaceID
    report.ports.append(.with { $0.port = 8080; $0.pid = 75; $0.command = "private arguments" })
    sample.ports.append(report)
    let connections = (0..<2).map { _ in
        Connection(dialer: FixtureDialer(), credentials: Credentials(deviceID: BastionID.make(), token: "", build: "test"))
    }
    let hosts = try connections.enumerated().map { index, connection in
        var host = NeedsYouChiefSample.host
        host.record.id = "mac-\(index)"
        host.record.name = "Studio"
        host.record.firstHostID = BastionID.make()
        host.host.epoch = 1
        host.commandGeneration = 1
        host.work = WorkState()
        host.work.projects = sample.projects
        host.work.workspaces = sample.workspaces
        let link = try #require(PhoneMachineLink(host.id, hosts: [host], connection: connection, generation: 1))
        var servers = PhoneRunningServers(machine: link.id)
        var reset = BNHostMessage()
        reset.resumeReset.host.snapshot = sample
        servers.receive(reset, work: host.work)
        host.runningServers = servers
        return host
    }
    let machines = hosts.map { PhoneMachineRow(recordID: $0.id, machine: PhoneRoot.machine(of: $0.record),
                                              address: PairingAddress.text(of: $0.record.endpoint), link: .connected) }
    func groups(_ current: [PhoneHost], using links: [Connection]) -> [PhoneHomeRunning.Mac] {
        PhoneHomeRunning(machines: machines) { machine in
            guard let index = current.firstIndex(where: { $0.id == machine.id }) else { return nil }
            return PhoneMachineLink(machine.id, hosts: current, connection: links[index], generation: 1)
        }.groups
    }
    let macs = groups(hosts, using: connections)
    #expect(macs.map(\.title) == ["Studio · 1", "Studio · 2"])
    #expect(macs.map(\.ports) == [2, 2])
    for mac in macs {
        #expect(mac.rows.map(\.id) == [second.workspaceID, sample.workspaces[0].workspaceID])
        #expect(mac.rows.map(\.project) == ["Atlas", "bastion"])
        #expect(mac.rows.first?.listeners.last?.command == "Server")
        #expect(mac.rows.first?.listeners.last?.tree == nil)
    }
    #expect(groups(hosts, using: Array(connections.reversed())).isEmpty)
    var changed = hosts
    changed[0].host.epoch = 2
    #expect(groups(changed, using: connections).map(\.id) == [hosts[1].id])
    changed[0].record.firstHostID = hosts[1].record.firstHostID
    #expect(groups(changed, using: connections).isEmpty)
}

#if os(macOS)
@MainActor @Observable private final class A4349Scene {
    var phase: ScenePhase = .active
}

private struct A4349Screen: View {
    let scene: A4349Scene
    let running: PhoneHomeRunning

    var body: some View { running.environment(\.scenePhase, scene.phase).frame(width: 284) }
}

@MainActor @Test func a4349_narrowDisclosureClosesInBackgroundAndFollowsTheFeedWithoutReads() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let snapshot = a4349Snapshot()
    await setup.host.set(snapshot: snapshot)
    let model = setup.model
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Host snapshot") { model.hosts.first?.runningServers != nil }
    let watches = await setup.host.subscribes
    let machines = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let store = PhoneMachineHealth.live(model)
    let scene = A4349Scene()
    let running = PhoneHomeRunning(machines: machines, link: store.detailsLink)
    let screen = A4349Screen(scene: scene, running: running)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }
    }
    let button = "home.running"
    let port = "running.port.\(setup.record.id).\(snapshot.workspaces[0].workspaceID).3000"
    let toggle = try #require(node(button))
    #expect(toggle.object.accessibilityLabel?()?.contains("1 listening port on 1 Mac") == true)
    #expect(node(port) == nil)
    #expect(toggle.press())
    await phoneEventually("User opens the list") { node(port) != nil }
    scene.phase = .background
    await phoneEventually("Background hides the list") { node(button) == nil && node(port) == nil }
    scene.phase = .active
    await phoneEventually("Foreground starts collapsed") { node(button) != nil && node(port) == nil }
    #expect(node(button)?.press() == true)
    await phoneEventually("Reopened") { node(port) != nil }
    var cleared = BNWorkspacePorts()
    cleared.workspaceID = snapshot.workspaces[0].workspaceID
    try await setup.host.pushHostEvent(.with { $0.workspacePorts = cleared })
    await phoneEventually("Last listener left") { node(button) == nil && node(port) == nil }
    #expect(await setup.host.subscribes == watches)
    #expect(await setup.host.commands.allSatisfy { if case .setPresence = $0 { true } else { false } })
    #expect(model.chat == nil && model.terminal == nil)
}
#endif

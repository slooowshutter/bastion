import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

// Record the normal sheet's health read on the paired test host, supplying only its missing health reply.
private struct A4554Dialer: TransportDialer {
    let host: PhoneTestHost
    var endpoint: URL? { phoneTestURL }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(base: PhoneTestTransport(host: host, dial: dial, wire: wire))
    }

    struct Link: Transport {
        let base: PhoneTestTransport
        func send(_ frame: Data) async throws {
            guard case .message(let message) = try FrameCodec.decodeFromClient(frame),
                  case .command(let command)? = message.body, case .readMachineHealth? = command.body else {
                return try await base.send(frame)
            }
            _ = try await base.host.answer(base.dial, message)
            var reply = BNHostMessage()
            reply.commandResult.commandID = command.commandID
            reply.commandResult.machineHealth = MachineHealthSample.health(.healthy)
            await base.wire.push(try FrameCodec.encode(reply))
        }
        func receive() async throws -> Data? { try await base.receive() }
        func close() async { await base.close() }
    }
}

@MainActor @Test func a4554_twoAgentsInOneWorkspaceAndOnlyTheCurrentPreference() async throws {
    let folder = try PhoneTempFolder().make()
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    var snapshot = phoneSnapshot(chatState: .running)
    snapshot.projects[0].kind = .git
    var child = snapshot.chats[0]
    child.chatID = "child"
    child.parentChatID = snapshot.chats[0].chatID
    snapshot.chats.append(child)
    await host.set(snapshot: snapshot)
    await host.hold("host")
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in A4554Dialer(host: host) },
        hasTailnet: { true }, timing: phoneTestTiming)
    let suite = BastionID.make()
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    model.loadModelPreferences(defaults)
    model.start()
    model.setActive(true, chatID: nil)
    defer { Task { await model.stop(); folder.remove() } }
    let health = PhoneMachineHealth.live(model)
    var actions = WorkspacesActions.none
    actions.machineHealth = health
    func sheet(_ rows: [PhoneMachineRow]? = nil, visible: Bool = true) -> MachinesSheetList {
        let machines = rows ?? PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
        return MachinesSheetList(machines: machines, actions: actions, terminalModel: model, visible: { visible })
    }
    await phoneEventually("Paired but waiting for the initial snapshot") {
        let subscribed = await host.subscribes.contains("host")
        return subscribed && model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == true
    }
    #expect(sheet().connectedSummary(nil) == nil)
    try await host.release("host")
    await phoneEventually("Two current agents") {
        model.hosts.first?.catchingUp == false && model.hosts.first?.work.chats.count == 2
    }
    let list = sheet()
    let mac = try #require(list.machines.first)
    #expect(mac.workspaces == 1 && mac.working == 1)
    #expect(list.connectedSummary(nil) == nil)
    health.readAll(list.machines)
    await phoneEventually("Machine health is current") { health.loadTarget(mac) != nil }
    let preference = try #require(PhoneWorkspaceMachineDefault(model))
    let option = try #require(preference.machines.first)
    let base = "1 Mac connected to this iPhone · 2 agents at work"
    #expect(list.connectedSummary(preference) == base)
    let visit = UUID()
    #expect(preference.choose(option, in: model, visit: visit, current: visit))
    let chosen = try #require(PhoneWorkspaceMachineDefault(model))
    let line = base + " · Home Mac preferred for new workspaces"
    #expect(list.connectedSummary(chosen) == line)
    var stale = mac
    stale.address = "another address"
    #expect(sheet([stale]).connectedSummary(chosen) == nil)
    #expect(sheet([mac, mac]).connectedSummary(chosen) == nil)
    let subscriptions = await host.subscribes

    #if os(macOS)
    let (window, root) = PhoneSnapshot.laidOutView(
        of: list.environment(\.scenePhase, .active).frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func label() -> String? {
        root.layoutSubtreeIfNeeded()
        guard let node = a3012Nodes(root).first(where: { $0.id == "machines.summary" }) else { return nil }
        // AppKit may expose a static text's content as its value instead of its label.
        let value: (() -> Any?)? = node.object.accessibilityValue
        let label = node.object.accessibilityLabel?() ?? ""
        return label.isEmpty ? value?() as? String : label
    }
    #expect(label() == line)
    let (covered, hidden) = PhoneSnapshot.laidOutView(
        of: sheet(visible: false).environment(\.scenePhase, .active), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { covered.orderOut(nil) }
    #expect(!a3012Nodes(hidden).contains { $0.id == "machines.summary" })
    #endif
    child.state = .requiresAction
    try await host.pushHostEvent(.with { $0.chatUpserted = child })
    await phoneEventually("A waiting child is not counted as running") {
        list.connectedSummary(chosen)?.contains("1 agent at work") == true
    }
    #if os(macOS)
    await phoneEventually("The summary updates in place") { label()?.contains("1 agent at work") == true }
    #endif
    model.modelListsConnection[record.id, default: 0] += 1
    #expect(list.connectedSummary(chosen) == nil)
    #expect(await host.subscribes == subscriptions)
    let commands = await host.commands
    #expect(commands.count(where: { if case .readMachineHealth = $0 { true } else { false } }) == 1)
    #expect(!commands.contains {
        switch $0 {
        case .readMachineLoad, .readMachineFacts, .readTailnet, .checkAgent: true
        default: false
        }
    })
}

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a4554_duplicateNamesNeverPutAnAddressInTheSummary() async throws {
    let folder = try PhoneTempFolder().make()
    var work = FixtureToolComparison.record
    work.name = FixtureHost.record.name
    try folder.records.save([FixtureHost.record, work])
    let homeWorld = FixtureWorld(machineLoad: FixtureMachineLoad())
    let workWorld = FixtureWorld(machineLoad: FixtureMachineLoad())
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
    await phoneEventually("Two verified pairings") { PhoneWorkspaceMachineDefault(model)?.machines.count == 2 }
    let preference = try #require(PhoneWorkspaceMachineDefault(model))
    let visit = UUID()
    let option = try #require(preference.machines.first)
    #expect(preference.choose(option, in: model, visit: visit, current: visit))
    let chosen = try #require(PhoneWorkspaceMachineDefault(model))
    #expect(chosen.selected == option)
    let machines = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let store = PhoneMachineHealth.live(model)
    var actions = WorkspacesActions.none
    actions.machineHealth = store
    let list = MachinesSheetList(machines: machines, actions: actions, terminalModel: model)
    store.follow(machines)
    store.read(machines[0].id)
    await phoneEventually("One report is available") { store.loadTarget(machines[0]) != nil }
    #expect(list.connectedSummary(chosen) == nil)
    store.read(machines[1].id)
    await phoneEventually("The second report is available") { store.loadTarget(machines[1]) != nil }
    let summary = try #require(list.connectedSummary(chosen))
    #expect(summary.hasPrefix("2 Macs connected to this iPhone · "))
    #expect(summary == list.connectedSummary(nil) && !summary.contains("preferred"))
    #expect(!machines.contains { !$0.address.isEmpty && summary.contains($0.address) })
}
#endif

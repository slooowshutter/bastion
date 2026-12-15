import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private actor A3637Health {
    var requests: [BNKeepAwake?] = []

    func answer(_ setting: BNKeepAwake?) -> BNMachineHealth {
        requests.append(setting)
        var health = MachineHealthSample.health(.healthy)
        health.keepAwake = setting ?? .off
        if setting == nil {
            health.awakeHeld = false
            health.comeBack = [.with { $0.id = "sleep"; $0.state = .off }]
        }
        return health
    }
}

private struct A3637Dialer: TransportDialer {
    let host: PhoneTestHost
    let health: A3637Health
    var endpoint: URL? { phoneTestURL }
    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), health: health)
    }

    struct Link: Transport {
        let inner: PhoneTestTransport
        let health: A3637Health
        func send(_ frame: Data) async throws {
            if case .message(let request) = try FrameCodec.decodeFromClient(frame), case .command(let command)? = request.body {
                var response = BNHostMessage()
                response.commandResult.commandID = command.commandID
                switch command.body {
                case .readMachineHealth?: response.commandResult.machineHealth = await health.answer(nil)
                case .setKeepAwake(let ask)?: response.commandResult.machineHealth = await health.answer(ask.keepAwake)
                default: return try await inner.send(frame)
                }
                await inner.wire.push(try FrameCodec.encode(response))
                return
            }
            try await inner.send(frame)
        }
        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

#if os(macOS)
import AppKit
#endif

@MainActor @Test func a3637_verifiedCurrentSleepStatusCountsChatsAndWaitsForTheResetAndConfirmation() async throws {
    let folder = try PhoneTempFolder().make()
    let host = PhoneTestHost()
    let health = A3637Health()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let id = record.id
    var snapshot = phoneSnapshot(chatState: .running)
    var second = snapshot.chats[0]
    second.chatID = "second"
    snapshot.chats.append(second)
    second.chatID = "waiting"
    second.pendingApprovals = 1
    snapshot.chats.append(second)
    await host.set(snapshot: snapshot)
    await host.hold("host")
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in A3637Dialer(host: host, health: health) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    await phoneEventually("Waiting for the host snapshot") {
        let subscribed = await host.subscribes.contains("host")
        return subscribed && model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == true
    }
    func machines() -> [PhoneMachineRow] {
        PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    }
    let store = PhoneMachineHealth.live(model)
    store.readAll(machines())
    store.read(id)
    #expect(store.entry(id).reading && store.entry(id).keepAwake == nil)
    #expect(await health.requests.isEmpty)
    try await host.release("host")
    await phoneEventually("Current machine health") { store.entry(id).keepAwake == .off }
    let mac = try #require(machines().first)
    #expect(mac.workspaces == 1 && mac.working == 0)
    let original = store.entry(id)
    let status = try #require(store.sleepStatus(mac, from: original))
    #expect(status.warning && status.text == "Can sleep while 2 agents work")
    #if os(macOS)
    let panel = MachineHealthPanel(store: store, mac: mac).frame(width: 284)
    let (window, root) = PhoneSnapshot.laidOutView(of: ScrollView { panel }, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let hold = try #require(a3012Nodes(root).first { $0.id == "machines.health.\(id).keepAwake.hold" })
    #expect(hold.object.accessibilityLabel?()?.contains("Warning. " + status.text) == true)
    #endif
    store.setKeepAwake(.whileWorkRuns, recordID: id, from: original)
    store.setKeepAwake(.always, recordID: id, from: original)
    #expect(store.entry(id).busy && store.sleepStatus(mac, from: store.entry(id)) == nil)
    await phoneEventually("Confirmed sleep hold") { store.entry(id).keepAwake == .whileWorkRuns && !store.entry(id).busy }
    let confirmed = store.entry(id)
    #expect(store.sleepStatus(mac, from: confirmed)?.text == "Kept awake while work runs")
    #expect(store.sleepStatus(mac, from: original) == nil)
    model.modelListsConnection[id, default: 0] += 1
    #expect(store.sleepStatus(mac, from: confirmed) == nil)
    store.setKeepAwake(.off, recordID: id, from: confirmed)
    #expect(!store.entry(id).busy)
    #expect(await health.requests == [nil, .whileWorkRuns])
}

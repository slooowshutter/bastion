import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@Test func a3632_underOneMillisecondIsNeverZeroOrAnInferredNetworkPath() {
    #expect(PhoneMachineLatency.label(0) == "Round trip <1 ms")
    #expect(PhoneMachineLatency.voice(0) == "Round trip less than one millisecond")
    #expect(PhoneMachineLatency.voice(1) == "Round trip 1 millisecond")
    #expect(PhoneMachineLatency.voice(42) == "Round trip 42 milliseconds")
}

private actor A3632Gate {
    var silent = true
    func set(silent: Bool) { self.silent = silent }
}

private struct A3632Dialer: TransportDialer {
    let inner: PhoneTestDialer
    let gate: A3632Gate
    var endpoint: URL? { inner.endpoint }
    func dial() async throws -> any Transport { Link(inner: try await inner.dial(), gate: gate) }

    struct Link: Transport {
        let inner: any Transport
        let gate: A3632Gate
        func send(_ frame: Data) async throws {
            if await gate.silent, case .message(let message) = try FrameCodec.decodeFromClient(frame),
               case .ping? = message.body { return }
            try await inner.send(frame)
        }
        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

#if os(macOS)
import AppKit
#endif

@MainActor @Test func a3632_existingPingRefreshesOnlyTheCurrentVerifiedMacAndExpires() async throws {
    let folder = try PhoneTempFolder().make()
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let gate = A3632Gate()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    var timing = phoneTestTiming
    timing.pingInterval = phoneTestTiming.handshakeTimeout
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { A3632Dialer(inner: PhoneTestDialer(host: host, url: $0), gate: gate) },
        hasTailnet: { true }, timing: timing)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    await phoneEventually("Current stream") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let health = PhoneMachineHealth.live(model)
    let link = try #require(model.connection(ofRecord: record.id))
    let mac = try #require(model.hosts.first)
    let rows = PhoneRoot.workspacesValues(hosts: [mac], facts: [:], notificationsOff: false, now: Date()).machines
    let row = try #require(rows.first)
    #expect(health.latency?(row) == nil)
    #if os(macOS)
    var actions = WorkspacesActions.none
    actions.machineHealth = health
    let screen = MachinesSheetList(machines: rows, actions: actions).frame(width: 284)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func words() -> String {
        root.layoutSubtreeIfNeeded()
        let node = a3012Nodes(root).first { $0.id == "machines.row." + record.id }
        return node?.object.accessibilityLabel?() ?? ""
    }
    #expect(words() == row.spoken)
    #endif
    await gate.set(silent: false)
    await phoneEventually("Existing ping answered") { health.latency?(row) != nil }
    let shown = try #require(health.latency?(row))
    #if os(macOS)
    await phoneEventually("VoiceOver row updates with the measurement") { words().contains(shown.spoken) }
    #endif
    func reading(_ hosts: [PhoneHost]) -> PhoneMachineLatency? {
        PhoneMachineLatency(row, hosts: hosts, connection: link, generation: shown.source.generation)
    }
    #expect(reading([mac, mac]) == nil)
    var other = mac
    other.record.id = "other"
    #expect(reading([other]) == nil && reading([mac, other]) == nil)
    other = mac
    other.catchingUp = true
    #expect(reading([other]) == nil)
    other = mac
    other.state = .disconnected
    #expect(reading([other]) == nil)
    other = mac
    other.host.epoch = nil
    #expect(reading([other]) == nil)
    other.host.epoch = 2
    #expect(reading([other]) != shown)
    other = mac
    other.record.firstHostID = "replaced"
    #expect(reading([other]) != shown)
    other = mac
    other.record.deviceID = "new-device"
    #expect(reading([other]) != shown)
    var away = row
    away.link = .problem(.unreachable)
    #expect(health.latency?(away) == nil)
    await gate.set(silent: true)
    await phoneEventually("A missed reply ages out") { link.roundTripMilliseconds == nil }
    #expect(health.latency?(row) == nil)
    #expect(await host.commands.isEmpty)
    #expect(health.entries.isEmpty)
}

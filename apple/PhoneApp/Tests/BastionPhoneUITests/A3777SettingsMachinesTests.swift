import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor @Test func a3777_preferOnlyAnUnambiguousMacAndKeepTheOtherRowsInOrder() {
    let home = PhoneMachineRow(recordID: "home", machine: .home, address: "home", link: .connected)
    let office = PhoneMachineRow(recordID: "office", machine: .work, address: "office", link: .connecting)
    let away = PhoneMachineRow(recordID: "away", machine: .work, address: "away", link: .connected)
    func panel(_ rows: [PhoneMachineRow], _ selection: String?) -> MachinesSheet {
        PhoneSettingsSheet(machines: rows, actions: .none, usageSource: { _ in nil },
                           limitsSource: { _ in nil }, terminalVisible: { true }, selectedID: selection) { EmptyView() }
            .machinesSheet { true }
    }
    let all = [home, office, away]
    #expect(panel(all, "away").machines == [away, home, office])
    #expect(panel(all, "office").machines == [office, home, away])
    #expect(panel(all, nil).machines == all)
    #expect(panel(all, "removed").machines == all)
    var duplicate = away
    duplicate.recordID = office.recordID
    let repeated = [home, office, duplicate]
    let ambiguous = panel(repeated, "office")
    #expect(ambiguous.machines == repeated)
    #expect(!ambiguous.terminalVisible())
}

#if os(macOS) && DEBUG
/// Hold the open before it reaches even the synthetic host.
private actor A3777Opens {
    var requests: [BNOpenTerminal] = []
    func receive(_ request: BNOpenTerminal) { requests.append(request) }
}

private struct A3777Dialer: TransportDialer {
    let source = FixtureDialer(world: FixtureWorld(machineLoad: FixtureMachineLoad()))
    let opens = A3777Opens()
    var endpoint: URL? { source.endpoint }
    func dial() async throws -> any Transport { Link(inner: try await source.dial(), opens: opens) }

    struct Link: Transport {
        let inner: any Transport
        let opens: A3777Opens
        func send(_ frame: Data) async throws {
            if case .message(let request) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = request.body, case .openTerminal(let open)? = command.body {
                await opens.receive(open)
                return
            }
            try await inner.send(frame)
        }
        func close() async { await inner.close() }
        func receive() async throws -> Data? { try await inner.receive() }
    }
}

@MainActor @Observable private final class A3777Visit {
    var parent = true
    var child = true
}

@MainActor @Test(arguments: [false, true])
func a3777_nestedMacWaitsForATapAndAbandonsTheOpenWhenEitherRouteEnds(parent: Bool) async throws {
    let folder = try PhoneTempFolder().make()
    try folder.records.save([FixtureHost.record])
    let dialer = A3777Dialer()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in dialer },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    await phoneEventually("paired Mac") {
        model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false
    }
    let rows = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let mac = try #require(rows.first)
    let health = PhoneMachineHealth.live(model)
    var actions = WorkspacesActions.none
    actions.machineHealth = health
    let visit = A3777Visit()
    let settings = PhoneSettingsSheet(machines: rows, actions: actions, usageSource: { _ in nil }, limitsSource: { _ in nil },
                                      toolsModel: model, terminalVisible: { visit.parent }, selectedID: mac.id) { EmptyView() }
    let panel = settings.machinesSheet { visit.child }
    let (window, root) = PhoneSnapshot.laidOutView(of: panel.environment(\.scenePhase, .active), dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }
    }
    let button = "machines.terminal.\(mac.id)"
    await phoneEventually("verified health before opening") {
        health.loadTarget(mac) != nil && node(button)?.object.isAccessibilityEnabled?() == true
    }
    #expect(await dialer.opens.requests.isEmpty)
    let control = try #require(node(button))
    try #require(control.press())
    await phoneEventually("one explicit empty open") { await dialer.opens.requests == [BNOpenTerminal()] }
    let session = try #require(model.machineTerminal)
    #expect(session.mac == mac && model.terminal == nil)
    if parent { visit.parent = false } else { visit.child = false }
    await phoneEventually("dismissed route ends the visit") {
        node("machines.terminal.back") != nil && model.machineTerminal == nil && session.problem != nil
    }
    visit.parent = true
    visit.child = true
    let back = try #require(node("machines.terminal.back"))
    try #require(back.press())
    await phoneEventually("no automatic retry") { node(button) != nil && model.machineTerminal == nil }
    #expect(await dialer.opens.requests.count == 1)
}
#endif

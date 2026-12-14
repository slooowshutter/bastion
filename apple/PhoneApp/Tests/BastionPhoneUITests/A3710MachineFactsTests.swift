import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a3710_checkOnlyTheSelectedMacAndDiscardReplacedReplies() async throws {
    let folder = try PhoneTempFolder().make()
    let fixture = FixtureMachineLoad(factsEnabled: true)
    let world = FixtureWorld(machineLoad: fixture)
    let record = FixtureHost.record
    try folder.records.save([record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer(world: world) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    await phoneEventually("Fixture connected") {
        model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false
    }
    let machines = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let mac = try #require(machines.first)
    let store = PhoneMachineHealth.live(model)
    store.readAll(machines)
    await phoneEventually("Verified Mac health") { store.loadTarget(mac) != nil }
    let target = try #require(store.loadTarget(mac))
    let original = store.entry(record.id)
    let load = PhoneMachineLoad()
    var changed = mac
    changed.address = "different"
    load.read(changed, store: store, target: target, details: true, visible: { true })
    load.read(mac, store: store, target: target, details: true, visible: { false })
    #expect(!load.busy)
    #if os(macOS)
    let (window, root) = PhoneSnapshot.laidOutView(
        of: ScrollView { MachineHealthPanel(store: store, mac: mac) }, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let button = try #require(a3012Nodes(root).first { $0.id == "machines.health.\(record.id).facts" })
    #expect(button.object.accessibilityLabel?()?.contains(mac.machine.name) == true)
    #endif
    #expect(await fixture.factReads == 0)
    func refresh() { load.read(mac, store: store, target: target, details: true, visible: { true }) }
    refresh()
    refresh()
    await phoneEventually("Verified details") { !load.busy && load.facts != nil }
    #expect(await fixture.factReads == 1)
    #expect(load.series == nil && load.problem == nil)
    #expect(load.facts?.power?.contains("Plug it in") == true)
    #expect(load.facts?.hardware?.contains("Apple M1 Pro") == true)
    #expect(load.facts?.engine == "1.2.3")
    #if os(macOS)
    let detail = PhoneMachineLoadDetail(name: mac.machine.name, load: load, refresh: { refresh() }).frame(width: 320)
    let image = try PhoneSnapshot.png(drawing: detail, dynamicTypeSize: PhoneTheme.largestTextSize)
    Attachment.record(image, named: "a3710-details-large.png")
    let (sheet, view) = PhoneSnapshot.laidOutView(of: detail, dynamicTypeSize: .large)
    defer { sheet.orderOut(nil) }
    let nodes = a3012Nodes(view)
    for field in ["name", "hardware", "engine", "system", "power", "measured", "refresh"] {
        #expect(nodes.contains { $0.id == "machines.facts.\(field)" })
    }
    #expect(!nodes.contains { $0.id == "machine.load.chart" })
    #endif
    await fixture.setAvailable(false)
    refresh()
    #expect(load.facts == nil)
    await phoneEventually("A quiet failure can be retried") { !load.busy && load.problem != nil }
    #expect(load.problem?.contains("Fixture") == false)
    await fixture.setAvailable(true)
    refresh()
    await phoneEventually("Retry shows new power data") { !load.busy && load.facts?.onBattery == false }
    #expect(load.problem == nil)
    #expect(store.entry(record.id) == original)
    load.clear()
    #expect(load.facts == nil)
    await fixture.hold(true)
    refresh()
    await phoneEventually("Check in flight") { await fixture.factReads == 4 }
    store.read(record.id)
    await fixture.hold(false)
    await phoneEventually("A new health check invalidates the first") { !load.busy && store.loadTarget(mac) != nil }
    #expect(load.facts == nil && load.problem == nil)
    refresh()
    #expect(!load.busy)
    let latest = try #require(store.loadTarget(mac))
    model.modelListsConnection[record.id, default: 0] += 1
    load.read(mac, store: store, target: latest, details: true, visible: { true })
    #expect(!load.busy)
    #expect(await fixture.factReads == 4)
    #expect(await fixture.reads == 0)
}

#if os(macOS)
@MainActor @Test func a3710_partialReportDoesNotInventHardwareOrEngine() throws {
    var report = BNMachineFacts()
    report.measuredMs = 1_000
    report.batteryPercent = 0
    let facts = try #require(MachineFacts(report))
    #expect(facts.onBattery == nil)
    let detail = PhoneMachineFacts(facts: facts).frame(width: 320)
    let (window, root) = PhoneSnapshot.laidOutView(of: detail, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(root)
    #expect(nodes.contains { $0.id == "machines.facts.hardware" })
    #expect(nodes.contains { $0.id == "machines.facts.system" })
    #expect(!nodes.contains { $0.id == "machines.facts.engine" })
    let power = try #require(nodes.first { $0.id == "machines.facts.power" })
    #expect(power.object.accessibilityLabel?() == "0% charge")
}
#endif
#endif

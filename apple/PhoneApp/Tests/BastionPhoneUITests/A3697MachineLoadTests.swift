import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a3697_onlyExplicitCurrentReadsDisplayHistory() async throws {
    let folder = try PhoneTempFolder().make()
    let history = FixtureMachineLoad()
    let world = FixtureWorld(machineLoad: history)
    let record = FixtureHost.record
    try folder.records.save([record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer(world: world) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    await phoneEventually("Connected to the real fixture transport") {
        model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false
    }
    let machines = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let mac = try #require(machines.first)
    let store = PhoneMachineHealth.live(model)
    store.readAll(machines)
    await phoneEventually("Confirmed machine health") { store.loadTarget(mac) != nil }
    let target = try #require(store.loadTarget(mac))
    let original = store.entry(record.id)
    let load = PhoneMachineLoad()
    var changed = mac
    changed.address = "different"
    load.read(changed, store: store, target: target, visible: { true })
    load.read(mac, store: store, target: target, visible: { false })
    #expect(!load.busy)
    #if os(macOS)
    let panel = MachineHealthPanel(store: store, mac: mac)
    let (window, root) = PhoneSnapshot.laidOutView(of: ScrollView { panel }, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let button = try #require(a3012Nodes(root).first { $0.id == "machines.health.\(record.id).load" })
    #expect(button.object.accessibilityLabel?()?.contains(mac.machine.name) == true)
    #endif
    #expect(await history.reads == 0)

    await history.setAvailable(false)
    func refresh() { load.read(mac, store: store, target: target, visible: { true }) }
    refresh()
    refresh()
    await phoneEventually("Unsupported host can be retried") { !load.busy && load.problem != nil }
    #expect(load.series == nil)
    #expect(load.problem?.contains("Fixture") == false)
    #expect(await history.reads == 1)
    await history.setAvailable(true)
    refresh()
    await phoneEventually("Valid readings replace the unavailable message") { !load.busy && load.series != nil }
    #expect(load.problem == nil)
    #expect(load.series?.window(.hour)?.total.last?.processes == 400)
    #expect(store.entry(record.id) == original)
    #if os(macOS)
    let detail = PhoneMachineLoadDetail(name: mac.machine.name, load: load, refresh: { refresh() }).frame(width: 320)
    let image = try PhoneSnapshot.png(drawing: detail, dynamicTypeSize: PhoneTheme.largestTextSize)
    Attachment.record(image, named: "a3697-load-large.png")
    let (detailWindow, view) = PhoneSnapshot.laidOutView(of: detail, dynamicTypeSize: .large)
    defer { detailWindow.orderOut(nil) }
    let nodes = a3012Nodes(view)
    #expect(nodes.contains { $0.id == "machines.load.name" })
    #expect(nodes.contains { $0.id == "machine.load.chart" })
    #expect(nodes.contains { $0.id == "machines.load.refresh" })
    #endif
    #expect(await history.reads == 2)

    await history.hold(true)
    refresh()
    #expect(load.series == nil)
    await phoneEventually("Waiting for the in-flight response") { await history.reads == 3 }
    store.read(record.id)
    await history.hold(false)
    await phoneEventually("A newer health check invalidates the response") { !load.busy && store.loadTarget(mac) != nil }
    #expect(load.series == nil && load.problem == nil)
    #expect(store.loadTarget(mac) != target)
    refresh()
    #expect(!load.busy)
    let latest = try #require(store.loadTarget(mac))
    model.modelListsConnection[record.id, default: 0] += 1
    #expect(store.loadTarget(mac) == nil)
    load.read(mac, store: store, target: latest, visible: { true })
    #expect(!load.busy)
    #expect(await history.reads == 3)
}
#endif

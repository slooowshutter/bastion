import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@Test func a3780_singleObservationNeverCombinesAnAverageAPriorReadingOrAGap() throws {
    let now: UInt64 = 1_800_000_000_000
    let tick = UInt64(Limits.hotSampleEvery * 1_000)
    var previous = BNMachineLoadSample.with {
        $0.atMs = now - tick
        $0.processes = 30
        $0.memoryPercent = 88
    }
    var last = BNMachineLoadSample.with {
        $0.atMs = now
        $0.processes = 28
        $0.processorPercent = 0
    }
    func reading(_ samples: [BNMachineLoadSample], at measured: UInt64? = nil) -> PhoneMachineReading? {
        MachineLoadSeries(.with { $0.measuredMs = measured ?? now; $0.samples = samples }).flatMap { PhoneMachineReading($0) }
    }
    let onlyCPU = try #require(reading([previous, last]))
    #expect(onlyCPU.processor == 0 && onlyCPU.memory == nil)
    let end = onlyCPU.at.addingTimeInterval(Limits.hotSampleEvery)
    #expect(onlyCPU.schedule(from: onlyCPU.at, offset: 0) == [onlyCPU.at, end])
    let before = onlyCPU.at.addingTimeInterval(-1)
    #expect(onlyCPU.schedule(from: before, offset: 0) == [before, onlyCPU.at, end])
    #expect(onlyCPU.schedule(from: onlyCPU.at, offset: 1) == [onlyCPU.at, end.addingTimeInterval(-1)])
    #expect(onlyCPU.schedule(from: end, offset: 0).isEmpty)
    #expect(reading([previous, last], at: now + tick) == nil)
    #expect(reading([last]) == nil)
    var first = last
    first.atMs = tick
    #expect(reading([first], at: tick + 1) == nil)
    previous.atMs -= tick
    #expect(reading([previous, last]) == nil)
    last.memoryPercent = 0
    #expect(reading([previous, last])?.memory == 0)
    #expect(reading([previous, last])?.processor == nil)
    last.memoryPercent = 101
    #expect(reading([previous, last]) == nil)
    last.clearMemoryPercent()
    last.clearProcessorPercent()
    #expect(reading([previous, last]) == nil)
    #expect(reading([]) == nil)
}

@Test func a3780_healthShowsOnlyRealMacMemoryAndPreservesBothEndsOfTheScale() {
    var health = MachineHealthSample.health(.healthy)
    health.memoryFreePercent = 100
    #expect(PhoneMachineReading(health)?.memory == 0)
    #expect(PhoneMachineReading(health)?.processor == nil)
    health.memoryFreePercent = 0
    #expect(PhoneMachineReading(health)?.memory == 100)
    health.memoryFreePercent = 101
    #expect(PhoneMachineReading(health) == nil)
    health.clearMemoryFreePercent()
    #expect(PhoneMachineReading(health) == nil)
    health.memoryFreePercent = 44
    health.nowMs = 0
    #expect(PhoneMachineReading(health) == nil)
}

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a3780_historyExpiresWithItsExactHealthAndNeverPolls() async throws {
    let folder = try PhoneTempFolder().make()
    try folder.records.save([FixtureHost.record])
    let history = FixtureMachineLoad()
    let world = FixtureWorld(machineLoad: history)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer(world: world) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    await phoneEventually("paired Mac") {
        model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false
    }
    let rows = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let mac = try #require(rows.first)
    let store = PhoneMachineHealth.live(model)
    func current() -> PhoneMachineReading? { store.meter(mac, at: Date())?.reading }
    #expect(current() == nil)
    store.readAll(rows)
    await phoneEventually("fresh health only") { current()?.memory == 39 }
    #expect(current()?.processor == nil)
    #expect(await history.reads == 0)
    let target = try #require(store.loadTarget(mac))
    let load = PhoneMachineLoad()
    func refresh() { load.read(mac, store: store, target: target, visible: { true }) }
    refresh()
    await phoneEventually("last actual load sample") { !load.busy && current()?.processor == 22 }
    load.clear()
    let sample = try #require(store.meter(mac, at: Date()))
    #expect(sample.reading.memory == 50 && sample.reading.processor == 22)
    #expect(store.meter(mac, at: Date().addingTimeInterval(Limits.hotSampleEvery)) == nil)
    var changed = mac
    changed.address = "different"
    #expect(store.meter(changed, at: Date()) == nil)
    #if os(macOS)
    let meters = PhoneMachineMeters(mac: mac, store: store).frame(width: PhoneTheme.Drawer.width)
    let (window, root) = PhoneSnapshot.laidOutView(of: meters, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let node = try #require(a3012Nodes(root).first { $0.id == "machines.meters.\(mac.id)" })
    let label = try #require(node.object.accessibilityLabel?() ?? nil)
    #expect(label.contains("CPU estimate 22%") && label.contains("RAM in use 50%"))
    #expect(label.contains(mac.machine.name) && label.contains("Sampled"))
    Attachment.record(try PhoneSnapshot.png(drawing: meters, dynamicTypeSize: PhoneTheme.largestTextSize),
                      named: "a3780-load-large.png")
    #endif
    #expect(await history.reads == 1)
    await history.setAvailable(false)
    refresh()
    #expect(current()?.processor == nil)
    await phoneEventually("unsuccessful refresh clears the old sample") { !load.busy && load.problem != nil }
    #expect(current()?.processor == nil && current()?.memory == 39)
    await history.setAvailable(true)
    refresh()
    await phoneEventually("new explicit sample") { current()?.processor == 22 }
    store.read(mac.id)
    #expect(current() == nil)
    await phoneEventually("a new health answer cannot reuse CPU") { current()?.memory == 39 }
    #expect(current()?.processor == nil && store.loadTarget(mac) != target)
    model.modelListsConnection[mac.id, default: 0] += 1
    #expect(current() == nil)
    store.follow([])
    #expect(current() == nil)
    #expect(await history.reads == 3)
}
#endif

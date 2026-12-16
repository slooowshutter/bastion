import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

private func a4325Report() -> BNMachineHealth {
    var report = BNMachineHealth()
    report.os = "macos"
    report.keepAwake = .off
    report.comeBack = [.with { $0.id = "sleep"; $0.state = .off }]
    report.nowMs = a959NowMs
    report.diskFreeBytes = 32_000_000_000
    report.diskTotalBytes = 250_000_000_000
    return report
}

@MainActor @Test func a4325_diskRequiresValidDatedMeasurementsAndKeepsRealZero() throws {
    var report = a4325Report()
    report.diskFreeBytes = 0
    let disk = try #require(DashboardMachineSleep.Disk(report))
    #expect(disk.free == 0 && disk.total == 250_000_000_000)
    report.nowMs = 0
    #expect(DashboardMachineSleep.Disk(report) == nil)
    report.nowMs = .max
    #expect(DashboardMachineSleep.Disk(report) == nil)
    report.nowMs = a959NowMs
    report.diskTotalBytes = 0
    #expect(DashboardMachineSleep.Disk(report) == nil)
    report.diskTotalBytes = .max
    #expect(DashboardMachineSleep.Disk(report) == nil)
    report.diskTotalBytes = 1
    report.diskFreeBytes = 2
    #expect(DashboardMachineSleep.Disk(report) == nil)
}

@MainActor @Test func a4325_diskUsesTheVisibleHealthReadAndRetiresWithItsHost() async throws {
    let calls = Shared(0)
    try await withFixApp(snapshot: A949AppBench.snapshot(), answer: { request in
        guard case .readMachineHealth = request.body else { return nil }
        calls.change { $0 += 1 }
        return .machineHealth(a4325Report())
    }) { app, _ in
        let host = "rec-box"
        try await a35Until("the in-memory Mac") { app.hosts[host]?.state.epoch != nil }
        app.hosts[host]?.welcomeOS = "macos"
        let defaults = MemoryDefaults()
        let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
        model.page = .machines
        model.registeredApp = { [weak app] in app }
        model.read = { DashboardState.make(hosts: app.work.hosts(), dots: app.chat.railDots()) }
        model.refresh()
        let source = DashboardMachinesSource.app(app, room: { nil })
        DashboardMachinesSource.register(source, for: model)
        source.watch(true)
        defer { source.watch(false) }
        try await a35Until("the disk and sleep report") { source.sleepRows[host]?.phase == .ready }
        let row = try #require(source.sleepRows[host])
        let disk = try #require(row.disk)
        #expect(disk.measured == Date(timeIntervalSince1970: Double(a959NowMs) / 1_000))
        #expect(disk.free == 32_000_000_000 && disk.total == 250_000_000_000)
        #expect(disk.space.contains("32") && disk.space.contains("250") && disk.space.hasSuffix("free"))
        source.refreshSleep()
        #expect(row.disk == disk && calls.value == 1)
        let original = try #require(app.hosts[host])
        app.hosts[host]?.welcomeHostID += "-replaced"
        #expect(row.disk == nil)
        app.hosts[host] = original
        source.watch(false)
        #expect(row.disk == nil && source.sleepRows.isEmpty && calls.value == 1)
    }
}

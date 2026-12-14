import AppKit
import BastionKit
import Testing
import os

@testable import BastionMacUI

private func a3803Report(cpu: UInt32?, ram: UInt32?) -> BNMachineLoad {
    var report = BNMachineLoad()
    report.measuredMs = UInt64(Date.now.timeIntervalSince1970 * 1_000)
    var first = BNMachineLoadSample()
    first.atMs = report.measuredMs - UInt64(Limits.hotSampleEvery * 1_000)
    first.processes = 4
    first.memoryPercent = 90
    var last = BNMachineLoadSample()
    last.atMs = report.measuredMs
    last.processes = 2
    if let cpu { last.processorPercent = cpu }
    if let ram { last.memoryPercent = ram }
    report.samples = [first, last]
    return report
}

@MainActor private func a3803Visit(
    _ reports: [BNMachineLoad],
    _ check: @MainActor (AppModel, DashboardController, DashboardMachineLoad, () -> Int) async throws -> Void
) async throws {
    let count = OSAllocatedUnfairLock(initialState: 0)
    try await withFixApp(answer: { command in
        guard case .readMachineLoad = command.body else { return nil }
        let index = count.withLock { value in
            defer { value += 1 }
            return value
        }
        guard reports.indices.contains(index) else { return nil }
        return .machineLoad(reports[index])
    }) { app, dock in
        try await a35Until("the live host baseline") { app.hosts["rec-box"]?.state.epoch != nil }
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        board.model.registeredApp = { [weak app] in app }
        let source = DashboardMachinesSource.app(app, room: { nil })
        DashboardMachinesSource.register(source, for: board.model)
        dock.controller.home.show(page: .machines)
        try await a35Until("Box is eligible for Load history") {
            board.view.layoutSubtreeIfNeeded()
            return source.load.state(for: "rec-box") == .closed
        }
        try await check(app, board, source.load, { count.withLock { $0 } })
    }
}

@MainActor private func a3803Read(_ load: DashboardMachineLoad) async throws {
    load.read("rec-box", visit: load.visit)
    try #require(load.phase == .reading)
    #expect(load.meter(for: "rec-box", at: .now) == nil)
    try await a35Until("an explicit load report") {
        if case .report = load.phase { return true }
        return false
    }
}

@MainActor @Test func a3803_onlyTheLatestIndividualSampleCanSupplyEachMeter() async throws {
    let reports = [
        a3803Report(cpu: 0, ram: 61), a3803Report(cpu: nil, ram: 0),
        a3803Report(cpu: 37, ram: nil), a3803Report(cpu: nil, ram: nil),
        a3803Report(cpu: 14, ram: 22), a3803Report(cpu: 101, ram: 14)
    ]
    try await a3803Visit(reports) { _, _, load, reads in
        #expect(reads() == 0)
        #expect(load.meter(for: "rec-box", at: .now) == nil)
        for report in reports.dropLast() {
            try await a3803Read(load)
            let row = try #require(report.samples.last)
            let sample = load.meter(for: "rec-box", at: .now)
            #expect(sample?.reading.processor == (row.hasProcessorPercent ? row.processorPercent : nil))
            #expect(sample?.reading.memory == (row.hasMemoryPercent ? row.memoryPercent : nil))
            let date = Date(timeIntervalSince1970: Double(row.atMs) / 1_000)
            if row.hasProcessorPercent || row.hasMemoryPercent {
                #expect(sample?.localDate == date)
            } else {
                #expect(sample == nil)
            }
            #expect(load.meter(for: "rec-box", at: date.addingTimeInterval(Limits.hotSampleEvery)) == nil)
        }
        load.read("rec-box", visit: load.visit)
        #expect(load.meter(for: "rec-box", at: .now) == nil)
        try await a35Until("the invalid percentage fails the refresh") {
            if case .failed = load.phase { return true }
            return false
        }
        #expect(load.meter(for: "rec-box", at: .now) == nil)
        #expect(reads() == reports.count)
    }
}

@MainActor @Test func a3803_staleIdentityEpochAndVisitNeverReuseTheOldMeter() async throws {
    let report = a3803Report(cpu: 18, ram: 60)
    try await a3803Visit([report, report]) { app, board, load, reads in
        try await a3803Read(load)
        let id = "rec-box"
        let original = try #require(app.hosts[id])
        try #require(load.meter(for: id, at: .now) != nil)
        #expect(load.meter(for: "other", at: .now) == nil)
        app.hosts[id]?.record.firstHostID = "another-host"
        #expect(load.meter(for: id, at: .now) == nil)
        app.hosts[id] = original
        app.hosts[id]?.state.epoch = nil
        #expect(load.meter(for: id, at: .now) == nil)
        app.hosts[id] = original
        app.hosts[id]?.connectionState = .disconnected
        #expect(load.meter(for: id, at: .now) == nil)
        app.hosts[id] = original
        let old = load.visit
        board.model.appRegistered()
        #expect(load.meter(for: id, at: .now) == nil)
        load.refresh()
        try await a35Until("the new generation has no history") { load.phase == .closed }
        load.read(id, visit: old)
        #expect(reads() == 1)
        try await a3803Read(load)
        try #require(load.meter(for: id, at: .now) != nil)
        load.close(load.visit)
        #expect(load.meter(for: id, at: .now) == nil)
        #expect(reads() == 2)
    }
}

@MainActor private func a3803MeterLabel(_ view: NSView) -> String? {
    view.layoutSubtreeIfNeeded()
    var nodes = [view as AnyObject]
    var seen = Set<ObjectIdentifier>()
    while let node = nodes.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == "dashboard.machines.meters.rec-box" { return node.accessibilityLabel?() }
        nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a3803_compactAndWideCardsExposeTheSampleAndResizingNeverStartsARead() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = application.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = application.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    try await a3803Visit([a3803Report(cpu: 0, ram: 61)]) { _, board, load, reads in
        let view = board.view
        #expect(a3803MeterLabel(view) == nil)
        #expect(reads() == 0)
        try await a3803Read(load)
        for width in [360, 1160] {
            view.frame = NSRect(x: 0, y: 0, width: CGFloat(width), height: 2100)
            try await a35Until("the machine card exposes both labelled measurements") {
                a3803MeterLabel(view)?.contains("Box, CPU estimate 0%, RAM in use 61%, Load history at") == true
            }
            Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3803-\(width).png")
        }
        load.close(load.visit)
        try await a35Until("closing history also clears the machine card") { a3803MeterLabel(view) == nil }
        #expect(reads() == 1)
    }
}

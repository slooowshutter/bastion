import AppKit
import BastionKit
import SwiftUI
import Testing
import os
@testable import BastionMacUI

private func a4028Sample(_ cpu: UInt32?) -> BNMachineLoad {
    var report = BNMachineLoad()
    report.measuredMs = UInt64(Date.now.timeIntervalSince1970 * 1_000)
    var sample = BNMachineLoadSample()
    sample.atMs = report.measuredMs - UInt64(Limits.hotSampleEvery * 1_000)
    sample.processes = 3
    report.samples.append(sample)
    sample.atMs = report.measuredMs
    if let cpu { sample.processorPercent = cpu }
    sample.memoryPercent = 62
    report.samples.append(sample)
    return report
}

@MainActor @Test func a4028_machinesInSettingsReadsOnlyAfterAnExplicitPress() async throws {
    let count = OSAllocatedUnfairLock(initialState: 0)
    try await withFixApp(answer: { command in
        guard case .readMachineLoad = command.body else { return nil }
        count.withLock { $0 += 1 }
        return .machineLoad(a4028Sample(18))
    }) { app, _ in
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let application: NSObject = NSApplication.shared
        let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = application.perform(selector, with: NSNumber(value: true), with: key)
        defer { _ = application.perform(selector, with: NSNumber(value: before), with: key) }

        let model = SettingsModel(style: StyleModel(defaults: MemoryDefaults()))
        model.app = app
        model.page = .machines
        let feed = MachinesFeed.of(app)
        feed.watch(true)
        defer { feed.watch(false) }
        try await a35Until("the live host baseline") { app.hosts["rec-box"]?.state.epoch != nil }
        let line = try #require(MachineEntry.lines(feed.current, thisMac: .current).first { $0.id == "rec-box" })
        let view = NSHostingView(rootView: MachinesLoad(model: model, feed: feed, line: line))
        let size = NSSize(width: 420, height: 720)
        let window = host(view, size: size)
        defer { window.close() }

        @MainActor func node(_ id: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var nodes = [view as AnyObject]
            var seen = Set<ObjectIdentifier>()
            while let element = nodes.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                if element.accessibilityIdentifier?() == id { return element }
                nodes += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        let button = "dashboard.machines.load"
        let bars = "dashboard.machines.meters.rec-box"
        try await a35Until("Settings offers load history") { node(button) != nil }
        #expect(node(bars) == nil && count.withLock { $0 } == 0)
        let action = try #require(node(button))
        #expect(action.accessibilityLabel?()?.contains(line.name) == true)
        #expect(action.accessibilityPerformPress?() == true)
        try await a35Until("the selected host’s measurements") { node(bars) != nil }
        let meters = try #require(node(bars))
        let label = try #require(meters.accessibilityLabel?())
        #expect(label.contains("CPU estimate 18%") && label.contains("RAM in use 62%"))
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4028-settings.png")
        model.query = "mac"
        try await a35Until("not available in search") { node(bars) == nil && node(button) == nil }
        #expect(count.withLock { $0 } == 1)
    }
}

@MainActor @Test func a4028_refreshAndDepartureRetireOnlyTheMatchingVisit() async throws {
    let count = OSAllocatedUnfairLock(initialState: 0)
    try await withFixApp(answer: { command in
        guard case .readMachineLoad = command.body else { return nil }
        count.withLock { $0 += 1 }
        return .machineLoad(a4028Sample(nil))
    }) { app, _ in
        let id = "rec-box"
        try await a35Until("the live host baseline") { app.hosts[id]?.state.epoch != nil }
        let model = SettingsModel(style: StyleModel(defaults: MemoryDefaults()))
        model.app = app
        model.page = .machines
        let first = DashboardMachineLoad(), second = DashboardMachineLoad()
        first.show(id, in: model)
        second.show(id, in: model)
        try await a35Until("two independent visits") { first.state(for: id) == .closed && second.state(for: id) == .closed }
        let original = try #require(app.hosts[id])
        let visit = first.visit
        model.confirmingRestore = true
        first.read(id, visit: visit)
        #expect(first.phase == .closed)
        model.confirmingRestore = false
        first.read(id, visit: visit)
        try await a35Until("an explicit reading") { first.meter(for: id, at: .now) != nil }
        let sample = try #require(first.meter(for: id, at: .now))
        #expect(sample.reading.processor == nil && sample.reading.memory == 62)
        #expect(second.state(for: id) == .closed && second.meter(for: id, at: .now) == nil)
        first.read(id, visit: visit)
        #expect(first.phase != .reading)
        let before = first.visit
        app.hosts[id]?.connectionState = .disconnected
        #expect(first.meter(for: id, at: .now) == nil)
        first.refresh()
        app.hosts[id] = original
        first.refresh()
        try await a35Until("new visit") { first.state(for: id) == .closed }
        first.read(id, visit: before)
        #expect(first.phase == .closed)
        let stale = first.visit
        first.show(nil, in: model)
        first.read(id, visit: stale)
        #expect(first.phase == .unavailable && second.state(for: id) == .closed)
        #expect(count.withLock { $0 } == 1)
    }
}

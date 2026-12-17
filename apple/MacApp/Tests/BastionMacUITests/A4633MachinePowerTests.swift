import AppKit
import BastionKit
import Testing
import os

@testable import BastionMacUI

@MainActor @Test func a4633_selectedCardMirrorsOnlyAnOpenCheckedMacDetailsReport() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let setter = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(setter, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(setter, with: NSNumber(value: before), with: key) }

    let reports: [BNMachineFacts] = [
        .with { $0.measuredMs = a959NowMs; $0.onBattery = true; $0.batteryPercent = 72 },
        .with { $0.measuredMs = a959NowMs; $0.onBattery = false },
        .with { $0.measuredMs = a959NowMs; $0.batteryPercent = 0 },
        .with { $0.measuredMs = a959NowMs; $0.modelIdentifier = "Mac16,1" }
    ]
    let lines = [
        "On battery · 72% charge · Plug it in for a long run.", "Plugged in",
        "Power source unknown · 0% charge", "Power source unknown"
    ]
    let reads = OSAllocatedUnfairLock(initialState: [String]())
    try await withFixApp(answer: { command in
        switch command.body {
        case .readMachineLoad:
            reads.withLock { $0.append("load") }
            return nil
        case .readMachineFacts:
            let index = reads.withLock { calls in
                defer { calls.append("facts") }
                return calls.count
            }
            guard reports.indices.contains(index) else { return nil }
            return .machineFacts(reports[index])
        default: return nil
        }
    }) { app, dock in
        let id = "rec-box"
        try await a35Until("the Box host baseline") { app.hosts[id]?.state.epoch != nil }
        app.hosts[id]?.welcomeOS = "macos"
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        board.model.registeredApp = { [weak app] in app }
        let source = DashboardMachinesSource.app(app, room: { nil })
        DashboardMachinesSource.register(source, for: board.model)
        dock.controller.home.show(page: .machines)
        let view = board.view
        view.frame = NSRect(x: 0, y: 0, width: 360, height: 2100)
        let load = source.load

        @MainActor func element(_ suffix: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var pending = [view as AnyObject]
            var seen = Set<ObjectIdentifier>()
            while let node = pending.popLast() {
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                if node.accessibilityIdentifier?() == "dashboard.machines." + suffix { return node }
                pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        let powerID = "power.\(id)"
        try await a35Until("a manual details check is available") {
            element("details")?.isAccessibilityEnabled?() == true && load.detailsState(for: id) == .closed
        }
        #expect(element(powerID) == nil)
        #expect(reads.withLock { $0.isEmpty })
        for (index, report) in reports.enumerated() {
            let facts = try #require(MachineFacts(report))
            let stamp = facts.measured.formatted(date: .abbreviated, time: .shortened)
            let label = "Box, \(lines[index]) · Measured \(stamp)"
            try #require(element("details")?.accessibilityPerformPress?() == true)
            #expect(load.powerReport(for: id) == nil)
            try await a35Until("current power beside Box, reading \(index)") {
                element(powerID)?.accessibilityLabel?() == label &&
                    element("details")?.accessibilityLabel?() == "Refresh Mac details for Box"
            }
            #expect(load.powerReport(for: id)?.measured == facts.measured)
            #expect(load.powerReport(for: "other") == nil)
            #expect(reads.withLock { $0.count } == index + 1)
            if index == 0 {
                load.show(nil, from: source)
                try await a35Until("dismissed details remove the card reading") { element(powerID) == nil }
                load.show(id, from: source)
                try await a35Until("a new manual check is available") {
                    element("details")?.isAccessibilityEnabled?() == true && load.detailsState(for: id) == .closed
                }
                view.frame.size.width = 1160
            }
        }

        dock.setSheet(NSView(frame: dock.rootView.bounds))
        #expect(load.powerReport(for: id) == nil)
        dock.setSheet(nil)
        let original = try #require(app.hosts[id])
        app.hosts[id]?.state.epoch = nil
        #expect(load.powerReport(for: id) == nil)
        app.hosts[id] = original
        app.hosts[id]?.record.deviceTool = DeviceToolSwitches(enabled: true)
        #expect(load.powerReport(for: id) == nil)
        app.hosts[id] = original
        let old = load.detailsVisit
        board.model.appRegistered()
        #expect(load.powerReport(for: id) == nil)
        load.refresh()
        try await a35Until("a retired report is absent from the new visit") {
            load.detailsState(for: id) == .closed && element(powerID) == nil
        }
        load.readDetails(id, visit: old)
        #expect(load.detailsState(for: id) == .closed)
        #expect(load.powerReport(for: id) == nil)
        #expect(reads.withLock { $0 } == Array(repeating: "facts", count: reports.count))
    }
}

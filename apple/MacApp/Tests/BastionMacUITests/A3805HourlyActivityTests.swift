import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func activityElement85(_ view: NSView, _ id: String) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var nodes = [view as AnyObject]
    var seen = Set<ObjectIdentifier>()
    while let node = nodes.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == id { return node }
        nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a3805_measuredHoursAreIndependentOfActivityAndFailuresAreNotZeros() throws {
    let now = try #require(ISO8601DateFormatter().date(from: "2026-03-05T16:24:00Z"))
    let window = try #require(HourlyToolActivity.Window(now: now, zone: .gmt))
    var report = BNUsageReport()
    report.rows = [0, 23].map { index in
        var item = BNUsageRow()
        item.keys = [window.keys[index], "a"]
        item.calls = index == 0 ? 2 : 5
        return item
    }
    let counts = try #require(HourlyToolActivity.Counts(report, window: window))
    let chart = DashboardHourlyActivity.Chart(window: window, counts: counts, zone: .gmt)
    #expect(chart.midnight == 7)
    #expect(chart.hour(0).contains("2 tool calls"))
    #expect(chart.hour(1).contains("0 tool calls"))
    #expect(chart.hour(23).contains("5 tool calls"))
    report.cut = true
    #expect(HourlyToolActivity.Counts(report, window: window) == nil)
}

@MainActor @Test func a3805_onlyAnExplicitVisibleRequestReadsActivityInBothLayouts() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = application.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = application.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    for layout in [PageLayout.classic, .notion] {
        try await a2206Layout(layout) {
            try await withA949App { bench in
                let dock = try #require(bench.app.host as? DockAppHost)
                let board = try #require(dock.controller.dashboard)
                let model = board.model
                model.registeredApp = { [weak app = bench.app] in app }
                dock.controller.home.show(page: .overview)
                let view = board.view
                view.frame = NSRect(x: 0, y: 0, width: layout == .classic ? 380 : 1120, height: 2360)
                let action = "dashboard.activity.check"
                try await a35Until("the explicit tool activity button") {
                    activityElement85(view, action) != nil
                }
                let source = try #require(DashboardHourlyActivity.Source.available(model).first)
                let button = try #require(activityElement85(view, action))
                let counts: @MainActor () async -> [BNUsageQuery] = {
                    await bench.sent { if case .usageQuery(let q) = $0, q.groupBy == [.dayHour, .source] { q } else { nil } }
                }
                #expect(await counts().isEmpty)
                try #require(button.accessibilityPerformPress?() == true)
                try await a35Until("the last of the 24 verified hours") {
                    activityElement85(view, "dashboard.activity.hour.23") != nil
                }
                #expect(await counts().count == 1)
                Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3805-\(layout.rawValue).png")
                view.frame.size.width = layout == .classic ? 1120 : 380
                view.layoutSubtreeIfNeeded()
                #expect(await counts().count == 1)
                dock.controller.home.show(page: .machines)
                #expect(!source.current(model))
                await #expect(throws: ConnectionError.stopped) { try await source.read(model) }
                #expect(await counts().count == 1)
            }
        }
    }
}

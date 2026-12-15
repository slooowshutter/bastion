import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a3783Reading(_ run: @MainActor () async throws -> Void) async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
    try await run()
}

@MainActor private func a3783Node(_ id: String, in view: NSView) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [view]
    var seen = Set<ObjectIdentifier>()
    while let node = stack.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == id || node.accessibilityLabel?() == id { return node }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor private func a3783Classic(_ dashboard: DashboardController) {
    dashboard.model.layout = { .classic }
    dashboard.open(page: .overview)
    dashboard.view.window?.makeFirstResponder(nil)
}

@MainActor @Test func a3783_filterKeysOnlyMoveLiveChoicesFromAnUnmodifiedFocusedButton() throws {
    let (dock, dashboard) = try a959Window(A959States())
    defer { dock.dock.window?.close() }
    a3783Classic(dashboard)
    let model = dashboard.model
    let initial = model.filterKeys
    #expect(initial.move(from: nil, key: .end, modifiers: [], rtl: false) == nil)
    #expect(initial.move(from: .all, key: .return, modifiers: [], rtl: false) == nil)
    for flags in [EventModifiers.control, .command, .option, .shift] {
        #expect(initial.move(from: .all, key: .rightArrow, modifiers: flags, rtl: false) == nil)
    }
    #expect(model.filter == .all)
    #expect(initial.move(from: .all, key: .leftArrow, modifiers: [], rtl: false) == .failed)
    #expect(model.filter == .failed)
    #expect(initial.move(from: .all, key: .rightArrow, modifiers: [], rtl: false) == nil)
    #expect(model.filterKeys.move(from: .failed, key: .downArrow, modifiers: [], rtl: false) == .all)
    #expect(model.filterKeys.move(from: .all, key: .upArrow, modifiers: [], rtl: false) == .failed)
    #expect(model.filterKeys.move(from: .failed, key: .home, modifiers: [], rtl: false) == .all)
    #expect(model.filterKeys.move(from: .all, key: .rightArrow, modifiers: [], rtl: true) == .failed)
    #expect(model.filterKeys.move(from: .failed, key: .leftArrow, modifiers: [], rtl: true) == .all)
    #expect(model.filterKeys.move(from: .running, key: .rightArrow, modifiers: [], rtl: false) == .needsYou)
    let layer = NSView(frame: dock.root.bounds)
    dock.root.addSubview(layer)
    #expect(model.filterKeys.move(from: .needsYou, key: .home, modifiers: [], rtl: false) == nil)
    layer.removeFromSuperview()
    let old = model.filterKeys
    model.cameForward()
    #expect(old.move(from: .needsYou, key: .home, modifiers: [], rtl: false) == nil)
    model.page = .agents
    #expect(model.filterKeys.move(from: .needsYou, key: .home, modifiers: [], rtl: false) == nil)
    model.page = .overview
    model.layout = { .notion }
    #expect(model.filterKeys.move(from: .needsYou, key: .home, modifiers: [], rtl: false) == nil)
    #expect(model.filter == .needsYou)
}

@MainActor @Test func a3783_narrowFilterStripRevealsTheFirstAndLastChoices() async throws {
    try await a3783Reading {
        let (dock, dashboard) = try a959Window(A959States())
        defer { dock.dock.window?.close() }
        a3783Classic(dashboard)
        let model = dashboard.model
        let view = NSHostingView(rootView: MissionTop(model: model).background(Color(model.look.tokens.work)))
        view.sizingOptions = []
        let window = host(view, size: NSSize(width: 244, height: 100))
        defer { window.close() }
        @MainActor func revealed(_ filter: DashboardFilter) -> Bool {
            guard let node = a3783Node("overview.filter." + filter.rawValue, in: view),
                  node.isAccessibilitySelected?() == true, let bounds = node.accessibilityFrame?() else { return false }
            let viewport = window.convertToScreen(view.convert(view.bounds, to: nil))
            return bounds.width > 0 && viewport.minX <= bounds.minX && viewport.maxX >= bounds.maxX
        }
        try await a923Until("All is visible") { revealed(.all) }
        try #require(model.filterKeys.move(from: .all, key: .end, modifiers: [], rtl: false) == .failed)
        try await a923Until("End reveals Failed") { revealed(.failed) }
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size), named: "a3783-end.png")
        try #require(model.filterKeys.move(from: .failed, key: .home, modifiers: [], rtl: false) == .all)
        try await a923Until("Home reveals All") { revealed(.all) }
    }
}

private func a3783Reply(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
    switch command.body {
    case .limitHistory: return .limitSamples(.init())
    case .usageQuery(let query):
        let row = BNUsageRow.with {
            $0.keys = query.groupBy == [.workspace] ? ["studio"] : ["chat"]
            $0.costReportedUsd = 5
        }
        return .usageReport(.with { $0.rows = [row] })
    default: return nil
    }
}

@MainActor private func a3783Queries(_ bench: A35Bench) async -> [BNUsageQuery] {
    await bench.commands { if case .usageQuery(let query) = $0 { query } else { nil } }
}

@MainActor @Test func a3783_onlyAnExplicitPeriodChangeRequestsNewReports() async throws {
    try await a3783Reading {
        try await withA35(answer: a3783Reply) { bench in
            let dashboard = try #require(bench.window.dock.controller.dashboard)
            a3783Classic(dashboard)
            let model = dashboard.model
            let usage = DashboardUsage.of(model)
            let controller = UsageController(shell: bench.window.dock)
            controller.host = { ("home", bench.connection) }
            controller.now = { Date(timeIntervalSince1970: 1_794_493_380) }
            controller.timeZone = .gmt
            usage.usage = { controller }
            let view = NSHostingView(rootView: DashboardSpend(model: model, usage: usage))
            let window = host(view, size: NSSize(width: DashboardMetrics.spendWidth, height: 380))
            defer { window.close() }
            try await a35Until("Show spend") { a3783Node("overview.spend.load", in: view) != nil }
            #expect(a3783Node("Spend period", in: view) == nil)
            #expect(model.spendKeys(usage).move(from: .today, key: .end, modifiers: [], rtl: false) == nil)
            #expect(await a3783Queries(bench).isEmpty)
            try #require(a3783Node("overview.spend.load", in: view)?.accessibilityPerformPress?() == true)
            try await a35Until("Today and previous day") { await a3783Queries(bench).count == 3 && !usage.data.isLoading }
            try await a35Until("Week choice") { a3783Node("Last 7 days", in: view) != nil }
            let keys = model.spendKeys(usage)
            #expect(keys.move(from: .today, key: .end, modifiers: .command, rtl: false) == nil)
            #expect(keys.move(from: .today, key: .home, modifiers: [], rtl: false) == .today)
            #expect(await a3783Queries(bench).count == 3)
            try #require(keys.move(from: .today, key: .end, modifiers: [], rtl: false) == .week)
            #expect(keys.move(from: .week, key: .home, modifiers: [], rtl: false) == nil)
            try await a35Until("Week and previous week") { await a3783Queries(bench).count == 6 && !usage.data.isLoading }
            let week = model.spendKeys(usage)
            controller.host = { ("other", bench.connection) }
            #expect(week.move(from: .week, key: .leftArrow, modifiers: [], rtl: false) == nil)
            #expect(usage.data.period == .week && !usage.data.notConnected)
            #expect(await a3783Queries(bench).count == 6)
        }
    }
}

@MainActor @Test func a3783_otherSegmentedControlsRemainOptOut() {
    let segments = NotionSegmented("Group by", options: [.init("kind", "By kind"), .init("file", "By file")],
                                   value: "kind") { _ in Issue.record("Unexpected change") }
    #expect(segments.keyboard == nil)
}

import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private struct A3839Source: Sendable {
    let end: UInt64 = 1_800_000_000_000
    let models = Shared<[BNUsageQuery]>([])
    let incomplete = Shared(false)
    var checks: [BNUsageQuery] { models.value.filter { $0.groupBy == [.model, .costReported] } }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .limitHistory: return .limitSamples(.init())
        case .usageQuery(let query):
            let detailed = query.groupBy == [.model, .costReported]
            let model = detailed || query.groupBy == [.model]
            if model { models.change { $0.append(query) } }
            var report = BNUsageReport()
            report.rows = [.with {
                $0.turns = 1
                $0.keys = [model ? "Pine" : "unknown"]
                if detailed { $0.keys.append(incomplete.value ? "missing" : "reported") }
                $0.costReportedUsd = query.toMs == end ? 4 : 2
            }]
            return .usageReport(report)
        default: return nil
        }
    }

    @MainActor func run(_ body: @MainActor (AppModel, DashboardModel, DashboardUsage) async throws -> Void) async throws {
        try await withFixApp(answer: { answer($0) }) { app, dock in
            try await a35Until("the live host") { app.hosts["rec-box"]?.state.epoch != nil }
            app.usage.now = { Date(timeIntervalSince1970: Double(end) / 1000) }
            app.usage.timeZone = try #require(TimeZone(identifier: "Asia/Kathmandu"))
            dock.controller.attachDashboard()
            let model = try #require(dock.controller.dashboard?.model)
            model.registeredApp = { [weak app] in app }
            dock.controller.openDashboard(page: .usage)
            let usage = DashboardUsage.of(model)
            usage.show()
            try await a35Until("the verified period") { !usage.data.isLoading && usage.displayedDaily != nil }
            #expect(models.value.isEmpty)
            try await body(app, model, usage)
        }
    }
}

@MainActor @Test(arguments: [314, 890])
func a3839_comparisonRequiresAnExplicitPressForEachPeriodAndOnlyShowsOnTotals(_ width: Int) async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let application: NSObject = NSApplication.shared
    let previous = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: previous), with: key) }

    let source = A3839Source()
    try await source.run { _, model, usage in
        let size = NSSize(width: width, height: 310)
        let root = NSHostingView(rootView: DashboardModelSpend(usage: usage, look: model.look)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(Color(model.look.tokens.work.color())))
        let window = host(root, size: size)
        defer { window.close() }

        @MainActor func node(_ suffix: String) -> AnyObject? {
            root.layoutSubtreeIfNeeded()
            var nodes = [root as AnyObject]
            var seen = Set<ObjectIdentifier>()
            while let element = nodes.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                if element.accessibilityIdentifier?() == "usage.models." + suffix { return element }
                nodes += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        try await a35Until("open models") { node("toggle")?.isAccessibilityEnabled?() == true }
        try #require(node("toggle")?.accessibilityPerformPress?() == true)
        for period in [DashboardUsagePeriod.today, .week] {
            let count = source.checks.count
            usage.selectPeriod(period)
            try await a35Until("fresh models with no comparison yet") {
                node("compare") != nil && node("part.0") != nil && usage.spendRequest?.period == period
            }
            #expect(source.checks.count == count && node("change") == nil)
            let current = try #require(usage.spendRequest)
            let prior = try #require(WorkspaceSpend.previous(
                current.interval, relativeTo: period == .today ? .previousDay : .rolling, in: current.timeZone))
            let original = try #require(source.models.value.last)
            #expect(original.groupBy == [.model] && (original.fromMs..<original.toMs) == current.interval)
            try #require(node("compare")?.accessibilityPerformPress?() == true)
            let name = period == .today ? "yesterday at this time" : "previous 7 days"
            try await a35Until("change and earlier prices") {
                guard let label = node("change")?.accessibilityLabel?() else { return false }
                return label.contains(name) && label.contains("100") && label.contains(WorkspaceSpend.dollars(2))
            }
            let checks = Array(source.checks.dropFirst(count))
            #expect(checks.map { $0.fromMs..<$0.toMs } == [current.interval, prior])
            #expect(checks.allSatisfy { $0.utcOffsetMinutes == 345 && $0.filter.isEmpty })
            Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3839-\(width)-\(count).png")
            try #require(node("part.0")?.accessibilityPerformPress?() == true)
            try await a35Until("the comparison is not announced with a single model") {
                node("change") == nil && node("compare") == nil && node("part.0") != nil
            }
            #expect(source.checks.count == count + 2)
        }
        try #require(node("toggle")?.accessibilityPerformPress?() == true)
        try await a35Until("models dismissed") { node("part.0") == nil }
        source.incomplete.change { $0 = true }
        try #require(node("toggle")?.accessibilityPerformPress?() == true)
        try await a35Until("new comparison") { node("compare") != nil }
        try #require(node("compare")?.accessibilityPerformPress?() == true)
        try await a35Until("only comparison is unavailable") { node("unavailable") != nil && node("part.0") != nil }
        #expect(source.checks.count == 5 && node("change") == nil)
    }
}

@MainActor @Test func a3839_oldPeriodPageEpochAndMachineCannotShowAComparison() async throws {
    let source = A3839Source()
    try await source.run { app, model, usage in
        let current = try #require(usage.spendRequest)
        guard case .reported(let spend) = await usage.modelSpend(current) else {
            Issue.record("No model prices")
            return
        }
        let shown = try #require(usage.comparison(for: spend, period: current))
        @MainActor func reject(_ item: DashboardUsage.ModelComparison) async throws {
            do {
                _ = try await usage.compareModels(item)
                Issue.record("Accepted a stale selection")
            } catch is CancellationError {}
        }
        let epoch = try #require(app.hosts[current.host]?.state.epoch)
        app.hosts[current.host]?.state.epoch = epoch + 1
        try await reject(shown)
        usage.refreshSwitching()
        app.hosts[current.host]?.state.epoch = epoch
        usage.refreshSwitching()
        try await reject(shown)
        let fresh = try #require(usage.comparison(for: spend, period: current))
        model.page = .agents
        try await reject(fresh)
        #expect(source.checks.isEmpty)
        model.page = .usage
        usage.show()
        try await a35Until("loaded again") { !usage.data.isLoading && usage.displayedDaily != nil }
        try await reject(fresh)
        let request = try #require(usage.spendRequest)
        let live = try #require(usage.comparison(for: spend, period: request))
        let host = try #require(app.usage.host())
        let sourceHost = app.usage.host
        defer { app.usage.host = sourceHost }
        app.usage.host = { source.checks.isEmpty ? host : ("other", host.connection) }
        try await reject(live)
        #expect(source.checks.count == 2)
    }
}

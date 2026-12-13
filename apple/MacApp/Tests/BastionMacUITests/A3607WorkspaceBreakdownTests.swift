import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private func a3607Report() -> BNUsageReport {
    var report = BNUsageReport()
    for index in 0..<8 {
        var row = BNUsageRow()
        row.keys = ["w\(index)"]
        row.turns = 1
        row.durationMs = 4040
        row.inputNew.reported = 1
        row.cacheRead.reported = 1
        row.cacheWrite.reported = 1
        row.output.reported = 1
        row.reasoning.reported = 1
        row.inputNew.value = UInt64(index * 10)
        row.cacheRead.value = 6
        row.output.value = 3
        row.reasoning.value = 1
        row.costReportedUsd = Double(8 - index)
        report.rows.append(row)
    }
    return report
}

private func a3607Answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
    switch command.body {
    case .limitHistory: return .limitSamples(BNLimitSamples())
    case .usageQuery(let query):
        guard query.groupBy == [.workspace] else { return .usageReport(BNUsageReport()) }
        var report = a3607Report()
        if query.toMs - query.fromMs == UsageRange.week.milliseconds {
            report.rows[0].costReportedUsd = 15
            report.cut = true
        }
        return .usageReport(report)
    default: return nil
    }
}

@Test func a3607_previewAndBreakdownAgreeOnUnknownBucketsOverflowAndUnrankedReports() throws {
    var raw = a3607Report()
    let preview = DashboardUsageBreakdown(raw)
    let breakdown = try #require(WorkspaceBreakdown(raw))
    #expect(preview.total == 360 && breakdown.totalTokens == preview.total)
    #expect(breakdown.input == 328 && breakdown.output == 32)
    #expect(breakdown.totalCost == 36 && breakdown.topID == "w0")
    #expect(breakdown.rows(by: .tokens).last?.inputShare == 0.6)
    #expect(breakdown.rows(by: .cost).first?.id == "w0")
    raw.rows[0].costReportedUsd = 7
    let tied = try #require(WorkspaceBreakdown(raw))
    #expect(tied.topID == nil)
    raw.rows[0].costReportedUsd = 0
    raw.rows[0].turns = 2
    let partial = try #require(WorkspaceBreakdown(raw))
    #expect(partial.topID == nil && partial.costPartial && partial.tokensPartial)
    #expect(partial.tokensPartial == DashboardUsageBreakdown(raw).partial)
    raw.rows[0] = .with { $0.keys = ["w0"] }
    let unknown = try #require(WorkspaceBreakdown(raw))
    #expect(unknown.rows(by: .tokens).last?.tokens == nil)
    #expect(unknown.totalTokens == DashboardUsageBreakdown(raw).total)
    raw.rows[0].output.reported = 1
    raw.rows[0].output.value = .max
    #expect(DashboardUsageBreakdown(raw).total == nil && WorkspaceBreakdown(raw) == nil)
}

@MainActor @Test func a3607_realWorkspaceCardRevealsAndOpensTheOutOfPreviewLeaderWithoutExtraQueries() async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    try await withA35(answer: a3607Answer) { bench in
        let model = try #require(bench.window.dock.controller.dashboard?.model)
        let page = DashboardUsage.of(model)
        let usage = UsageController(shell: bench.window.dock)
        usage.host = { ("home", bench.connection) }
        usage.names = { _ in Dictionary(uniqueKeysWithValues: (0..<8).map { ("w\($0)", "Studio \($0)") }) }
        usage.now = { Date(timeIntervalSince1970: 1_794_493_380) }
        usage.timeZone = .gmt
        page.usage = { usage }
        var opened: [String] = []
        page.openWorkspace = { opened.append("\($0)/\($1)") }
        let view = NSHostingView(rootView: DashboardUsagePage(model: model).background(Color(model.look.tokens.work.color())))
        let size = NSSize(width: 362, height: 820)
        let window = host(view, size: size)
        defer { window.close() }
        @MainActor func node(_ id: String, in root: AnyObject? = nil) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [root ?? view]
            var seen = Set<ObjectIdentifier>()
            while let item = pending.popLast() {
                guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
                if item.accessibilityIdentifier?() == id || item.accessibilityLabel?() == id { return item }
                pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        @MainActor func measure(_ title: String) -> AnyObject? {
            guard let group = node("Workspace measure") else { return nil }
            return node(title, in: group)
        }
        try await a35Until("the token preview") { page.workspaceRequest != nil && node("usage.workspace.explore") != nil }
        #expect(page.workspaceRows.last?.id == "w2" && node("usage.workspace.top") == nil)
        let today = try #require(page.workspaceRequest)
        try #require(node("usage.workspace.explore")?.accessibilityPerformPress?() == true)
        try await a35Until("the workspace cost list") {
            measure("Cost")?.isAccessibilitySelected?() == true && node("usage.workspace.toggle.w0") != nil
        }
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a3607-cost.png")
        try #require(measure("Tokens")?.accessibilityPerformPress?() == true)
        try await a35Until("the token ranking") {
            measure("Tokens")?.isAccessibilitySelected?() == true && node("usage.workspace.toggle.w7") != nil
        }
        try #require(node("usage.workspace.top")?.accessibilityPerformPress?() == true)
        try await a35Until("the most expensive workspace is visible and expanded") {
            guard let target = node("usage.workspace.toggle.w0"), let frame = target.accessibilityFrame?() else { return false }
            return frame.intersects(window.frame) && node("Open workspace Studio 0") != nil
        }
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a3607-tokens.png")
        try #require(node("Open workspace Studio 0")?.accessibilityPerformPress?() == true)
        #expect(opened == ["home/w0"])
        try #require(node("usage.workspace.toggle.w0")?.accessibilityPerformPress?() == true)
        try await a35Until("the details close") { node("Open workspace Studio 0") == nil }
        page.selectPeriod(.week)
        #expect(page.workspaceRequest == nil && page.data.breakdown == nil)
        try await a35Until("a current but incomplete weekly report") { page.workspaceRequest != nil && !page.data.isLoading }
        #expect(page.workspaceRequest != today && page.data.breakdown?.totalCost == 43)
        #expect(page.data.breakdown?.topID == nil && page.data.breakdown?.cut == true)
        try await a35Until("the cut list cannot name a most expensive workspace") { node("usage.workspace.top") == nil }
        let queries = await bench.commands { if case .usageQuery(let query) = $0 { query } else { nil } }
        #expect(queries.map(\.groupBy) == [[.workspace], [.chat], [.workspace], [.chat]])
        usage.host = { ("other", bench.connection) }
        #expect(page.workspaceRequest == nil)
    }
}

@MainActor @Test func a3607_aReconnectedTransportCannotFinishAnOlderPeriodOrPublishAmbiguousIDs() async throws {
    try await withA35(answer: a3607Answer) { bench in
        let model = try #require(bench.window.dock.controller.dashboard?.model)
        let page = DashboardUsage.of(model)
        let usage = UsageController(shell: bench.window.dock)
        usage.host = { ("home", bench.connection) }
        page.usage = { usage }
        let first = await bench.connection.chatActionGeneration
        await bench.host.hold { command in
            if case .usageQuery(let query) = command.body { return query.groupBy == [.workspace] }
            return false
        }
        page.show()
        try await a35Until("an outstanding workspace report") {
            await bench.commands { if case .usageQuery(let query) = $0 { query } else { nil } }.count == 1
        }
        await bench.host.cut(1)
        try await a35Until("the new generation on the same connection") {
            let current = await bench.connection.chatActionGeneration
            return current != nil && first != current
        }
        await bench.host.release()
        try await a35Until("no report from the previous generation") { !page.data.isLoading }
        #expect(page.workspaceRequest == nil && page.data.breakdown == nil && !page.data.dayError.isEmpty)
        page.show()
        try await a35Until("a fresh workspace report") { page.workspaceRequest != nil && !page.data.isLoading }
        await bench.host.set { command in
            if case .usageQuery(let query) = command.body, query.groupBy == [.workspace] {
                var invalid = a3607Report()
                invalid.rows[0].keys = ["w1"]
                return .usageReport(invalid)
            }
            return a3607Answer(command)
        }
        page.selectPeriod(.week)
        try await a35Until("the malformed report") { !page.data.isLoading }
        #expect(page.workspaceRequest == nil && page.data.breakdown == nil)
    }
}

@MainActor @Test func a3607_machineGoingOfflineRemovesTheCachedChartAndItsActions() async throws {
    try await withFixApp(answer: a3607Answer) { app, dock in
        app.usage.names = { _ in ["w0": "An unrelated ledger entry"] }
        dock.controller.attachDashboard()
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .usage)
        let page = DashboardUsage.of(model)
        page.show()
        try await a35Until("the connected Mac") { page.workspaceRequest != nil && !page.data.isLoading }
        let deleted = try #require(page.allWorkspaceRows.first(where: { $0.id == "w0" }))
        #expect(!deleted.opens && deleted.title == "Deleted workspace")
        app.work.isConnected = { _ in false }
        app.render()
        #expect(page.workspaceRequest == nil && page.data.breakdown == nil)
        #expect(page.data.workspaces.rows.isEmpty && page.data.reportInterval == nil)
    }
}

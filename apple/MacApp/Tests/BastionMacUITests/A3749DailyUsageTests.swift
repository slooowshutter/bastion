import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private struct A3749Source: Sendable {
    let snapshot: BNHostSnapshot
    let queries = Shared<[BNUsageQuery]>([])
    let error = Shared(false)

    init() {
        let owner = BNOrganization.with {
            $0.organizationID = BastionID.make()
            $0.name = "Studio"
            $0.createdMs = 1_798_000_000_000
            $0.accounts = ["Office", "Team"].map { name in
                .with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = name }
            }
        }
        snapshot = .with {
            $0.organizations = [owner]
            $0.agents = [.with { $0.agentID = "claude"; $0.kind = .claude; $0.name = "Claude Code" }]
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .limitHistory: return .limitSamples(BNLimitSamples())
        case .usageQuery(let query):
            let owner = snapshot.organizations[0]
            var report = BNUsageReport()
            var days = ["2027-01-15"]
            if query.toMs - query.fromMs == UsageRange.week.milliseconds {
                days = ["2027-01-10", "2027-01-12"] + days
            }
            for (day, key) in days.enumerated() {
                for (index, account) in owner.accounts.enumerated() {
                    report.rows.append(.with {
                        $0.keys = [key, owner.organizationID, "claude", account.name]
                        $0.turns = 1
                        $0.costReportedUsd = Double(day + index + 1)
                    })
                }
            }
            if query.groupBy == [.workspace] || query.groupBy == [.chat] {
                let summary = BNUsageRow.with {
                    $0.keys = ["unknown"]
                    $0.turns = report.rows.reduce(0) { $0 + $1.turns }
                    $0.costReportedUsd = report.rows.reduce(0) { $0 + $1.costReportedUsd }
                }
                report.rows = [summary]
                return .usageReport(report)
            }
            queries.change { $0.append(query) }
            if error.value { return a35Error(.failedPrecondition, "Internal host detail") }
            return .usageReport(report)
        default: return nil
        }
    }
}

@MainActor private func a3749Usage(
    _ run: @MainActor (A3749Source, AppModel, DashboardModel, DashboardUsage) async throws -> Void
) async throws {
    let source = A3749Source()
    try await withFixApp(snapshot: source.snapshot, answer: { source.answer($0) }) { app, dock in
        try await a923Until("Box's organization") { app.work.hosts().first?.work.organizations.count == 1 }
        app.usage.now = { Date(timeIntervalSince1970: 1_800_000_000) }
        app.usage.timeZone = .gmt
        dock.controller.attachDashboard()
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .usage)
        let usage = DashboardUsage.of(model)
        usage.show()
        try await a923Until("the live day is ready") { !usage.data.isLoading && usage.displayedDaily != nil }
        #expect(source.queries.value.isEmpty)
        try await run(source, app, model, usage)
    }
}

@MainActor @Test(arguments: [318, 880])
func a3749_explicitChartSelectionRefreshAndHideOnTheUsagePage(_ width: Int) async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let previous = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: previous), with: key) }

    try await a3749Usage { source, _, model, usage in
        let view = NSHostingView(rootView: DashboardUsagePage(model: model).background(Color(model.look.tokens.work.color())))
        let size = NSSize(width: CGFloat(width), height: CGFloat(width) < DashboardUsageMetrics.twoFrom ? 1760 : 1310)
        let window = host(view, size: size)
        defer { window.close() }

        @MainActor func node(_ id: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var nodes: [AnyObject] = [view]
            var seen = Set<ObjectIdentifier>()
            while let element = nodes.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                if element.accessibilityIdentifier?() == "usage.daily." + id { return element }
                nodes += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        try await a923Until("the chart button") { node("show") != nil && !usage.data.isLoading }
        let day = try #require(usage.displayedDaily)
        usage.selectPeriod(.week)
        try await a923Until("the weekly report") { node("show") != nil && !usage.data.isLoading }
        usage.readDaily(day.id)
        #expect(source.queries.value.isEmpty && node("total") == nil)
        let week = try #require(usage.displayedDaily)
        try #require(node("show")?.accessibilityPerformPress?() == true)
        try await a923Until("a chart of reported costs") { node("total") != nil && node("detail") != nil }
        guard case .report(let report) = usage.displayedDaily?.phase else {
            Issue.record("Missing daily report")
            return
        }
        #expect(report.totalUSD == 15)
        #expect(report.totalUSD == usage.data.spend.total)
        #expect(report.accounts == ["Studio · Claude Code · Office", "Studio · Claude Code · Team"])
        let query = try #require(source.queries.value.first)
        #expect(query.groupBy == [.day, .organization, .agent, .account])
        #expect((query.fromMs..<query.toMs) == week.target.spend.interval)
        #expect(query.utcOffsetMinutes == 0)
        try #require(node("previous")?.accessibilityPerformPress?() == true)
        try await a923Until("previous reported day") {
            guard let detail = node("detail") else { return false }
            let read: (() -> Any?)? = detail.accessibilityValue
            return ((read?() as? String) ?? "").contains("2027-01-12") || detail.accessibilityLabel?()?.contains("2027-01-12") == true
        }
        #expect(source.queries.value.count == 1)
        try #require(node("refresh")?.accessibilityPerformPress?() == true)
        try await a923Until("an explicit refresh") { node("total") != nil && source.queries.value.count == 2 }
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a3749-daily-\(width).png")
        try #require(node("hide")?.accessibilityPerformPress?() == true)
        try await a923Until("daily breakdown closed") { node("total") == nil && node("show") != nil }
        #expect(source.queries.value.count == 2)
    }
}

@MainActor @Test func a3749_failureExplicitRetryAndInvalidationByAccountEpochZoneAndPage() async throws {
    try await a3749Usage { source, app, model, usage in
        let first = try #require(usage.displayedDaily)
        source.error.value = true
        usage.readDaily(first.id)
        usage.readDaily(first.id)
        try await a923Until("a redacted failure") {
            if case .failed(let reason) = usage.displayedDaily?.phase {
                return reason.contains("complete") && !reason.contains("Internal host detail")
            }
            return false
        }
        #expect(source.queries.value.count == 1)
        let retry = try #require(usage.displayedDaily)
        source.error.value = false
        usage.readDaily(retry.id)
        try await a923Until("the requested retry only") {
            if case .report(let report) = usage.displayedDaily?.phase { return report.totalUSD == 3 }
            return false
        }
        let current = try #require(usage.displayedDaily)
        let host = current.target.host.id
        app.hosts[host]?.work.organizations[0].accounts[0].name = "Studio desk"
        #expect(usage.displayedDaily == nil)
        usage.refreshSwitching()
        let renamed = try #require(usage.displayedDaily)
        guard case .closed = renamed.phase else { Issue.record("A changed account kept the old chart"); return }
        usage.readDaily(current.id)
        app.hosts[host]?.state.epoch = current.target.epoch + 1
        #expect(usage.displayedDaily == nil)
        usage.refreshSwitching()
        usage.readDaily(renamed.id)
        let next = try #require(usage.displayedDaily)
        app.usage.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        usage.readDaily(next.id)
        #expect(usage.displayedDaily == nil)
        app.usage.timeZone = .gmt
        model.page = .agents
        usage.readDaily(next.id)
        #expect(usage.displayedDaily == nil)
        #expect(source.queries.value.count == 2)
    }
}

@MainActor @Test func a3749_aReplyFromTheOldMacCannotBeShownOnTheNextOne() async throws {
    try await a3749Usage { source, app, _, usage in
        let host = try #require(app.usage.host())
        let old = try #require(usage.displayedDaily)
        let original = app.usage.host
        app.usage.host = { source.queries.value.isEmpty ? host : ("other", host.connection) }
        usage.readDaily(old.id)
        try await a923Until("the old host reply was refused") { source.queries.value.count == 1 && usage.daily == nil }
        app.usage.host = original
        usage.show()
        try await a923Until("the newly loaded period is available") { !usage.data.isLoading && usage.displayedDaily != nil }
        usage.readDaily(old.id)
        guard case .closed = usage.displayedDaily?.phase else { Issue.record("Stale daily spending"); return }
        let current = try #require(usage.displayedDaily)
        usage.readDaily(current.id)
        usage.leaveDaily()
        #expect(usage.displayedDaily == nil)
        usage.refreshSwitching()
        guard case .closed = usage.displayedDaily?.phase else { Issue.record("Lost the loaded period"); return }
        usage.readDaily(current.id)
        app.work.isConnected = { _ in false }
        app.render()
        #expect(usage.displayedDaily == nil)
        #expect(source.queries.value.count == 1)
    }
}

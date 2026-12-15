import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4300_callCountUsesTheLoadedDayOnlyOnExplicitRequestAndRejectsRetiredVisits() async throws {
    let calls = Shared<[BNUsageQuery]>([])
    try await withFixApp(answer: { command in
        switch command.body {
        case .limitHistory: return .limitSamples(.init())
        case .usageQuery(let query):
            var report = BNUsageReport()
            if query.groupBy == [.source] {
                calls.change { $0.append(query) }
                report.rows = [.with { $0.keys = ["agent"]; $0.calls = 5 }]
            } else {
                report.rows = [.with {
                    $0.keys = ["recorded"]
                    $0.turns = 1
                    $0.costReportedUsd = 4
                    $0.output = .with { $0.value = 6; $0.reported = 1 }
                }]
            }
            return .usageReport(report)
        default: return nil
        }
    }) { app, dock in
        try await a35Until("the live host") { app.hosts["rec-box"]?.state.epoch != nil }
        app.usage.now = { Date(timeIntervalSince1970: 1_800_000_000) }
        app.usage.timeZone = try #require(TimeZone(identifier: "Asia/Kathmandu"))
        dock.controller.attachDashboard()
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .usage)
        let usage = DashboardUsage.of(model)
        usage.show()
        try await a35Until("the loaded report") { !usage.data.isLoading && usage.displayedDaily != nil }
        let day = try #require(usage.displayedDaily?.target)
        let visit = usage.modelVisit
        #expect(usage.data.breakdown?.totalTokens == 6)
        guard case .reported = await usage.modelSpend(day.spend) else {
            Issue.record("Missing model breakdown")
            return
        }
        #expect(calls.value.isEmpty)
        let count = try await usage.spendToolCalls(day, visit: visit)
        #expect(count == 5)
        let query = try #require(calls.value.first)
        #expect(query.fromMs == day.spend.interval.lowerBound && query.toMs == day.spend.interval.upperBound)
        #expect(Int(query.utcOffsetMinutes) == day.query.offsetMinutes && query.filter.isEmpty)
        @MainActor func reject(_ item: DashboardUsage.Daily.Target, _ id: UUID) async throws {
            do {
                _ = try await usage.spendToolCalls(item, visit: id)
                Issue.record("Read calls outside the verified day")
            } catch is CancellationError {}
        }
        let shell = try #require(dock.controller.workShell)
        shell.setSheet(NSView())
        try await reject(day, visit)
        shell.setSheet(nil)
        usage.selectPeriod(.week)
        try await a35Until("the weekly report") { !usage.data.isLoading && usage.displayedDaily != nil }
        try await reject(day, visit)
        let week = try #require(usage.displayedDaily?.target)
        try await reject(week, usage.modelVisit)
        usage.selectPeriod(.today)
        try await a35Until("the new day visit") { !usage.data.isLoading && usage.displayedDaily != nil }
        try await reject(day, visit)
        #expect(calls.value.count == 1)
    }
}

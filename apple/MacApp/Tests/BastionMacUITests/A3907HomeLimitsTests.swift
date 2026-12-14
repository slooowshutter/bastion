import BastionKit
import Testing

@testable import BastionMacUI

private func a3907Answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
    switch command.body {
    case .limitHistory:
        return .limitSamples(BNLimitSamples())
    case .usageQuery(let query):
        var report = BNUsageReport()
        if query.groupBy == [.workspace] {
            var row = BNUsageRow()
            row.keys = ["workspace"]
            row.turns = 1
            row.costReportedUsd = query.toMs - query.fromMs == UsageRange.week.milliseconds ? 35 : 5
            report.rows = [row]
        }
        return .usageReport(report)
    default: return nil
    }
}

@MainActor @Test func a3907_homeReadsTodayWithoutChangingTheSelectedWeekOrRepeatingTheReads() async throws {
    try await withA35(answer: a3907Answer) { bench in
        let model = try #require(bench.window.dock.controller.dashboard?.model)
        let page = DashboardUsage.of(model)
        let usage = UsageController(shell: bench.window.dock)
        usage.host = { ("home", bench.connection) }
        page.usage = { usage }
        page.accounts = { [UsageAccount(name: "Studio")] }
        #expect(DashboardUsage.forHome(model) === page)
        page.selectPeriod(.week)
        try await a35Until("the week on Usage") { !page.data.isLoading && page.data.spend.total == 35 }
        #expect(page.homeLimits.notConnected && page.homeLimits.accounts.isEmpty)
        let day = DashboardUsage.forHome(model)
        #expect(day !== page)
        day.show()
        try await a35Until("today on Home") { !day.data.isLoading && day.homeLimits.spend.total == 5 }
        #expect(day.homeLimits.period == .today && day.homeLimits.accounts.first?.name == "Studio")
        #expect(page.data.period == .week && page.data.spend.total == 35)
        #expect(DashboardUsage.forHome(model) === day)
        let queries = await bench.commands { if case .usageQuery(let query) = $0 { query } else { nil } }
        #expect(queries.filter { $0.groupBy == [.workspace] }.count == 2)
        usage.host = { ("office", bench.connection) }
        #expect(day.homeLimits.notConnected && day.homeLimits.spend.total == nil)
        #expect(day.homeLimits.accounts.isEmpty && day.homeLimits.sections.isEmpty)
        usage.host = { nil }
        #expect(day.homeLimits.notConnected && day.homeLimits.accounts.isEmpty)
        page.selectPeriod(.today)
        #expect(DashboardUsage.forHome(model) === page)
    }
}

@MainActor @Test func a3907_offlineMacHidesThePreviousAccountAndSpend() async throws {
    try await withFixApp(answer: a3907Answer) { app, dock in
        dock.controller.attachDashboard()
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        let day = DashboardUsage.forHome(model)
        day.accounts = { [UsageAccount(name: "Work")] }
        day.show()
        try await a35Until("connected limits") { !day.data.isLoading && day.homeLimits.spend.total == 5 }
        #expect(day.homeLimits.accounts.first?.name == "Work")
        app.work.isConnected = { _ in false }
        app.render()
        #expect(day.homeLimits.notConnected && day.homeLimits.accounts.isEmpty)
        #expect(day.homeLimits.spend.total == nil)
    }
}

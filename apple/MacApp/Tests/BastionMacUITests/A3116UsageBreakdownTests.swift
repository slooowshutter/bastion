import BastionKit
import Foundation
import Testing

@testable import BastionMacUI

private func a3116Answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
    switch command.body {
    case .limitHistory:
        return .limitSamples(BNLimitSamples())
    case .usageQuery(let query):
        let week = query.toMs - query.fromMs == UsageRange.week.milliseconds
        var report = BNUsageReport()
        var row = BNUsageRow()
        row.keys = [query.groupBy == [.workspace] ? "workspace" : "chat"]
        row.turns = 2
        row.sharedTurns = 1
        row.durationMs = 4040
        row.inputNew.value = week ? 900 : 90
        row.inputNew.reported = row.turns
        row.output.value = 10
        row.output.reported = row.turns
        row.costReportedUsd = 0.32
        report.rows = [row]
        return .usageReport(report)
    default: return nil
    }
}

@MainActor
private func a3116Page(_ bench: A35Bench) throws -> (DashboardUsage, UsageController) {
    let model = try #require(bench.window.dock.controller.dashboard?.model)
    let page = DashboardUsage.of(model)
    let usage = UsageController(shell: bench.window.dock)
    usage.host = { ("home", bench.connection) }
    usage.names = { host in ["workspace": "Project on \(host)", "chat": "Chat on \(host)"] }
    usage.now = { Date(timeIntervalSince1970: 1_794_493_380) }
    usage.timeZone = .gmt
    page.usage = { usage }
    return (page, usage)
}

@Test func a3116_allRanksUseTheirOwnReportAndKeepZeroDistinctFromMissing() throws {
    var rows = (1...8).map { count -> UsageRowValue in
        var row = UsageRowValue(keys: ["w\(count)"])
        row.output = UInt64(count)
        return row
    }
    var zero = UsageRowValue(keys: ["zero"])
    zero.inputNew = 0
    var missing = UsageRowValue(keys: ["missing"])
    missing.costUsd = 0.25
    rows += [zero, missing]
    let report = DashboardUsageBreakdown(rows: rows, cut: true)
    let ranked = report.ranked(hostID: "mac") { ($0, "", true) }
    #expect(report.total == 36 && report.partial)
    #expect(report.note.contains("part of this list"))
    #expect(DashboardUsageData.preview(ranked).map(\.id) == ["w8", "w7", "w6", "w5", "w4", "w3"])
    #expect(ranked.suffix(4).map(\.id) == ["w2", "w1", "zero", "missing"])
    #expect(ranked.first?.share == 22)
    #expect(ranked.first { $0.id == "zero" }?.tokens == 0)
    #expect(ranked.last?.tokens == nil && ranked.last?.share == nil)
    #expect(ranked.last?.value.costUsd == 0.25)
    #expect(DashboardUsageBreakdown(rows: [missing]).total == nil)
    #expect(DashboardUsageBreakdown.cost(0) == "Not available")
    #expect(DashboardUsageBreakdown.cost(.nan) == "Not available")
    #expect(DashboardUsageBreakdown.cost(missing.costUsd) == "$0.25")
}

@Test func a3116_incompleteBucketsAreMarkedEvenWhenEveryBucketHasAValue() {
    var row = BNUsageRow()
    row.keys = ["w"]
    row.turns = 2
    row.output.value = 300
    row.output.reported = 1
    row.inputNew.reported = 2
    row.cacheRead.reported = 2
    row.cacheWrite.reported = 2
    row.reasoning.reported = 2
    var report = BNUsageReport()
    report.rows = [row]
    let partial = DashboardUsageBreakdown(report)
    #expect(partial.partial && !partial.note.isEmpty)
    #expect(partial.total == 300)
    #expect(partial.rows.first?.buckets == [0, 0, 0, 300, 0])
    report.rows[0].output.reported = 2
    #expect(!DashboardUsageBreakdown(report).partial)
    report.rows[0].cacheRead.value = .max
    #expect(DashboardUsageBreakdown(report).total == nil)
}

@MainActor @Test func a3116_weekUsesTwoNewQueriesAndKeepsTheLimitHistoryAndNavigation() async throws {
    try await withA35(answer: a3116Answer) { bench in
        let (page, usage) = try a3116Page(bench)
        var opened: [String] = []
        page.openWorkspace = { opened.append("\($0)/\($1)") }
        usage.openChat = { opened.append($0) }
        page.show()
        try await a35Until("today") { !page.data.isLoading }
        #expect(page.data.workspaces.total == 100)
        let history = page.ledger
        page.selectPeriod(.week)
        page.selectPeriod(.week)
        try await a35Until("the week") { !page.data.isLoading }
        let queries = await bench.commands { if case .usageQuery(let query) = $0 { query } else { nil } }
        #expect(queries.map(\.groupBy) == [[.workspace], [.chat], [.workspace], [.chat]])
        #expect(queries.prefix(2).allSatisfy { $0.fromMs == 1_794_441_600_000 })
        #expect(queries.suffix(2).allSatisfy { $0.toMs - $0.fromMs == UsageRange.week.milliseconds })
        let histories = await bench.commands { if case .limitHistory(let history) = $0 { history } else { nil } }
        #expect(histories.count == 1 && page.ledger == history)
        #expect(page.data.workspaces.total == 910 && page.data.chats.total == 910)
        let row = try #require(page.allWorkspaceRows.first)
        #expect(row.value.buckets == [900, nil, nil, 10, nil])
        #expect(row.value.durationMs == 4040 && row.value.sharedTurns == 1 && row.value.turns == 2)
        #expect(row.value.costUsd == 0.32)
        page.open(row, isChat: false)
        page.open(try #require(page.allChatRows.first), isChat: true)
        #expect(opened == ["home/workspace", "chat"])
    }
}

@MainActor @Test func a3116_aLateWeekAndAHostChangeCannotOverwriteTodayOrOpenAnOldRow() async throws {
    try await withA35(answer: a3116Answer) { bench in
        let (page, usage) = try a3116Page(bench)
        page.show()
        try await a35Until("today") { !page.data.isLoading }
        let old = try #require(page.allWorkspaceRows.first)
        page.openWorkspace = { _, _ in Issue.record("A stale workspace opened on the new host.") }
        await bench.host.hold { command in
            guard case .usageQuery(let query) = command.body else { return false }
            return query.toMs - query.fromMs == UsageRange.week.milliseconds
        }
        page.selectPeriod(.week)
        try await a35Until("the host got the weekly request") {
            await bench.commands { if case .usageQuery(let query) = $0 { query } else { nil } }.count == 3
        }
        page.selectPeriod(.today)
        usage.host = { ("work", bench.connection) }
        page.show()
        await bench.host.release()
        try await a35Until("today on the new host") { page.data.hostID == "work" && !page.data.isLoading }
        #expect(page.data.period == .today)
        #expect(page.allWorkspaceRows.first?.title == "Project on work")
        #expect(page.allChatRows.first?.title == "Chat on work")
        #expect(page.data.chats.total == 100 && page.data.workspaces.total == 100)
        page.open(old, isChat: false)
    }
}

@MainActor @Test func a3116_aFailedChatQueryDoesNotPairTheWeekWithAnOldDay() async throws {
    try await withA35(answer: a3116Answer) { bench in
        let (page, _) = try a3116Page(bench)
        page.show()
        try await a35Until("today") { !page.data.isLoading }
        await bench.host.set { command in
            if case .usageQuery(let query) = command.body, query.groupBy == [.chat] { return a35Error(.failedPrecondition, "No chat report") }
            return a3116Answer(command)
        }
        page.selectPeriod(.week)
        try await a35Until("failed weekly report") { !page.data.isLoading }
        #expect(page.data.dayError.contains("No chat report"))
        #expect(page.data.chats.rows.isEmpty && page.data.workspaces.rows.isEmpty)
        #expect(page.data.summary.error.isEmpty)
    }
}

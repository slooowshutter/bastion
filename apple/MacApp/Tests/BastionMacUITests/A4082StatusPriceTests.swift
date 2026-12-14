import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private func a4082Report() -> BNUsageReport {
    var report = BNUsageReport()
    for key in ["free", "missing", "paid"] {
        report.rows.append(.with {
            $0.keys = [key]
            $0.turns = 1
            $0.costReportedUsd = key == "paid" ? 1.25 : 0
        })
        report.priceCoverage.append(.with {
            $0.key = key
            $0.rows = 1
            $0.reported = key == "missing" ? 0 : 1
        })
    }
    return report
}

@Test func a4082_onlyAnExactVerifiedPriceCanMakeZeroVisible() {
    var report = a4082Report()
    func price(_ key: String) -> Double? {
        StatusWorkspaceWeek.price(of: key, rows: UsageRowValue.pricedRows(in: report))
    }
    #expect(price("free") == 0 && price("paid") == 1.25)
    #expect(price("missing") == nil && price("absent") == nil)
    report.rows.removeLast()
    report.priceCoverage.removeLast()
    #expect(price("free") == 0 && price("missing") == nil)
    report.priceCoverage[1].reported = 2
    #expect(price("free") == nil)
    report = a4082Report()
    report.priceCoverage.removeAll()
    #expect(price("free") == nil && price("paid") == 1.25)
}

@MainActor @Test func a4082_theWeeklySummaryCarriesCoverageThroughToTheSelectedStatusItem() async throws {
    let response = Shared(a4082Report())
    try await withA35(answer: { command in
        switch command.body {
        case .limitHistory: return .limitSamples(BNLimitSamples())
        case .usageQuery(let query): return .usageReport(query.groupBy == [.workspace] ? response.value : BNUsageReport())
        default: return nil
        }
    }) { bench in
        let usage = UsageController(shell: bench.window.dock)
        let now = Date(timeIntervalSince1970: 1_794_493_380)
        usage.now = { now }
        usage.timeZone = .gmt
        usage.host = { ("box", bench.connection) }
        var work = WorkState()
        work.workspaces = ["free", "missing", "paid"].map { id in
            BNWorkspace.with { $0.workspaceID = id; $0.state = .ready }
        }
        let host = WorkHost(chip: HostChip(id: "box", name: "Box", shortName: "box", colorHex: ""), work: work)
        var opened = 0
        var actions = AppStatusActions.none
        actions.openUsage = { opened += 1 }
        @MainActor func current(_ id: String) -> StatusBarItem? {
            var state = AppStatusState(machines: [.init(id: "box", name: "Box")], hostID: "box", workspaceID: id)
            state.week = StatusWorkspaceWeek(selection: state, hosts: [host], usage: usage, connection: bench.connection)
            return AppStatusWords.cost(state, actions)
        }
        @MainActor func load() async throws {
            usage.show()
            try await a35Until("weekly price coverage") { usage.summarySource != nil && usage.model?.isLoading == false }
        }
        try await load()
        let free = try #require(current("free"))
        #expect(free.text == "$0.00" && free.tooltip.contains("reported costs only"))
        free.click?(NSView())
        #expect(opened == 1 && current("paid")?.text == "$1.25" && current("missing") == nil)
        let reads = await bench.commands { if case .usageQuery(let query) = $0, query.groupBy == [.workspace] { query } else { nil } }
        #expect(reads.count == 1)
        usage.invalidateSummarySource()
        #expect(current("free") == nil)
        var invalid = a4082Report()
        invalid.priceCoverage[1].key = "different"
        response.value = invalid
        try await load()
        #expect(current("paid") == nil && current("free") == nil)
    }
}

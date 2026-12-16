import Testing
@testable import BastionKit

private func a4288Report(reported: UInt64 = 1) -> BNUsageReport {
    var report = BNUsageReport()
    let ids = [BastionID.make(), BastionID.make()].sorted()
    for (index, id) in ids.enumerated() {
        let count = index == 0 ? reported : 1
        report.rows.append(.with {
            $0.keys = [id]
            $0.turns = 1
            $0.costReportedUsd = index == 0 ? 5 : 0
            $0.inputNew = .with { $0.value = index == 0 ? 6 : 12; $0.reported = count }
            $0.cacheRead.reported = count
            $0.cacheWrite.reported = count
            $0.output = .with { $0.value = index == 0 ? 2 : 0; $0.reported = count }
            $0.reasoning.reported = count
        })
        let models = index == 0 ? ["a", "b"] : ["a"]
        report.priceCoverage.append(.with {
            $0.key = id
            $0.rows = UInt64(models.count)
            $0.reported = $0.rows
        })
        for model in models {
            report.workspaceModels.append(.with { $0.workspaceID = id; $0.model = model; $0.turns = 1 })
        }
    }
    return report
}

@Test func a4288_oneModelMissingEveryBucketDoesNotChangeTheKnownSumsOrRanking() throws {
    let report = a4288Report()
    let chart = try #require(WorkspaceBreakdown(report))
    #expect(WorkspaceBreakdown.partialTokens(report) && chart.tokensPartial)
    #expect(chart.totalTokens == 20 && chart.input == 18 && chart.output == 2)
    #expect(!chart.costPartial && chart.totalCost == 5 && chart.topID == report.priceCoverage[0].key)
    #expect(chart.rows(by: .cost).map(\.tokens) == [8, 12])
    #expect(chart.rows(by: .tokens).map(\.cost) == [0, 5])
    #expect(chart.rows(by: .tokens).last?.offset == 0.6)
}

@Test func a4288_explicitZeroTokensCountEvenWhenModelPricesAreMissing() throws {
    var report = a4288Report(reported: 2)
    report.workspaceModels = []
    report.rows[0].costReportedUsd = 0
    report.priceCoverage[0].reported = 0
    let chart = try #require(WorkspaceBreakdown(report))
    #expect(!chart.tokensPartial && chart.totalTokens == 20)
    #expect(chart.costPartial && chart.totalCost == 0 && chart.topID == nil)
    #expect(chart.rows(by: .tokens).map(\.cost) == [0, nil])
    report = a4288Report()
    report.workspaceModels = []
    report.rows[0].costReportedUsd = 0
    report.priceCoverage[0].reported = 0
    #expect(WorkspaceBreakdown.partialTokens(report))
}

@Test func a4288_legacyAndNonaggregateRowsKeepTheirOriginalTokenChecks() {
    var report = a4288Report()
    report.priceCoverage = []
    report.workspaceModels = []
    #expect(!WorkspaceBreakdown.partialTokens(report))
    report.rows[0].turns = 2
    #expect(WorkspaceBreakdown.partialTokens(report))
    report = a4288Report()
    report.rows[0].chatID = "chat"
    report.rows[0].turnID = "turn"
    report.rows[0].tsMs = 1
    #expect(!WorkspaceBreakdown.partialTokens(report))
    report.rows[0].output.reported = 2
    #expect(WorkspaceBreakdown.partialTokens(report))
}

@Test func a4288_invalidCoverageInAnotherGroupCannotChangeTokenCoverageOrAssignPrices() throws {
    func check(_ mutate: (inout BNUsageReport) -> Void) throws {
        var report = a4288Report()
        mutate(&report)
        let chart = try #require(WorkspaceBreakdown(report))
        #expect(!chart.tokensPartial && chart.totalTokens == 20)
        #expect(chart.totalCost == nil && chart.costPartial && chart.topID == nil)
        #expect(chart.rows(by: .cost).allSatisfy { $0.modelSummary == nil })
    }
    try check { $0.priceCoverage.reverse() }
    try check { $0.priceCoverage.removeLast() }
    try check { $0.priceCoverage[1].reported = 2 }
    try check { $0.rows[1].calls = 1 }
    try check { $0.rows[1].keys = ["café"]; $0.priceCoverage[1].key = "cafe\u{301}" }
}

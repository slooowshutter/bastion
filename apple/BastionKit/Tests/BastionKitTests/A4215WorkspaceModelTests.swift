import Testing
@testable import BastionKit

private func a4215Report() -> BNUsageReport {
    let ids = [BastionID.make(), BastionID.make()].sorted()
    var report = BNUsageReport()
    for id in ids {
        report.rows.append(.with { $0.keys = [id]; $0.turns = 3; $0.costReportedUsd = 5 })
        report.priceCoverage.append(.with { $0.key = id; $0.rows = 4; $0.reported = 2 })
        report.workspaceModels.append(.with { $0.workspaceID = id; $0.model = "a"; $0.turns = 1 })
        report.workspaceModels.append(.with { $0.workspaceID = id; $0.model = "studio/b-2.1"; $0.turns = 3 })
    }
    return report
}

@Test func a4215_sharedTurnsDoNotDistortFrequencyOrMixWorkspaces() throws {
    var report = a4215Report()
    report.workspaceModels[2].turns = 2
    report.workspaceModels[3].turns = 2
    let reportID = report.rows[0].keys[0]
    let value = try #require(WorkspaceBreakdown(report))
    #expect(value.totalCost == 10 && value.costPartial)
    for measure in WorkspaceBreakdown.Measure.allCases {
        let rows = value.rows(by: measure)
        #expect(rows.first { $0.id == reportID }?.modelSummary == "Most used · studio/b-2.1 · 3 of 3 turns")
        #expect(rows.first { $0.id != reportID }?.modelSummary == nil)
    }
}

@Test func a4215_absentOrInconsistentMetadataNeverDisplacesPrices() throws {
    func check(_ change: (inout BNUsageReport) -> Void) throws {
        var report = a4215Report()
        change(&report)
        let value = try #require(WorkspaceBreakdown(report))
        #expect(value.rows(by: .cost).allSatisfy { $0.modelSummary == nil })
        #expect(value.totalCost == 10)
    }
    try check { $0.workspaceModels = [] }
    try check { $0.cut = true }
    try check { $0.priceCoverage = [] }
    try check { $0.workspaceModels[2].turns = 0 }
    try check { $0.workspaceModels[3].turns = 4 }
    try check { $0.workspaceModels[2].turns = .max }
    try check { $0.workspaceModels[2].workspaceID = BastionID.make() }
    try check { $0.workspaceModels.swapAt(0, 1) }
    try check { $0.workspaceModels[1].model = "a" }
    try check { $0.workspaceModels.removeLast() }
    try check { $0.workspaceModels.append(.with { $0.workspaceID = BastionID.make() }) }
    try check {
        $0.rows[1].turns = .max
        $0.priceCoverage[1].rows = .max
        $0.workspaceModels[3].turns = .max
    }
}

@Test func a4215_unidentifiedModelsHideOnlyTheAffectedWorkspace() throws {
    for name in ["", "unknown", "a\u{202e}", "a\n", "a://example", "a:password:example"] {
        var report = a4215Report()
        report.workspaceModels[0].model = name
        // Keep the host's byte ordering so only the unidentifiable label is under test.
        if report.workspaceModels[1].model.utf8.lexicographicallyPrecedes(name.utf8) {
            report.workspaceModels.swapAt(0, 1)
        }
        let rows = try #require(WorkspaceBreakdown(report)).rows(by: .cost)
        #expect(rows.first { $0.id == report.rows[0].keys[0] }?.modelSummary == nil)
        #expect(rows.first { $0.id == report.rows[1].keys[0] }?.modelSummary != nil)
    }
}

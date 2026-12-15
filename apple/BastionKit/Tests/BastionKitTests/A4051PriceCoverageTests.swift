import Foundation
import Testing
@testable import BastionKit

private func priced4051(_ entries: [(String, Double, UInt64, UInt64)]) -> BNUsageReport {
    var report = BNUsageReport()
    for (name, amount, rows, prices) in entries {
        report.rows.append(.with {
            $0.keys = [name]; $0.turns = 1; $0.costReportedUsd = amount
            $0.inputNew.value = 6; $0.inputNew.reported = 1
        })
        report.priceCoverage.append(.with {
            $0.key = name; $0.rows = rows; $0.reported = prices
        })
    }
    return report
}

@Test func a4051_explicitZeroIsNeitherMissingNorAReasonToDivideByZero() throws {
    let report = priced4051([("first", 0, 2, 2), ("next", 0, 1, 1)])
    let model = ModelSpend(report)
    #expect(!model.partial && model.total == 0)
    #expect(model.parts.map(\.amount) == [0, 0])
    #expect(model.parts.allSatisfy { $0.share == nil })
    #expect(WorkspaceSpend.reportedDollars(0) == "$0.00")
    #expect(WorkspaceSpend.dollars(0) == "Not reported")
    let zero = WorkspaceSpend(report)
    #expect(zero.total == 0 && !zero.partial)
    #expect(zero.parts.map(\.amount) == [0, 0])
    let other = WorkspaceSpend(priced4051([("paid", 2, 1, 1)]))
    #expect(other.change(from: zero) == nil)
    #expect(zero.change(from: zero) == nil)
    let workspace = try #require(WorkspaceBreakdown(report))
    #expect(workspace.topID == nil && workspace.totalCost == 0 && !workspace.costPartial)
    #expect(workspace.rows(by: .cost).allSatisfy { $0.width == 0 && $0.cost == 0 })
    #expect(workspace.rows(by: .tokens).map(\.width) == [0.5, 0.5])
}

@Test func a4051_oneTurnMayHaveKnownAndUnknownModelPrices() throws {
    let report = priced4051([("mixed", 4, 3, 1), ("missing", 0, 1, 0), ("free", 0, 2, 2)])
    let model = ModelSpend(report)
    #expect(model.total == 4 && model.partial)
    #expect(model.parts.map(\.id) == ["mixed", "free"])
    #expect(model.parts.map(\.share) == [1, 0])
    let workspace = try #require(WorkspaceBreakdown(report))
    #expect(workspace.topID == nil && workspace.costPartial && workspace.totalCost == 4)
    #expect(workspace.rows(by: .cost).map(\.cost) == [4, 0, nil])
    #expect(workspace.totalTokens == 18)
    var cut = report
    cut.cut = true
    #expect(ModelSpend(cut).parts.allSatisfy { $0.share == nil })
    var legacy = report
    legacy.priceCoverage = []
    #expect(UsageRowValue.pricedRows(in: legacy).map(\.reportedCost) == [4, nil, nil])
    let paid = priced4051([("paid", 2, 1, 1)])
    #expect(WorkspaceSpend(report).change(from: WorkspaceSpend(paid)) == nil)
    let all = priced4051([("paid", 4, 2, 2), ("free", 0, 1, 1)])
    #expect(WorkspaceSpend(all).change(from: WorkspaceSpend(paid)) == 1)
    #expect(WorkspaceBreakdown(all)?.topID == "paid")
}

@Test func a4051_inconsistentCoverageCannotRelabelUnknownCharges() throws {
    let source = priced4051([("café", 0, 1, 1), ("paid", 2, 2, 1)])
    for mutation in 0...12 {
        var report = source
        switch mutation {
        case 0: report.priceCoverage.reverse()
        case 1: report.priceCoverage[0].key = "cafe\u{301}"
        case 2: report.priceCoverage[0].rows = 0
        case 3: report.priceCoverage[0].reported = 2
        case 4: report.priceCoverage[1].reported = 0
        case 5: report.rows[0].calls = 1
        case 6: report.rows[1].turns = 0
        case 7: report.rows[1].turns = 3
        case 8: report.rows[1].sharedTurns = 2
        case 9: report.priceCoverage.removeLast()
        case 10: report.priceCoverage.append(source.priceCoverage[1])
        case 11:
            report.priceCoverage[1].key = "café"
            report.rows[1].keys = ["café"]
        default: report.rows[0].chatID = "unexpected"
        }
        let rows = UsageRowValue.pricedRows(in: report)
        #expect(rows.allSatisfy { $0.reportedCost == nil && $0.tokens == 6 })
        let model = ModelSpend(report)
        #expect(model.total == nil && model.parts.isEmpty && model.partial)
        #expect(WorkspaceSpend(report).total == nil)
    }
}

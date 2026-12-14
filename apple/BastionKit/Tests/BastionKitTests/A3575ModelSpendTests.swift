import Testing
@testable import BastionKit

private func modelReport(_ amounts: [(String, Double)], cut: Bool = false) -> BNUsageReport {
    var report = BNUsageReport()
    report.cut = cut
    report.rows = amounts.map { id, amount in .with { $0.keys = [id]; $0.costReportedUsd = amount } }
    return report
}

@Test func a3575_onlySharesOfKnownPricesAreAvailable() {
    let report = modelReport([("Beta", 2), ("Delta", 0), ("Alpha", 2), ("Gamma", 4)])
    let spend = ModelSpend(report)
    #expect(spend.partial && !spend.cut)
    #expect(spend.total == 8)
    #expect(spend.parts.map(\.title) == ["Gamma", "Alpha", "Beta"])
    #expect(spend.parts.map(\.share) == [0.5, 0.25, 0.25])
    var cut = report
    cut.cut = true
    let subset = ModelSpend(cut)
    #expect(subset.partial && subset.cut && subset.total == 8)
    #expect(subset.parts.allSatisfy { $0.share == nil })
}

@Test func a3575_uncertainReportsDoNotShowAFreeModelOrAnInventedTotal() {
    for cost in [Double.nan, .infinity, -1.0, 0] {
        let spend = ModelSpend(modelReport([("a", cost)]))
        #expect(spend.total == nil && spend.parts.isEmpty && spend.partial)
    }
    #expect(ModelSpend(modelReport([("a", 1), ("a", 2)])).parts.isEmpty)
    #expect(ModelSpend(modelReport([("", 1)])).parts.first?.title == "Unknown model")
    var other = modelReport([("a", 1)])
    other.rows[0].keys.append("b")
    #expect(ModelSpend(other).total == nil)
}

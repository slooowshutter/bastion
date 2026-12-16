import Testing
@testable import BastionKit

@Test func a4605_onlyTheRequestedTurnGroupingIsAccepted() {
    let workspace = BastionID.make()
    let host = BastionID.make()
    let row = BNUsageRow.with {
        $0.chatID = BastionID.make()
        $0.turnID = "auto-" + BastionID.make()
        $0.keys = [workspace, $0.chatID + "/" + $0.turnID]
        $0.tsMs = 80
        $0.turns = 1
        $0.durationMs = 25
    }
    func read(_ response: BNUsageReport) -> WorkspaceTurnReport? {
        WorkspaceTurnReport(response, hostID: host, workspaceID: workspace, fromMs: 1, toMs: 100)
    }
    for rows in [[], [row]] {
        let valid = BNUsageReport.with { $0.rows = rows }
        #expect(read(valid) != nil)
        var prices = valid
        prices.priceCoverage = [.init()]
        #expect(read(prices) == nil)
        var days = valid
        days.dayCoverage = [.init()]
        #expect(read(days) == nil)
        var models = valid
        models.workspaceModels = [.init()]
        #expect(read(models) == nil)
    }
}

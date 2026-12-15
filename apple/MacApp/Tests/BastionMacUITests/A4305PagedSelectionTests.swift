import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

private func a4305Loaded(_ count: Int) -> BNDataResult {
    BNDataResult.with {
        $0.columns = [.with { $0.name = "rank" }]
        $0.rows = (0..<count).map { index in
            .with { $0.cells = [.with { $0.text = "row \(index)" }] }
        }
    }
}

@Test func a4305_lastPageAndMixedSelectionsIncludeOnlyTheChosenRows() throws {
    let last = Limits.dataPageRows
    var loaded = a4305Loaded(last + 1)
    loaded.more = true
    let final = try DataAgentFile(result: loaded, selected: [last])
    #expect(final.text == "| rank |\n| --- |\n| row \(last) |")
    #expect(final.disclosure == "1 of \(last + 1) displayed rows. More rows excluded.")

    loaded.rows[last].cells[0].cut = true
    let mixed = try DataAgentFile(result: loaded, selected: [last, 0])
    #expect(mixed.text == "| rank |\n| --- |\n| row 0 |\n| row \(last)… |")
    #expect(mixed.disclosure == "2 of \(last + 1) displayed rows. More rows excluded. Long values shortened.")
}

@Test func a4305_tableSelectionKeepsThePageCapAndRejectsChangedResults() throws {
    let limit = Limits.dataPageRows
    var loaded = a4305Loaded(limit + 1)
    let page = try DataAgentFile(result: loaded, selected: IndexSet(integersIn: 1...limit))
    #expect(page.text.split(separator: "\n").count == limit + 2)
    #expect(page.disclosure == "\(limit) of \(limit + 1) displayed rows.")
    #expect(throws: DataAgentError.invalid) {
        try DataAgentFile(result: loaded, selected: IndexSet(integersIn: loaded.rows.indices))
    }
    #expect(throws: DataAgentError.rows) { try DataAgentFile(result: loaded, selected: []) }
    #expect(throws: DataAgentError.rows) { try DataAgentFile(result: loaded, selected: [0, loaded.rows.count]) }
    loaded.error.message = "Query failed"
    #expect(throws: DataAgentError.invalid) { try DataAgentFile(result: loaded, selected: [limit]) }
}

@Test func a4305_unselectedQueryKeepsItsOwnResultBound() throws {
    var query = a4305Loaded(Limits.dataQueryRowsMax)
    let file = try DataAgentFile(result: query, selected: nil)
    #expect(file.text.split(separator: "\n").count == Limits.dataQueryRowsMax + 2)
    #expect(file.disclosure == "Displayed result only.")
    query.rows.append(BNDataRow.with { $0.cells = [.with { $0.text = "extra" }] })
    #expect(throws: DataAgentError.invalid) { try DataAgentFile(result: query, selected: nil) }
}

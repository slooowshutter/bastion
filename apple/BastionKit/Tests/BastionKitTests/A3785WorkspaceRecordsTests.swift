import Foundation
import Testing
@testable import BastionKit

private struct FeedRecords {
    let workspace = BastionID.make()
    let host = BastionID.make()

    func row(_ chat: String, _ end: UInt64) -> BNUsageRow {
        var row = BNUsageRow()
        row.chatID = chat
        row.turnID = "same"
        row.keys = [workspace, chat + "/" + row.turnID]
        row.turns = 1
        row.tsMs = end
        return row
    }

    func read(_ rows: [BNUsageRow], cut: Bool = false) -> WorkspaceTurnReport? {
        var value = BNUsageReport()
        value.rows = rows
        value.cut = cut
        return WorkspaceTurnReport(value, hostID: host, workspaceID: workspace, fromMs: 1, toMs: 10_000)
    }
}

@Test func a3785_sameTurnNameInTwoChatsKeepsBothTimesAndUnknownAmounts() throws {
    let f = FeedRecords()
    let first = f.row(BastionID.make(), 100)
    var billed = f.row(BastionID.make(), 900)
    billed.costReportedUsd = 0.125
    billed.durationMs = 121
    billed.output.reported = 1
    billed.output.value = 52
    var zero = f.row(BastionID.make(), 900)
    zero.output.reported = 1
    let response = try #require(f.read([first, billed, zero]))
    let rows = response.records
    #expect(rows.map(\.id) == [1, 2, 0])
    #expect(rows.map(\.chatID) == [billed.chatID, zero.chatID, first.chatID])
    #expect(rows.map(\.endMs) == [900, 900, 100])
    #expect(rows.map(\.tokens) == [52, 0, nil])
    #expect(rows[0].partialTokens)
    #expect(rows.map(\.durationMs) == [121, nil, nil])
    #expect(rows.map(\.costUSD) == [0.125, nil, nil])
    #expect(response.total.tokens == 52 && response.total.durationMs == 121)
    #expect(response.total.costPartial && response.total.durationPartial && response.total.tokensPartial)
}

@Test func a3785_duplicateRowsCannotInflateReportedTurnHistory() {
    let f = FeedRecords()
    let row = f.row(BastionID.make(), 100)
    #expect(f.read([row, row]) == nil)
    #expect(f.read([row], cut: true) == nil)
    var malformed = row
    malformed.costReportedUsd = -.infinity
    #expect(f.read([malformed]) == nil)
    #expect(f.read([])?.records.isEmpty == true)
}

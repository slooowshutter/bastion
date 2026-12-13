import Foundation
import Testing
@testable import BastionKit

private func row05(_ name: String, _ cost: Double, input: UInt64 = 0, output: UInt64 = 0) -> UsageRowValue {
    var value = UsageRowValue(keys: [name])
    value.inputNew = input
    value.cacheRead = 0
    value.cacheWrite = 0
    value.output = output
    value.reasoning = 0
    value.costUsd = cost
    return value
}

@Test func a3605_realBucketsAreReportedOnlyOnce() throws {
    let report = BNUsageReport.with {
        $0.rows = [.with {
            $0.keys = ["alpha"]
            $0.costReportedUsd = 5
            $0.turns = 2
            $0.inputNew = .with { $0.value = 8; $0.reported = 2 }
            $0.cacheRead = .with { $0.value = 2; $0.reported = 2 }
            $0.cacheWrite = .with { $0.value = 5; $0.reported = 2 }
            $0.output = .with { $0.value = 4; $0.reported = 2 }
            $0.reasoning = .with { $0.value = 1; $0.reported = 1 }
            $0.durationMs = 321
        }]
    }
    let chart = try #require(WorkspaceBreakdown(report))
    #expect(chart.totalCost == 5 && chart.topID == "alpha")
    #expect(chart.totalTokens == 20 && chart.input == 15 && chart.output == 5)
    #expect(!chart.costPartial && chart.tokensPartial)
    let row = try #require(chart.rows(by: .tokens).first)
    #expect(row.inputShare == 0.75 && row.durationMs == 321)
    #expect(row.offset == 0 && row.width == 1)
    var absent = report
    absent.rows[0].reasoning.reported = 0
    absent.rows[0].output.reported = 0
    let values = try #require(WorkspaceBreakdown(absent))
    #expect(values.totalTokens == 15 && values.output == nil)
    #expect(values.rows(by: .tokens).first?.inputShare == nil)
}

@Test func a3605_eachBarStartsWhereTheLastReportedAmountEnds() throws {
    let rows = [row05("z", 3, input: 1, output: 1), row05("b", 0.5, output: 5), row05("a", 0.5, input: 1)]
    let chart = try #require(WorkspaceBreakdown(rows: rows, cut: false, partial: false))
    #expect(chart.topID == "z" && chart.totalCost == 4 && chart.totalTokens == 8)
    #expect(!chart.tokensPartial && !chart.costPartial)
    let dollars = chart.rows(by: .cost)
    #expect(dollars.map(\.id) == ["z", "a", "b"])
    #expect(dollars.map(\.offset) == [0, 0.75, 0.875])
    #expect(dollars.map(\.width) == [0.75, 0.125, 0.125])
    let tokens = chart.rows(by: .tokens)
    #expect(tokens.map(\.id) == ["b", "z", "a"])
    #expect(tokens.map(\.offset) == [0, 0.625, 0.875])
    #expect(tokens.map(\.inputShare) == [0, 0.5, 1])
    #expect(tokens.map(\.width) == [0.625, 0.25, 0.125])
}

@Test func a3605_missingAmountsCutsAndTiesNeverGiveAWinner() throws {
    let empty = try #require(WorkspaceBreakdown(BNUsageReport()))
    #expect(empty.topID == nil && empty.rows(by: .tokens).isEmpty)
    var unknown = UsageRowValue(keys: ["unknown"])
    unknown.durationMs = 12
    let partial = try #require(WorkspaceBreakdown(rows: [unknown, row05("zero", 1)], cut: false, partial: false))
    #expect(partial.costPartial && partial.tokensPartial && partial.topID == nil)
    #expect(partial.totalCost == 1 && partial.totalTokens == 0)
    #expect(partial.rows(by: .tokens).map(\.tokens) == [0, nil])
    #expect(partial.rows(by: .tokens).map(\.width) == [0, 0])
    #expect(partial.rows(by: .cost).map(\.cost) == [1, nil])
    #expect(partial.rows(by: .cost).map(\.durationMs) == [0, 12])
    let cut = try #require(WorkspaceBreakdown(rows: [row05("x", 1)], cut: true, partial: false))
    #expect(cut.costPartial && cut.tokensPartial && cut.cut && cut.topID == nil)
    let tie = try #require(WorkspaceBreakdown(rows: [row05("x", 1), row05("y", 1)], cut: false, partial: false))
    #expect(tie.topID == nil && !tie.costPartial)
}

@Test func a3605_duplicatesAndOverflowCannotProduceFractionsOrWrappedSums() {
    let large = row05("large", 1, input: .max, output: 1)
    #expect(large.tokens == nil)
    #expect(UsageRowValue.sum([nil, 0]) == 0 && UsageRowValue.sum([nil]) == nil)
    for rows in [
        [large], [row05("A", 1, input: .max), row05("B", 2, output: 1)],
        [row05("B", 1), row05("B", 2)], [row05("", 1)], [row05("A\nB", 1)],
        [row05("A", -1)], [row05("A", .nan)], [row05("A", .infinity)],
        [row05("a", .greatestFiniteMagnitude), row05("b", .greatestFiniteMagnitude)],
        [UsageRowValue(keys: [])], [UsageRowValue(keys: ["one", "two"])]
    ] {
        #expect(WorkspaceBreakdown(rows: rows, cut: false, partial: false) == nil)
    }
}

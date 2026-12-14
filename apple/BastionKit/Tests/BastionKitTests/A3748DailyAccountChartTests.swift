import Foundation
import SwiftUI
import Testing
@testable import BastionKit

private typealias Spend48 = DailyAccountSpend
private typealias Chart48 = DailyAccountChartState

private func report48(_ price: Double = 4) -> Spend48 {
    let days = [
        Spend48.Day(key: "2026-03-03", totalUSD: price, parts: [
            .init(account: "Atlas", usd: price / 4), .init(account: "Beacon", usd: price * 0.75),
            .init(account: "No amount", usd: 0)
        ]),
        Spend48.Day(key: "2026-03-04", totalUSD: 0, parts: [.init(account: "No amount", usd: 0)]),
        Spend48.Day(key: "2026-03-09", totalUSD: price / 2, parts: [.init(account: "Beacon", usd: price / 2)])
    ]
    return Spend48(days: days, totalUSD: price + price / 2, offsetMinutes: -210, accounts: ["Atlas", "Beacon", "No amount"])
}

@Test func a3748_reportsOnlyPositiveAmountsAndPreservesSparseDayKeysAndOffset() throws {
    let state = Chart48(report48())
    #expect(state.accounts == ["Atlas", "Beacon"])
    #expect(state.totals == ["Atlas": 1, "Beacon": 5])
    #expect(state.days.map(\.key) == ["2026-03-03", "2026-03-09"])
    #expect(state.offset == "UTC-03:30")
    let first = try #require(state.days.first)
    let detail = Chart48.detail(first)
    #expect(detail.contains("2026-03-03") && detail.contains("$4.00 reported"))
    #expect(detail.contains("Atlas, $1.00") && detail.contains("Beacon, $3.00"))
    #expect(!detail.contains("No amount"))
    let segments = state.slices(first)
    #expect(segments.map(\.lower) == [0, 0.25] && segments.map(\.upper) == [0.25, 1])
    let last = try #require(state.day)
    #expect(state.slices(last).first?.upper == 0.5)
}

@Test func a3748_tapsKeyboardDayBoundariesAndAccountTogglesUseTheSameReport() throws {
    var state = Chart48(report48())
    #expect(state.day?.key == "2026-03-09")
    state.inspect(0, width: 0)
    state.inspect(.nan, width: 120)
    state.move(1)
    #expect(state.index == 1)
    state.inspect(25, width: 120)
    #expect(state.day?.key == "2026-03-03")
    state.move(-1)
    #expect(state.index == 0)
    state.toggle("Atlas")
    state.move(1)
    #expect(state.index == 1 && state.account == "Atlas")
    let selected = try #require(state.day)
    #expect(!Chart48.detail(selected).contains("Atlas"))
    state.toggle("No amount")
    #expect(state.account == "Atlas")
    state.toggle("Atlas")
    #expect(state.account == nil)
    state.inspect(120, width: 120)
    #expect(state.index == 1)
    state.move(-1)
    state.toggle("Beacon")
    let replacement = Chart48(report48(10))
    #expect(replacement.account == nil && replacement.index == 1 && replacement.report != state.report)
    #expect(Chart48.color(state.accounts[1]) == Chart48.color(replacement.accounts[1]))
}

@Test func a3748_handlesEmptyAndSubCentAmountsWithoutAssigningFreeWork() throws {
    let empty = Spend48(days: [], totalUSD: 0, offsetMinutes: 345, accounts: [])
    #expect(Chart48(empty).offset == "UTC+05:45")
    for report in [empty, report48(0)] {
        var state = Chart48(report)
        state.inspect(0, width: 150)
        state.move(-1)
        #expect(state.day == nil && state.accounts.isEmpty && state.peak == 0)
    }
    for value in [Double.leastNormalMagnitude, 0.0001, Double.greatestFiniteMagnitude / 2] {
        let state = Chart48(report48(value))
        let first = try #require(state.days.first)
        let slices = state.slices(first)
        #expect(slices.count == 2 && slices.first?.upper == 0.25 && slices.last?.upper == 1)
        #expect(slices.allSatisfy { $0.upper.isFinite && $0.lower.isFinite })
        if value < 0.01 { #expect(Chart48.detail(first).contains("<$0.01")) }
    }
}

@MainActor @Test func a3748_rendersSparseStacksLargeAndSmallAmountsAndAnEmptyReportAtNarrowWidths() throws {
    for price in [0, 0.000001, 824_000, 4] {
        let report = report48(Double(price))
        let width: CGFloat = price == 4 ? 680 : 208
        let image = ImageRenderer(content: DailyAccountChart(report: report)
            .frame(width: width)
            .environment(\.colorScheme, price == 4 ? .light : .dark))
        let pixels = try #require(image.cgImage)
        #expect(pixels.width == Int(width) && pixels.height > 0)
        if price > 0 { #expect(pixels.height > 150) }
    }
}

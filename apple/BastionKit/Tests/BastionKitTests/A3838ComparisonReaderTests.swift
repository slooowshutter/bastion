import Foundation
import Testing
@testable import BastionKit

private func delta38(at stamp: UInt64 = 20) throws -> ModelSpendChange {
    let current = BNUsageReport.with {
        $0.rows = [.with { $0.keys = ["sample"]; $0.costReportedUsd = 5; $0.turns = 2 }]
    }
    var previous = current
    previous.rows[0].costReportedUsd = 4
    let range = (stamp - 10)..<stamp
    let request = try #require(ModelSpendChange.Request(shown: ModelSpend(current), interval: range, period: .rolling, zone: .gmt))
    return try #require(ModelSpendChange(request: request, verifiedCurrent: current, verifiedPrior: previous))
}

@MainActor @Test func a3838_labelsKeepTheSignAndDescribeTheExactPriorWindow() {
    let locale = Locale(identifier: "en_US")
    #expect(SpendComparisonReader.label(0.082, locale: locale) == "+8.2%")
    #expect(SpendComparisonReader.label(-0.034, locale: locale) == "-3.4%")
    #expect(SpendComparisonReader.label(0, locale: locale) == "No change")
    #expect(SpendComparisonReader.label(-0.00001, locale: locale) == "Slight decrease")
    #expect(SpendComparisonReader.label(0.00001, locale: locale) == "Slight increase")
    #expect(SpendComparisonReader.period(.previousDay) == "yesterday at this time")
    #expect(SpendComparisonReader.period(.previousWeek) == "last week at this time")
    #expect(SpendComparisonReader.period(.rolling) == "the previous 7 days")
}

@MainActor @Test func a3838_cancellationAndRetryNeverShowAnotherPeriod() async throws {
    let value = try delta38()
    let other = try delta38(at: 30)
    let reader = SpendComparisonReader()
    var reads = 0
    #expect(reader.task == nil)
    reader.start(value.request) { _ in reads += 1; return other }
    reader.start(value.request) { _ in reads += 1; return value }
    await reader.task?.value
    #expect(reads == 1)
    guard case .unavailable = reader.phase(value.request) else {
        Issue.record("Another period was accepted")
        return
    }
    reader.start(value.request) { _ in throw CancellationError() }
    await reader.task?.value
    guard case .unavailable = reader.phase(value.request) else {
        Issue.record("An unavailable read appeared to succeed")
        return
    }
    reader.start(value.request) { _ in reads += 1; return other }
    let old = try #require(reader.task)
    reader.close()
    reader.start(value.request) { _ in reads += 1; return value }
    await reader.task?.value
    await old.value
    #expect(reads == 2)
    guard case .ready(let amount) = reader.phase(value.request),
          case .idle = reader.phase(other.request) else {
        Issue.record("A cancelled read replaced the current one")
        return
    }
    #expect(amount.fraction == 0.25)
    reader.close()
    guard case .idle = reader.phase(value.request) else {
        Issue.record("Previous comparison still shown")
        return
    }
}

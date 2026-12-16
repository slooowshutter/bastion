import Foundation
import Testing
@testable import BastionKit

private func withDay4352(_ report: BNUsageReport) throws -> BNUsageReport {
    let day = BNUsageDayCoverage.with {
        $0.day = "2026-11-12"
        $0.rows = 1
        $0.reported = 1
        $0.timedTurns = 1
    }
    let payload = try day.serializedData()
    // Append the wire tag for length-delimited field 5 independently of the report encoder.
    let length = try #require(UInt8(exactly: payload.count))
    return try BNUsageReport(serializedBytes: report.serializedData() + Data([0x2a, length]) + payload)
}

@Test func a4352_fieldFiveBelongsToDailyGraphsAndNeverToolCounts() throws {
    var report = BNUsageReport()
    report.rows = [.with {
        $0.keys = ["2026-11-12"]
        $0.turns = 1
        $0.inputNew.reported = 1
        $0.inputNew.value = 42
    }]
    let daily = try withDay4352(report)
    #expect(daily.unknownFields.data.isEmpty)
    #expect(daily.dayCoverage.map(\.day) == ["2026-11-12"])
    let bars = UsageBoard.bars(rows: daily.rows.map(UsageRowValue.init), split: .bucket, names: [:])
    #expect(bars.map(\.value) == [42])
    #expect(bars.map(\.x) == ["2026-11-12"])

    report.rows = [.with { $0.keys = ["builtin"]; $0.calls = 4 }]
    #expect(SpendFooter.callCount(report) == 4)
    let invalid = try withDay4352(report)
    #expect(SpendFooter.callCount(invalid) == nil)
}

@Test func a4352_dayMetadataCannotValidateLegacyOrCoveredPrices() throws {
    let workspace = BastionID.make()
    var report = BNUsageReport()
    report.rows = [.with {
        $0.keys = [workspace]
        $0.turns = 1
        $0.costReportedUsd = 2
        $0.inputNew.reported = 1
        $0.inputNew.value = 7
    }]
    #expect(ModelSpend(report).total == 2)
    let legacy = try withDay4352(report)
    #expect(ModelSpend(legacy).total == nil && WorkspaceSpend(legacy).total == nil)

    report.priceCoverage = [.with { $0.key = workspace; $0.rows = 1; $0.reported = 1 }]
    report.workspaceModels = [.with { $0.workspaceID = workspace; $0.model = "model"; $0.turns = 1 }]
    #expect(UsageRowValue.pricedRows(in: report).first?.workspaceModelSummary != nil)
    #expect(WorkspaceSpend(report).total == 2)
    let mixed = try withDay4352(report)
    #expect(UsageRowValue.validatedPriceCoverage(in: mixed) == nil)
    let row = try #require(UsageRowValue.pricedRows(in: mixed).first)
    #expect(row.reportedCost == nil && row.workspaceModelSummary == nil)
    #expect(row.tokens == 7)
}

@Test func a4352_exactBranchRejectsDailyCoverageBeforeSplittingRows() throws {
    let workspace = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.state = .ready
        $0.createdMs = 1
    }
    let chat = BNChat.with {
        $0.chatID = BastionID.make()
        $0.workspaceID = workspace.workspaceID
        $0.createdMs = 2
    }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let request = try #require(AgentBranchReport.Request(root: chat, chats: [chat], workspace: workspace,
                                                        now: Date(timeIntervalSince1970: 100_000), calendar: calendar))
    let host = BastionID.make()
    var report = BNUsageReport()
    report.rows = [.with {
        $0.chatID = chat.chatID
        $0.turnID = "turn"
        $0.keys = [workspace.workspaceID, chat.chatID + "/turn", "completed", "reported", "reported"]
        $0.turns = 1
        $0.tsMs = 99_999_999
    }]
    let valid = try #require(AgentBranchReport(report, request: request, hostID: host))
    #expect(valid.summary(for: chat.chatID, includingChildren: true)?.contains("1 reported turn today") == true)
    let invalid = try withDay4352(report)
    #expect(AgentBranchReport(invalid, request: request, hostID: host) == nil)
}

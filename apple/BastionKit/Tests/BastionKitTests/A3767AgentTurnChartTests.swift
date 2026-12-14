import Foundation
import SwiftUI
import Testing
@testable import BastionKit

private typealias Chart67 = AgentTurnChartState

private struct Turns67 {
    let chat = BNChat.with {
        $0.chatID = BastionID.make()
        $0.workspaceID = BastionID.make()
        $0.createdMs = 1_000
    }

    func row(_ id: String, _ end: UInt64, _ time: UInt64?, _ cost: Double?, _ status: String = "completed") -> BNUsageRow {
        .with {
            $0.chatID = chat.chatID
            $0.turnID = id
            $0.keys = [chat.workspaceID, chat.chatID + "/" + id, status, cost == nil ? "missing" : "reported",
                       time == nil ? "missing" : "reported"]
            $0.turns = 1
            $0.tsMs = end
            $0.durationMs = time ?? 0
            $0.costReportedUsd = cost ?? 0
        }
    }

    func report(_ rows: [BNUsageRow]) throws -> AgentTurnReport {
        let request = try #require(AgentTurnReport.Request(chat: chat, fromMs: 1, toMs: 11_000))
        let report = BNUsageReport.with { $0.rows = rows }
        return try #require(AgentTurnReport(report, request: request, hostID: BastionID.make()))
    }
}

@Test func a3767_projectsTrueClippedWidthsAndMarkersWithoutChangingMeasuredTimes() throws {
    let f = Turns67()
    let report = try f.report([f.row("zero", 8_500, 0, 0), f.row("early", 2_000, 1_500, 0.125),
                               f.row("missing", 10_000, nil, nil), f.row("run", 8_000, 5_000, 0.05)])
    let state = Chart67(report)
    #expect(state.marks.map(\.start) == [0, 0.2, 0.75, 0.9])
    #expect(state.marks.map(\.end) == [0.1, 0.7, 0.75, 0.9])
    #expect(state.marks.first?.turn.durationMs == 1_500)
    #expect(report.costUSD == nil && report.durationMs == nil)
    #expect(Chart67.cost(report.costUSD) == "Cost unavailable")
    #expect(Chart67.duration(report.durationMs) == "Duration unavailable")
    let zero = try f.report([f.row("zero", 8_500, 0, 0)])
    #expect(Chart67.cost(zero.costUSD) == "$0.00 USD" && Chart67.duration(zero.durationMs) == "0 ms")
}

@Test func a3767_precisionSelectionCanReachOverlappingAndCoincidentTurnsAndResetsForAnotherReport() throws {
    let f = Turns67()
    let report = try f.report([f.row("long", 9_000, 8_000, 1, "failed"),
                               f.row("first", 3_000, 250, 1, "interrupted"),
                               f.row("second", 3_000, 0, 1, "max_turns"),
                               f.row("last", 10_000, nil, 1, "unknown")])
    var state = Chart67(report)
    #expect(state.selected?.outcome == .unknown)
    state.inspect(18, width: 100)
    #expect(state.selected?.outcome == .interrupted)
    state.move(-1)
    #expect(state.selected?.outcome == .maxTurns)
    state.move(-1)
    state.inspect(.nan, width: 100)
    state.inspect(40, width: 0)
    #expect(state.index == 0)
    state.move(1)
    state.move(1)
    #expect(state.selected?.outcome == .failed)
    state.inspect(500, width: 100)
    state.move(.max)
    #expect(state.index == 3)
    let replacement = Chart67(try f.report([f.row("only", 2_000, 1, 0)]))
    #expect(replacement.index == 0 && replacement.selected?.outcome == .completed)
    var empty = Chart67(try f.report([]))
    empty.move(1)
    empty.inspect(1, width: 2)
    #expect(empty.selected == nil && empty.marks.isEmpty)
}

@Test func a3767_exactFormattingIncludesSubCentsMillisLocalTimeAndDistinctOutcomes() throws {
    #expect(Chart67.cost(0.000123) == "$0.000123 USD")
    #expect(Chart67.cost(0.125) == "$0.125 USD")
    #expect(Chart67.cost(.greatestFiniteMagnitude).contains("e+308"))
    #expect(Chart67.duration(567) == "567 ms")
    #expect(Chart67.duration(60_567).contains("60567 ms"))
    let zone = try #require(TimeZone(secondsFromGMT: 19_800))
    #expect(Chart67.stamp(2_567, zone: zone) == "05:30:02.567")
    #expect(Chart67.outcome(.maxTurns) == "Turn limit reached")
    #expect(Chart67.outcome(.interrupted) != Chart67.outcome(.failed))
    #expect(Chart67.outcome(.unknown) == "Outcome unknown")
}

@MainActor @Test func a3767_renderNarrowLargeTextDarkWideLightAndEmptyReports() throws {
    let f = Turns67()
    let report = try f.report([f.row("some", 8_000, 8_000, nil), f.row("last", 10_000, 0, .greatestFiniteMagnitude)])
    let empty = try f.report([])
    for width: CGFloat in [208, 740] {
        let content = VStack {
            AgentTurnChart(report: report)
            AgentTurnChart(report: empty)
        }
        .frame(width: width)
        .environment(\.colorScheme, width == 208 ? .dark : .light)
        .environment(\.dynamicTypeSize, width == 208 ? .accessibility2 : .medium)
        let image = try #require(ImageRenderer(content: content).cgImage)
        #expect(image.width == Int(width) && image.height > 100)
    }
}

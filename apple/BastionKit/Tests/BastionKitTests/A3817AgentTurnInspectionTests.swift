import Foundation
import Testing
@testable import BastionKit

private func inspection17() throws -> AgentTurnCalls {
    let chat = BNChat.with {
        $0.workspaceID = BastionID.make()
        $0.chatID = BastionID.make()
        $0.createdMs = 1
    }
    let scope = try #require(AgentTurnReport.Request(chat: chat, fromMs: 1, toMs: 101))
    let source = BNUsageRow.with {
        $0.chatID = chat.chatID
        $0.turnID = "private-turn"
        $0.tsMs = 100
        $0.turns = 1
        $0.keys = [chat.workspaceID, chat.chatID + "/" + $0.turnID, "completed", "missing", "missing"]
    }
    let report = try #require(AgentTurnReport(.with { $0.rows = [source] }, request: scope, hostID: BastionID.make()))
    let request = try #require(AgentTurnCalls.Request(turn: report.turns[0], in: report))
    let rows = ["Read", "Write"].enumerated().map { n, name in
        BNUsageRow.with {
            $0.chatID = chat.chatID
            $0.turnID = source.turnID
            $0.tsMs = 80
            $0.calls = 1
            $0.keys = [chat.workspaceID, chat.chatID, source.turnID, "private-item-\(n)", name,
                       n == 0 ? "completed" : "declined", n == 0 ? "allow_once" : "deny", n == 0 ? "reported" : "missing"]
        }
    }
    return try #require(AgentTurnCalls(.with { $0.rows = rows }, request: request))
}

@MainActor @Test func a3817_simultaneousCallsRemainIndividuallyReadableWithoutExtraRequests() async throws {
    let result = try inspection17()
    let inspection = AgentTurnInspection()
    var count = 0
    inspection.open(result.request) { _ in count += 1; return result }
    inspection.open(result.request) { _ in count += 1; return result }
    await inspection.task?.value
    guard case .ready(let calls) = inspection.phase(for: result.request) else {
        Issue.record("Missing call history")
        return
    }
    #expect(calls.count == 2 && count == 1)
    inspection.move(-1)
    #expect(inspection.index == 0)
    let first = AgentTurnInspection.detail(calls[inspection.index], in: .gmt)
    #expect(first.contains("Read · Completed · Allowed once"))
    #expect(first.contains("00:00:00.080 · 0 ms"))
    inspection.move(1)
    inspection.move(Int.max)
    #expect(inspection.index == 1)
    let second = AgentTurnInspection.detail(calls[inspection.index], in: .gmt)
    #expect(second.contains("Write · Declined · Denied"))
    #expect(second.contains("Duration unavailable"))
    #expect(!first.contains("private") && !second.contains("private"))
    inspection.close()
    #expect(inspection.index == 0 && count == 1)
    guard case .closed = inspection.phase(for: result.request) else {
        Issue.record("Closed history remained visible")
        return
    }
}

@MainActor @Test func a3817_closeAndMismatchedReplyCannotRestoreAReportOrExposeErrors() async throws {
    let first = try inspection17()
    let other = try inspection17()
    let inspection = AgentTurnInspection()
    inspection.open(first.request) { _ in
        Issue.record("Closed before dispatch")
        return first
    }
    let stale = inspection.task
    inspection.close()
    inspection.open(first.request) { _ in other }
    await stale?.value
    await inspection.task?.value
    guard case .unavailable = inspection.phase(for: first.request),
          case .closed = inspection.phase(for: other.request) else {
        Issue.record("Stale history unexpectedly available")
        return
    }
    inspection.close()
    inspection.open(first.request) { _ in
        throw CommandError(code: .invalidArgument, message: "private refusal")
    }
    await inspection.task?.value
    guard case .unavailable(let reason) = inspection.phase(for: first.request) else {
        Issue.record("Refusal not visible")
        return
    }
    #expect(reason.contains("Update") && !reason.contains("private"))
}

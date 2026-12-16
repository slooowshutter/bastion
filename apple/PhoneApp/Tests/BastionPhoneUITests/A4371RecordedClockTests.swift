import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class A4371Visit {
    let record = "caf\u{e9}"
    var clock = PhoneModel.HostClock(recordID: "caf\u{e9}", offset: 25)
    var replacement: PhoneModel.HostClock?
    var hostNow = Date(timeIntervalSince1970: 100)
    var reads = 0

    func source(start: UInt64 = 110_000, end: UInt64? = 125_000) throws -> PhoneAgentTurnsSource {
        let chat = BNChat.with {
            $0.chatID = BastionID.make()
            $0.workspaceID = BastionID.make()
            $0.createdMs = 3
            $0.lastSeq = 5
            $0.state = .idle
        }
        let request = try #require(RecentTurnHistory.target(chat))
        var page = BNRecentTurns()
        page.target = request
        page.firstSeq = 1
        if let end {
            page.turns = [.with {
                $0.startedSeq = 1
                $0.startedMs = start
                $0.outcome.seq = 3
                $0.outcome.completedMs = end
                $0.outcome.status = .completed
            }]
        }
        let response = try #require(RecentTurnHistory(page, target: request))
        let link = PhoneToolActivity.Identity(recordID: record, hostID: "mac", connection: ObjectIdentifier(self), generation: 1)
        let session = PhoneAgentDetails.Session(id: chat.chatID, created: chat.createdMs, native: "", parent: "", agent: "", kind: 1)
        let target = PhoneAgentDetails.Target(
            id: .init(recordID: record, projectID: "project", workspaceID: chat.workspaceID, chatID: chat.chatID),
            pairing: link.hostID, connection: link.connection, epoch: 1, generation: 1, organization: "",
            projectCreated: 1, workspaceCreated: 2, branch: "", chat: session, parent: nil, start: nil)
        return PhoneAgentTurnsSource(
            agent: .init(target: target, model: [], lineage: [session]),
            machine: .init(source: link, commandGeneration: 1, device: "phone", epoch: 1),
            current: { (chat, self.hostNow) }, query: { _ in throw CancellationError() },
            recentQuery: { _ in throw CancellationError() },
            turnQuery: { _ in await self.answer(response) }, turnClock: { self.clock })
    }

    private func answer(_ page: RecentTurnHistory) -> RecentTurnHistory {
        reads += 1
        hostNow = Date(timeIntervalSince1970: 125)
        if let replacement { clock = replacement }
        return page
    }
}

@MainActor @Test func a4371_finishedAtReplyIsValidButFutureAndPreEpochArePrivateFailures() async throws {
    for offset: TimeInterval in [25, -25] {
        let visit = A4371Visit()
        visit.clock = .init(recordID: visit.record, offset: offset)
        let reader = try visit.source()
        let target = try #require(reader.recentTarget())
        let result = await reader.recentTurns(target, clock: visit.clock) { true }
        let report = try #require(result).get()
        #expect(report.turns.last?.outcome.completedMs == 125_000)
        #expect(visit.reads == 1)

        let empty = try visit.source(end: nil)
        let emptyTarget = try #require(empty.recentTarget())
        let emptyResult = await empty.recentTurns(emptyTarget, clock: visit.clock) { true }
        let emptyReport = try #require(emptyResult).get()
        #expect(emptyReport.turns.isEmpty)
    }

    let invalid: [(TimeInterval, UInt64, UInt64)] = [
        (-25, 110_000, 125_001), (25, 24_999, 125_000), (25, 25_000, 125_000), (.infinity, 110_000, 125_000)
    ]
    for (offset, start, end) in invalid {
        let visit = A4371Visit()
        visit.clock = .init(recordID: visit.record, offset: offset)
        let reader = try visit.source(start: start, end: end)
        let target = try #require(reader.recentTarget())
        let result = await reader.recentTurns(target, clock: visit.clock) { true }
        guard case .failure(let problem) = result else { Issue.record("Expected an unavailable history"); continue }
        #expect(problem.message == "This Mac couldn’t provide the recorded turns.")
    }
}

@MainActor @Test func a4371_replacedClockOrDifferentRecordSpellingCannotReturnAPage() async throws {
    let visit = A4371Visit()
    let reader = try visit.source()
    let target = try #require(reader.recentTarget())
    let other = PhoneModel.HostClock(recordID: "cafe\u{301}", offset: visit.clock.offset)
    #expect(await reader.recentTurns(target, clock: other) { true } == nil)
    #expect(visit.reads == 0)
    let original = visit.clock
    for replacement in [other, PhoneModel.HostClock(recordID: visit.record, offset: -25)] {
        visit.clock = original
        visit.replacement = replacement
        #expect(await reader.recentTurns(target, clock: original) { true } == nil)
    }
    #expect(visit.reads == 2)
}

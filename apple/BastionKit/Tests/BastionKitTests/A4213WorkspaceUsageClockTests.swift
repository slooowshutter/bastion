import SwiftUI
import Testing
@testable import BastionKit

private let now13 = Date(timeIntervalSince1970: 160)

private func running13() -> BNChat {
    .with {
        $0.chatID = BastionID.make()
        $0.workspaceID = BastionID.make()
        $0.createdMs = 10_000
        $0.turnStartedMs = 60_000
        $0.activeMs = 90_000
        $0.lastSeq = 9
        $0.state = .running
    }
}

private func row13(_ chat: BNChat, now: Date? = now13, live: Bool = true) throws -> WorkspaceUsageTask {
    let rows = WorkspaceUsageTask.rows(workspaceID: chat.workspaceID, interval: 20_000..<120_000,
                                       chats: [chat], running: live ? [chat.chatID] : [], hostNow: now)
    return try #require(rows.first)
}

@Test func a4213_monotonicTimeAdvancesOnlyTheVisibleLabel() throws {
    let row = try row13(running13())
    #expect(row.advances(visible: true, phase: .active))
    #expect(!row.advances(visible: false, phase: .active))
    #expect(!row.advances(visible: true, phase: .background))
    #expect(row.elapsed(after: .milliseconds(999)) == "1m 40s")
    #expect(row.elapsed(after: .seconds(20)) == "2m 0s")
    #expect(row.elapsed(after: .seconds(3_500)) == "1h 0m")
    #expect(row.elapsed(after: .milliseconds(-1)) == nil)
    #expect(row.elapsed(after: .seconds(Int64.max)) == nil)
    #expect(row.elapsed == "1m 40s")
    #expect(row.resultSequence == nil)
}

@Test func a4213_disconnectedAndBlockedRowsHaveNoClock() throws {
    let chat = running13()
    let changes: [(inout BNChat) -> Void] = [
        { $0.clearTurnStartedMs() }, { $0.retry = .init() }, { $0.pendingApprovals = 1 },
        { $0.state = .requiresAction }, { $0.state = .limitWait }, { $0.state = .compacting },
        { $0.state = .exited }, { $0.state = .idle }, { $0.turnStartedMs = .max }
    ]
    let disconnected = try row13(chat, now: nil)
    #expect(disconnected.running && disconnected.elapsed == nil)
    var rows = [disconnected, try row13(chat, live: false), try row13(chat, now: .distantFuture)]
    for change in changes {
        var changed = chat
        change(&changed)
        rows.append(try row13(changed))
    }
    for row in rows {
        #expect(!row.advances(visible: true, phase: .active))
        #expect(row.elapsed(after: .seconds(1)) == nil)
    }
}

@Test func a4213_aFreshTurnOrReplacedChatUsesItsOwnObservation() throws {
    var chat = running13()
    let original = try row13(chat)
    chat.turnStartedMs = 150_000
    chat.activeMs = 151_000
    chat.lastSeq += 1
    let next = try row13(chat)
    #expect(next.request == original.request)
    #expect(next.elapsed(after: .seconds(1)) == "11s")
    chat.createdMs = 99_000
    chat.clearTurnStartedMs()
    let replacement = try row13(chat)
    #expect(replacement.request != next.request && replacement.elapsed == nil)
    chat.state = .idle
    let ended = try row13(chat)
    #expect(ended.resultSequence == chat.lastSeq && ended.elapsed(after: .seconds(1)) == nil)
}

@MainActor @Test func a4213_drawingARunningRowDoesNotInspectTurns() throws {
    let chat = running13()
    var calls = 0
    let page = WorkspaceUsageTurns(
        visit: UUID(), hostID: BastionID.make(), workspaceID: chat.workspaceID, interval: 20_000..<120_000,
        chats: [chat], running: [chat.chatID], hostNow: now13,
        current: { _ in calls += 1; return true },
        readTurns: { _ in calls += 1; throw ConnectionError.stopped },
        readCalls: { _ in calls += 1; throw ConnectionError.stopped },
        readPreview: { _ in calls += 1; throw ConnectionError.stopped })
    let content = try #require(page).frame(width: 320)
    #expect(ImageRenderer(content: content).cgImage != nil)
    #expect(calls == 0)
}

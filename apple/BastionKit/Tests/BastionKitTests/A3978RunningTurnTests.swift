import Foundation
import Testing
@testable import BastionKit

private let hostNow78 = Date(timeIntervalSince1970: 160)
private func running78() -> BNChat {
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

@Test func a3978_turnStartIsNeitherTheLastActivityNorAnEstimate() {
    var chat = running78()
    #expect(chat.runningTurnStart(hostNow: hostNow78) == Date(timeIntervalSince1970: 60))
    chat.activeMs = 122_000
    #expect(chat.runningTurnStart(hostNow: hostNow78) == Date(timeIntervalSince1970: 60))
    chat.clearTurnStartedMs()
    #expect(chat.runningTurnStart(hostNow: hostNow78) == nil)
}

@Test func a3978_anInvalidOrBlockedTurnHasNoStart() {
    let changes: [(inout BNChat) -> Void] = [
        { $0.chatID = "" }, { $0.workspaceID = "" }, { $0.lastSeq = 0 }, { $0.createdMs = 0 },
        { $0.turnStartedMs = 0 }, { $0.turnStartedMs = .max }, { $0.turnStartedMs = $0.createdMs - 1 },
        { $0.activeMs = $0.turnStartedMs - 1 }, { $0.turnStartedMs = 170_000; $0.activeMs = 180_000 },
        { $0.state = .exited }, { $0.state = .requiresAction }, { $0.pendingApprovals = 1 }
    ]
    for change in changes {
        var chat = running78()
        change(&chat)
        #expect(chat.runningTurnStart(hostNow: hostNow78) == nil)
    }
}

@Test func a3978_usageNeedsBothTheLiveSelectionAndTheTimingFromThatHost() throws {
    let chat = running78()
    func tasks(_ chats: [BNChat], _ running: Set<String>, now: Date? = hostNow78) -> [WorkspaceUsageTask] {
        WorkspaceUsageTask.rows(workspaceID: chat.workspaceID, interval: 20_000..<120_000,
                                chats: chats, running: running, hostNow: now)
    }
    #expect(tasks([chat, chat], [chat.chatID]).isEmpty)
    var moved = chat
    moved.workspaceID = BastionID.make()
    #expect(tasks([moved], [chat.chatID]).isEmpty)
    let unknown = try #require(tasks([chat], [chat.chatID], now: nil).first)
    #expect(unknown.running && unknown.elapsed == nil)
    let hidden = try #require(tasks([chat], []).first)
    #expect(!hidden.running && hidden.elapsed == nil)
    let active = try #require(tasks([chat], [chat.chatID]).first)
    #expect(active.running && active.elapsed == "1m 40s")
}

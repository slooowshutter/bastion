import Foundation
import Testing
@testable import BastionKit

private struct Activity4260 {
    var work = WorkState()
    let id = BastionID.make()
    var interval: Range<UInt64> = 10_000..<20_000
    var now = Date(timeIntervalSince1970: 21)

    init() {
        let project = BastionID.make()
        work.projects = [.with { $0.projectID = project; $0.createdMs = 1_000 }]
        work.workspaces = [.with {
            $0.workspaceID = id
            $0.projectID = project
            $0.state = .ready
            $0.createdMs = 2_000
        }]
        var chat = BNChat()
        chat.chatID = BastionID.make()
        chat.workspaceID = id
        chat.state = .running
        chat.createdMs = 3_000
        chat.turnStartedMs = interval.lowerBound
        chat.activeMs = 20_000
        chat.lastSeq = 10
        work.chats.append(chat)
        chat.chatID = BastionID.make()
        chat.state = .idle
        chat.clearTurnStartedMs()
        chat.lastTurn = .with { $0.status = .failed; $0.seq = 9; $0.completedMs = 19_999 }
        chat.failureSetAside = false
        work.chats.append(chat)
    }

    func index(_ allows: (BNChat) -> Bool = { _ in true }) -> [String: WorkspaceUsageActivity] {
        WorkspaceUsageActivity.index(work: work, interval: interval, hostNow: now, allows: allows)
    }
}

@Test func a4260_activityRequiresARecentTurnAndAnIndependentLiveChatCheck() {
    var f = Activity4260()
    #expect(f.index() == [f.id: .init(running: 1, failed: 1)])
    #expect(f.index { $0.state == .running }[f.id] == .init(running: 1, failed: 0))
    #expect(f.index { _ in false }.isEmpty)
    var second = f.work.chats[0]
    second.chatID = BastionID.make()
    f.work.chats.append(second)
    #expect(f.index()[f.id]?.running == 2)
    f.work.chats[1].clearFailureSetAside()
    #expect(f.index()[f.id]?.failed == 1)
    f.work.chats[1].failureSetAside = true
    #expect(f.index()[f.id] == .init(running: 2, failed: 0))
    f.work.chats[1].failureSetAside = false
    f.interval = 10_001..<19_999
    #expect(f.index().isEmpty)
}

@Test func a4260_ambiguousOrMovedWorkAndUnverifiedClocksHaveNoActivity() {
    let changes: [(inout Activity4260) -> Void] = [
        { $0.work.projects += $0.work.projects }, { $0.work.workspaces += $0.work.workspaces },
        { $0.work.chats += $0.work.chats }, { $0.work.projects[0].chief = true },
        { $0.work.projects[0].createdMs = 2_001 }, { $0.work.workspaces[0].createdMs = 3_001 },
        { $0.work.workspaces[0].archivedMs = 15_000 }, { $0.work.workspaces[0].moveID = "moved" },
        { $0.work.workspaces[0].state = .unspecified }, { $0.now = .distantFuture },
        { $0.now = Date(timeIntervalSince1970: 19) }, { $0.interval = 0..<20_000 }
    ]
    for change in changes {
        var f = Activity4260()
        change(&f)
        #expect(f.index().isEmpty)
    }
}

@Test func a4260_otherStatesAndContradictorySignalsDoNotBecomeActivity() {
    let changes: [(inout BNChat) -> Void] = [
        { $0.pendingApprovals = 1 }, { $0.retry = .init() }, { $0.state = .requiresAction },
        { $0.continuesAtMs = 30_000 }, { $0.resetsAtMs = 22_000 }, { $0.parentChatID = BastionID.make() },
        { $0.activeMs = 21_001 }, { $0.lastSeq = 0 }, { $0.createdMs = 1 }, { $0.chatID = "unknown" }
    ]
    for change in changes {
        var f = Activity4260()
        change(&f.work.chats[0])
        change(&f.work.chats[1])
        #expect(f.index().isEmpty)
    }
    var f = Activity4260()
    f.work.chats[0].lastTurn = f.work.chats[1].lastTurn
    f.work.chats[1].lastTurn.status = .completed
    #expect(f.index().isEmpty)
    f.work.chats[0].clearTurnStartedMs()
    f.work.chats[1].clearLastTurn()
    #expect(f.index().isEmpty)
}

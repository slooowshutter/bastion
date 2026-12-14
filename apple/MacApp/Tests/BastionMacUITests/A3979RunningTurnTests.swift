import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A3979Clock {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let stamp: UInt64 = 1_800_000_000_000
    let workspace = BastionID.make()
    let chat = BastionID.make()

    var running: BNChat {
        .with {
            $0.chatID = chat
            $0.workspaceID = workspace
            $0.title = "Header"
            $0.agent = "codex"
            $0.lastSeq = 2
            $0.state = .running
            $0.createdMs = stamp - 180_000
            $0.turnStartedMs = stamp - 30_000
            $0.activeMs = stamp - 10_000
        }
    }

    var snapshot: BNHostSnapshot {
        let project = BastionID.make(), org = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = org; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = org; $0.kind = .git
                $0.name = "Calendar"; $0.createdMs = stamp - 300_000
            }]
            state.workspaces = [.with {
                $0.projectID = project; $0.workspaceID = workspace; $0.name = "Schedule"
                $0.state = .ready; $0.createdMs = stamp - 240_000
            }]
            state.chats = [running]
        }
    }
}

@Test func a3979_verifiedOffsetMovesTheTurnToLocalTimeAndClipsOnlyTheBar() throws {
    let clock = A3979Clock()
    let now = clock.now
    let reading = try #require(DashboardRunningTurn(clock.running, now: now, offset: 60))
    #expect(reading.start == now.addingTimeInterval(-90))
    #expect(reading.elapsed == "1m 30s")
    #expect(reading.fraction(from: now.addingTimeInterval(-180), to: now) == 0.5)
    #expect(reading.fraction(from: now.addingTimeInterval(-75), to: now) == 1)
    #expect(reading.fraction(from: now, to: now) == 0)
    #expect(DashboardRunningTurn(clock.running, now: now, offset: nil) == nil)
    #expect(DashboardRunningTurn(clock.running, now: now, offset: .infinity) == nil)
    #expect(DashboardRunningTurn(clock.running, now: now, offset: -31) == nil)
    var legacy = clock.running
    legacy.clearTurnStartedMs()
    #expect(DashboardRunningTurn(legacy, now: now, offset: 0) == nil)
}

@Test @MainActor func a3979_overviewUsesOnlyTheOriginalLiveHostChatAndWorkspace() async throws {
    let clock = A3979Clock()
    try await withFixApp(snapshot: clock.snapshot) { app, dock in
        try await a35Until("the live workspace") { app.work.hosts().first?.work.chats.first?.chatID == clock.chat }
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.clock = { clock.now }
        dock.controller.openDashboard(page: .overview, alone: true)
        model.refresh()
        let agent = try #require(model.shownLeads.first { $0.id == clock.chat })
        let id = agent.hostID
        let followed = app.chat.followedChats
        app.hosts[id]?.clockOffset = 60
        let original = try #require(app.hosts[id])
        @MainActor func reading() -> DashboardRunningTurn? {
            DashboardRunningTurn.readings([agent], in: model)[clock.chat]
        }
        try #require(reading()?.elapsed == "1m 30s")
        for change: (inout AppModel.Host) -> Void in [
            { $0.verifiedClockOffset = nil },
            { $0.work.chats.append(clock.running) },
            { $0.work.chats[0].pendingApprovals = 1 },
            { $0.work.chats[0].createdMs += 1 },
            { $0.work.chats[0].nativeSessionID = "another" },
            { $0.work.workspaces[0].moveID = BastionID.make() },
            { $0.work.workspaces[0].movedMs = clock.stamp },
            { $0.work.workspaces[0].createdMs -= 1 },
            { $0.work.workspaces[0].state = .archived },
        ] {
            var host = original
            change(&host)
            app.hosts[id] = host
            #expect(reading() == nil)
            app.hosts[id] = original
        }
        #expect(reading()?.elapsed == "1m 30s")
        let replacement = Connection(
            dialer: A962bDialer(host: A35Host()),
            credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
        app.hosts[id]?.connection = replacement
        #expect(reading() == nil)
        app.hosts[id] = original
        #expect(app.chat.followedChats == followed)
    }
}

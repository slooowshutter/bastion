import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

@MainActor @Test func a4327_overviewUsesOneCurrentReadingEvenUnderAnOpenPalette() async throws {
    try await a4324Overview { app, board, lead, child, _ in
        let host = "rec-box"
        var work = try #require(app.hosts[host]?.work)
        // The host clock in this fixture is one minute ahead of the Dashboard.
        for (id, elapsed) in [(lead, UInt64(15_000)), (child, UInt64(10_000))] {
            let i = try #require(work.chats.firstIndex { $0.chatID == id })
            work.chats[i].turnStartedMs = a959NowMs + 85_000 - elapsed
            work.chats[i].activeMs = a959NowMs + 82_000
        }
        let model = board.model
        let measured = a959Now.addingTimeInterval(25)
        model.clock = { measured }
        app.hosts[host]?.work = work
        model.refresh()
        #expect(model.now == a959Now)
        let bar = try #require(model.owner?.palette)
        bar.open(">Talk", animated: false)
        defer { bar.close() }
        try #require(bar.isOpen)
        var calls = 0
        model.clock = { calls += 1; return measured }
        let readings = DashboardRunningTurn.onOverview(in: model)
        #expect(calls == 1)
        #expect(readings[lead]?.elapsed == "15s" && readings[child]?.elapsed == "10s")
        #expect(readings[lead]?.measured == measured && readings[child]?.measured == measured)
        bar.close()
        let index = try #require(work.chats.firstIndex { $0.chatID == lead })
        work.chats[index].clearTurnStartedMs()
        app.hosts[host]?.work = work
        let next = DashboardRunningTurn.onOverview(in: model)
        #expect(next[lead] == nil && next[child]?.elapsed == "10s")
    }
}

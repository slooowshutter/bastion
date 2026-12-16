import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4339_curveAndLaneAgreeAfterLaterActivityAndAClockChange() async throws {
    let calls = Shared<[BNCommand]>([])
    try await withFixApp(answer: { request in
        calls.change { $0.append(request) }
        return nil
    }) { app, dock in
        let host = "rec-box", space = BastionID.make()
        try await a35Until("the in-memory Mac") { app.hosts[host]?.state.epoch != nil }
        var work = WorkState()
        work.projects = [.with {
            $0.projectID = "p-app"; $0.name = "Study"; $0.createdMs = 1; $0.kind = .git; $0.icon.lookedMs = UInt64(Date().timeIntervalSince1970 * 1000)
        }]
        work.workspaces = [a959Workspace(space, "Research")]
        func result(_ status: BNTurnStatus, ago: UInt64) -> BNChat {
            var chat = a959Chat(BastionID.make(), space, state: .idle, minutesAgo: 1)
            chat.createdMs = a959NowMs - 18_000_000
            chat.lastSeq = 10
            chat.lastTurn.status = status
            chat.lastTurn.seq = 8
            chat.lastTurn.completedMs = a959NowMs - ago
            return chat
        }
        let failure = result(.failed, ago: 540_000)
        let old = result(.completed, ago: 14_400_000)
        work.chats = [failure, old]
        app.hosts[host]?.work = work
        app.hosts[host]?.clockOffset = 60
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.clock = { a959Now }
        model.layout = { .classic }
        dock.controller.openDashboard(page: .overview, alone: true)
        model.refresh()
        let plot = DashboardCurvePlot(model: model, size: CGSize(width: 360, height: 100))
        let event = try #require(plot.dots.first?.event)
        #expect(event.id == failure.chatID && event.atMs == a959NowMs - 600_000)
        #expect(model.overviewMoments[event.id]?.date == a959Now.addingTimeInterval(-600))
        #expect(model.events.count == 1 && model.notOnTheCurve == 1)
        model.filter = .failed
        #expect(model.events == [event] && model.notOnTheCurve == 0)
        let sent = calls.value.count
        let hover = DashboardCurveHover()
        let dot = try #require(plot.dots.first)
        hover.inspect(dot.center, on: plot, in: model)
        #expect(hover.match?.event == event)
        app.hosts[host]?.clockOffset = -60
        model.refresh()
        #expect(model.events.first?.atMs == a959NowMs - 480_000)
        #expect(model.overviewMoments[event.id]?.date == a959Now.addingTimeInterval(-480))
        hover.inspect(dot.center, on: plot, in: model)
        #expect(hover.match == nil)
        app.hosts[host]?.verifiedClockOffset = nil
        model.refresh()
        #expect(model.overviewMoments.isEmpty && model.events.first?.atMs == failure.activeMs)
        #expect(calls.value.count == sent)
    }
}

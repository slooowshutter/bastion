import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4279_laterActivityCannotMoveACompletionOrRenameAnInterruption() async throws {
    try await withFixApp { app, dock in
        let host = "rec-box", space = BastionID.make()
        try await a35Until("the original Mac") { app.hosts[host]?.state.epoch != nil }
        var work = WorkState()
        work.projects = [.with {
            $0.projectID = "p-app"; $0.name = "Study"; $0.createdMs = 1; $0.kind = .git; $0.icon.lookedMs = a959NowMs
        }]
        work.workspaces = [a959Workspace(space, "Research")]
        func result(_ status: BNTurnStatus, aside: Bool = false) -> BNChat {
            var chat = a959Chat(BastionID.make(), space, state: .idle, minutesAgo: 1)
            chat.lastSeq = 10
            chat.lastTurn.status = status
            chat.lastTurn.seq = 8
            chat.lastTurn.completedMs = a959NowMs - 540_000
            if aside { chat.failureSetAside = true }
            return chat
        }
        let done = result(.completed), failed = result(.failed)
        let stopped = result(.interrupted), aside = result(.failed, aside: true)
        work.chats = [done, failed, stopped, aside]
        app.hosts[host]?.work = work
        app.hosts[host]?.clockOffset = 60
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.clock = { a959Now }
        model.timeZone = .gmt
        dock.controller.openDashboard(page: .overview, alone: true)
        model.refresh()
        let leads = model.shownLeads
        let marks = OverviewLaneMoment.readings(leads, in: model)
        let finished = try #require(marks[done.chatID])
        let date = a959Now.addingTimeInterval(-600)
        #expect(finished.title == "Finished at" && finished.date == date)
        let position = try #require(finished.position(in: model, lane: 180))
        #expect(position.label == "Finished at \(model.clock(of: date))")
        #expect(position.x == 170 && position.atEnd)
        let failure = try #require(marks[failed.chatID])
        #expect(failure.title == "Failed at" && failure.date == date)
        for record in [stopped, aside] {
            let other = try #require(marks[record.chatID])
            #expect(other.title == "Last change" && other.date == a959Now.addingTimeInterval(-120))
        }
        let lead = try #require(leads.first { $0.id == done.chatID })
        #expect(OverviewLaneMoment(agent: lead, result: lead.lastTurn)?.title == "Last change")
        #expect(OverviewLaneMoment(agent: lead, offset: 60, result: leads.first { $0.id == failed.chatID }?.lastTurn)?.title == "Last change")
        var older = lead
        older.changedMs = model.spanStartMs - 1
        #expect(OverviewLaneMoment(agent: older)?.position(in: model, lane: 180) == nil)
        older.changedMs = nil
        #expect(OverviewLaneMoment(agent: older) == nil)
        older.status = .running
        older.changedMs = a959NowMs
        #expect(OverviewLaneMoment(agent: older) == nil)
        app.hosts[host]?.verifiedClockOffset = nil
        #expect(OverviewLaneMoment.readings(leads, in: model).isEmpty)
        app.hosts[host]?.clockOffset = 60
        app.hosts[host]?.work.chats[0].nativeSessionID = "replacement"
        #expect(OverviewLaneMoment.readings(leads, in: model)[done.chatID] == nil)
        #expect(dock.controller.window?.isVisible != true)
    }
}

@MainActor @Test func a4279_onlyTheCurrentHeldRequestProvesAWaitStarted() async throws {
    try await withFixApp { app, dock in
        let host = "rec-box"
        try await a35Until("the original Mac") { app.hosts[host]?.state.epoch != nil }
        var work = WorkState()
        work.projects = [.with {
            $0.projectID = "p-app"; $0.name = "Study"; $0.createdMs = 1; $0.kind = .git; $0.icon.lookedMs = a959NowMs
        }]
        work.workspaces = [a959Workspace("space", "Research")]
        var record = a959Chat("ask", "space", minutesAgo: 1)
        record.lastSeq = 10
        work.chats = [record]
        app.hosts[host]?.work = work
        app.hosts[host]?.clockOffset = 60
        var state = a959Asking(record, said: "", [a959Request("ask")])
        state.lastSeq = record.lastSeq
        let entry = BNItem.with {
            $0.kind = .toolCall; $0.itemID = state.approvals[0].itemID; $0.toolKind = .read; $0.status = .awaitingApproval
        }
        state.entries.append(ChatEntry(id: entry.itemID, turnID: "t1", tsMs: a959NowMs - 180_000, body: .item(entry)))
        let old = app.chat.sampleState
        defer { app.chat.sampleState = old }
        app.chat.sampleState = { [state] in $0 == "ask" ? state : nil }
        dock.controller.attachDashboard()
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        model.clock = { a959Now }
        dock.controller.openDashboard(page: .overview, alone: true)
        model.refresh()
        let lead = try #require(model.shownLeads.first { $0.id == "ask" })
        let moment = try #require(OverviewLaneMoment.readings([lead], in: model)[lead.id])
        #expect(moment.title == "Waiting since" && moment.date == a959Now.addingTimeInterval(-240))
        #expect(OverviewLaneMoment(agent: lead, offset: 60, wait: record.activeMs)?.title == "Last change")
        app.chat.sampleState = old
        #expect(OverviewLaneMoment.readings([lead], in: model)[lead.id]?.title == "Last change")
        #expect(dock.controller.window?.isVisible != true)
    }
}

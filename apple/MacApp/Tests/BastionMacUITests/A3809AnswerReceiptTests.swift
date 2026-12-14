import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class A3809Visit {
    let model: DashboardModel
    let app: AppModel
    let agent: DashboardAgent
    var receipts: [String] = []
    var spoken: [String] = []

    init(_ app: AppModel, _ dock: DockAppHost, _ model: DashboardModel) {
        self.app = app
        self.model = model
        let project = AgentsProject(id: .init(hostID: "rec-box", projectID: "p-app"), name: "Study", machine: "Mac")
        agent = DashboardAgent(id: "chat", hostID: "rec-box", workspaceID: "workspace", project: project,
                               name: "Private title", model: "Agent", task: "Private words", status: .needsYou)
        var record = a959Chat("chat", "workspace", state: .requiresAction, minutesAgo: 1)
        record.lastSeq = 10
        var work = WorkState()
        work.projects = [.with { $0.projectID = "p-app"; $0.name = "Study"; $0.createdMs = 1; $0.kind = .git }]
        work.workspaces = [a959Workspace("workspace", "Research")]
        work.chats = [record]
        work.progress["workspace"] = a1712Progress("workspace", .building, .working, next: "Verify",
            tests: [a1712Item("check", "Private steps", url: "/check")])
        app.hosts["rec-box"]?.work = work
        model.registeredApp = { [weak app] in app }
        model.read = { [agent] in
            var state = DashboardState()
            state.leads = [agent]
            return state
        }
        let output = model.announcements
        output.receiptWindow = { _ in true }
        output.foreground = { _ in false }
        output.announce = { [weak self] text, _ in self?.spoken.append(text) }
        output.showReceipt = { [weak self] _, text in self?.receipts.append(text) }
        dock.controller.openDashboard(page: .needsYou)
        dock.rootView.layoutSubtreeIfNeeded()
        model.refresh()
    }

    func drain() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}

@MainActor private func a3809Visit(_ check: @MainActor (A3809Visit, DockAppHost) async throws -> Void) async throws {
    try await withFixApp { app, dock in
        try await a35Until("the live host baseline") { app.hosts["rec-box"]?.state.epoch != nil }
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let visit = A3809Visit(app, dock, board.model)
        await visit.drain()
        try #require(board.model.agentTargets.count == 1)
        try await check(visit, dock)
    }
}

@MainActor @Test func a3809_onlyTheCurrentHostReplyShowsOneReceiptWithoutSpeaking() async throws {
    try await a3809Visit { visit, _ in
        let model = visit.model
        let output = model.announcements
        let stale = try #require(output.begin(visit.agent, in: model))
        let refused = try #require(output.begin(visit.agent, in: model))
        output.finish(stale, accepted: true, in: model)
        output.finish(refused, accepted: false, in: model)
        await visit.drain()
        #expect(visit.receipts.isEmpty)
        let sent = try #require(output.begin(visit.agent, in: model))
        await visit.drain()
        #expect(visit.receipts.isEmpty)
        output.finish(sent, accepted: true, in: model)
        output.finish(sent, accepted: true, in: model)
        await visit.drain()
        #expect(visit.receipts == ["Answer sent to the chat"])
        #expect(visit.spoken.isEmpty)
    }
}

@MainActor @Test func a3809_visitChangeCoverAndDisconnectCancelDelivery() async throws {
    try await a3809Visit { visit, dock in
        let model = visit.model
        let output = model.announcements
        let first = try #require(output.begin(visit.agent, in: model))
        model.page = .machines
        model.page = .needsYou
        output.finish(first, accepted: true, in: model)
        await visit.drain()
        let second = try #require(output.begin(visit.agent, in: model))
        output.finish(second, accepted: true, in: model)
        let cover = NSView(frame: dock.rootView.bounds)
        dock.rootView.addSubview(cover)
        await visit.drain()
        cover.removeFromSuperview()
        let third = try #require(output.begin(visit.agent, in: model))
        visit.app.hosts["rec-box"]?.connectionState = .disconnected
        output.finish(third, accepted: true, in: model)
        await visit.drain()
        #expect(visit.receipts.isEmpty)
    }
}

@MainActor @Test func a3809_workspaceTestWaitsForSuccessAndDiscardsReplacement() async throws {
    try await a3809Visit { visit, _ in
        let model = visit.model
        var source = NeedsYouWorkSource.app(visit.app)
        var pending: CheckedContinuation<String?, Never>?
        source.run = { _, _ in await withCheckedContinuation { pending = $0 } }
        let work = NeedsYouWork(model: model, source: source)
        NeedsYouWork.register(work, for: model)
        let test = try #require(work.tests.first)
        let callback = try #require(model.announcements.receipt(for: .test(test), in: model))
        model.needsYou.shown[test.id] = .init(card: .test(test.card), token: UUID(),
                                            since: model.needsYou.uptime() - NeedsYouModel.armDelay)
        model.needsYou.inView.insert(test.id)
        try #require(work.answer(test, .works))
        try await a35Until("test answer in flight") { pending != nil }
        #expect(visit.receipts.isEmpty)
        pending?.resume(returning: nil)
        pending = nil
        try await a35Until("successful answer") { !work.done.isEmpty }
        #expect(visit.receipts == ["Test answer saved in the workspace"])
        visit.app.hosts["rec-box"]?.work.workspaces[0].createdMs = 5
        callback()
        #expect(visit.receipts.count == 1)
    }
}

@MainActor @Test func a3809_chiefReplyMustBelongToTheExactAnswerAndVisit() async throws {
    var answer = BNAnswerChiefItem()
    answer.itemID = "question"
    answer.choiceID = "choice"
    answer.note = "Private answer"
    let command = BNCommand.OneOf_Body.answerChiefItem(answer)
    var item = BNChiefItem()
    item.itemID = answer.itemID
    item.choiceID = answer.choiceID
    item.note = answer.note
    #expect(!NeedsYouWorkSource.matches(item, command))
    item.answeredMs = 8
    #expect(NeedsYouWorkSource.matches(item, command))
    item.itemID = "other"
    #expect(!NeedsYouWorkSource.matches(item, command))
    item.itemID = answer.itemID
    item.note = "Different answer"
    #expect(!NeedsYouWorkSource.matches(item, command))
    item.answeredMs = 0
    try await a3809Visit { visit, _ in
        let entry = NeedsYouEntry.chief(NeedsYouChief(hostID: "rec-box", hostName: "Mac",
            item: item, workspace: "", project: "", plan: ""))
        let model = visit.model
        let stale = try #require(model.announcements.receipt(for: entry, in: model))
        model.announcements.restart(model)
        stale()
        #expect(visit.receipts.isEmpty)
        let sent = try #require(model.announcements.receipt(for: entry, in: model))
        sent()
        #expect(visit.receipts == ["Answer sent to Chief"])
    }
}

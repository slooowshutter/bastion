import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func a4226_lanesRetireReplacedChatWithoutLosingMeasuredTurns() async throws {
    let owner = BastionID.make(), project = BastionID.make(), space = BastionID.make()
    let chat = BastionID.make(), other = BastionID.make()
    let start: UInt64 = 1_787_400_000_000
    let snapshot = BNHostSnapshot.with { state in
        state.organizations = [.with { $0.organizationID = owner; $0.name = "Studio" }]
        state.projects = [.with {
            $0.projectID = project; $0.organizationID = owner; $0.kind = .folder
            $0.name = "Receipts"; $0.createdMs = start
        }]
        state.workspaces = [.with {
            $0.workspaceID = space; $0.projectID = project; $0.name = "Inbox"
            $0.state = .ready; $0.createdMs = start
        }]
        state.chats = [chat, other].map { id in
            .with {
                $0.chatID = id; $0.workspaceID = space; $0.agent = "codex"
                $0.title = id == chat ? "Import" : "Export"
                $0.createdMs = start + 1; $0.activeMs = start + 10
            }
        }
    }
    let checks = Shared(0)
    try await withFixApp(snapshot: snapshot, answer: { command in
        guard case .usageQuery(let query) = command.body, query.groupBy == [.workspace, .turn] else { return nil }
        checks.change { $0 += 1 }
        return .usageReport(.with { report in
            report.rows = [.with {
                $0.keys = [space, chat + "/one"]; $0.chatID = chat; $0.turnID = "one"
                $0.turns = 1; $0.tsMs = start + 10
            }]
        })
    }) { app, host in
        try await a35Until("the live Feed workspace") { app.hosts["rec-box"]?.work.chats.count == 2 }
        let machine = try #require(app.hosts["rec-box"])
        let panel = host.controller.feed
        panel.attach(app, visibility: { _ in true })
        app.chat.show(other, inWorkspace: space)
        app.work.show(workspaceID: space, onHost: "rec-box")
        panel.open()
        panel.layout = .lanes
        host.rootView.layoutSubtreeIfNeeded()
        let figures = panel.figures
        try await a35Until("usage is available") { figures.display?.check != nil }
        figures.display?.check?()
        try await a35Until("the lane report") { figures.display?.report != nil }
        let feed = try #require(panel.feed)
        let event = try #require(figures.includingRecords(in: feed).history.first { $0.turn != nil })
        let report = try #require(figures.display?.report)
        let open = try #require(figures.display?.chatAction(for: event))
        let index = try #require(machine.work.chats.firstIndex { $0.chatID == chat })
        app.hosts["rec-box"]?.work.chats[index].createdMs += 1
        figures.follow()
        #expect(figures.display?.report == report)
        #expect(figures.display?.chatAction(for: event) == nil)
        #expect(figures.display?.chats[other] != nil)
        app.hosts["rec-box"]?.work.chats[index].createdMs -= 1
        figures.follow()
        open()
        #expect(figures.display?.chatAction(for: event) == nil)
        #expect(app.chat.shown?.chatID == other)
        #expect(checks.value == 1)
    }
}

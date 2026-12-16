import BastionKit
import Testing
@testable import BastionMacUI

private struct A4399Mac: Sendable {
    let link = A3997Fixture(kind: "fixture")
    let id = "rec-box"
    let project = BNProject.with { $0.projectID = "repo"; $0.name = "Notes"; $0.createdMs = 7; $0.kind = .git }
    let agent = BNAgent.with { $0.agentID = "codex"; $0.name = "Codex"; $0.kind = .codex }

    var starts: [BNStartBuild] {
        get async {
            await link.wire.commands.compactMap {
                guard case .startBuild(let start) = $0.command.body else { return nil }
                return start
            }
        }
    }

    @MainActor func offer(_ app: AppModel) {
        app.hosts[id]?.work.projects = [project]
        app.hosts[id]?.work.agents = [agent]
    }

    @MainActor func visit(_ test: @MainActor (AppModel, DashboardModel, DashboardAsks) async throws -> Void) async throws {
        let failed = BNAsk.with {
            $0.askID = BastionID.make(); $0.door = "x_post"; $0.sourceID = "post"; $0.state = "failed"
            $0.projectID = project.projectID; $0.agent = agent.agentID; $0.createdMs = 8
        }
        await link.wire.set { command in
            switch command.body {
            case .listAsks: return .asks(.with { $0.asks = [failed] })
            case .startBuild(let start):
                return .ask(.with {
                    $0.askID = start.askID; $0.projectID = start.projectID; $0.agent = start.agent
                    $0.door = start.ideaID.isEmpty ? "x_post" : "idea"
                    $0.sourceID = start.ideaID.isEmpty ? start.xPostID : start.ideaID
                    $0.state = "starting"; $0.createdMs = 10
                })
            default: return nil
            }
        }
        try await withFixApp { app, _ in
            try await a35Until("the original in-memory Mac") { app.hosts[id]?.state.epoch != nil }
            // Replacing a connection advances the app's counter while the new socket starts at one.
            var record = try #require(app.hosts[id]?.record)
            record.firstHostID = link.hostID
            app.dialer = { _ in link }
            try await app.addHost(record)
            try await a35Until("the reviewed socket") {
                app.hosts[id]?.state.epoch != nil && LiveMachineTarget.resolve(id, in: app)?.welcome == link.hostID
            }
            let connection = try #require(app.hosts[id]?.connection)
            let socket = try #require(await connection.chatActionGeneration)
            try #require(app.dashboardGeneration(id) != socket)
            offer(app)
            let defaults = MemoryDefaults()
            let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
            model.registeredApp = { [weak app] in app }
            DashboardCommands.register(.controllers(work: app.work, chat: app.chat), for: model)
            let asks = DashboardAsks.of(model)
            asks.defaults = defaults
            asks.chatChoices = { _, _ in ("", "") }
            try await test(app, model, asks)
        }
    }
}

@MainActor @Test func a4399_rechecksTheReviewedTargetAtDispatchAndReply() async throws {
    let mac = A4399Mac()
    try await mac.visit { app, model, asks in
        let key = DashboardRowKey(hostID: mac.id, id: "idea")
        let item = DashboardIdeasItem.idea(.init(id: key, idea: a1802Idea(key.id, "Notes", minutesAgo: 1)))
        @MainActor func failed() async throws {
            try await a35Until("Build it to reject the changed destination") {
                if case .starting = asks.builds[item.id] { return false }
                return true
            }
            if case .failed = asks.builds[item.id] { return }
            Issue.record("Build it accepted a stale destination")
        }
        asks.start(asks.draft(for: item))
        app.hosts[mac.id]?.work.agents[0].command = ["other"]
        try await failed()
        mac.offer(app)
        asks.start(asks.draft(for: item))
        model.appRegistered()
        try await failed()
        #expect(await mac.starts.isEmpty)

        await mac.link.wire.hold { if case .startBuild = $0.body { true } else { false } }
        asks.start(asks.draft(for: item))
        try await a35Until("the held build") { await mac.starts.count == 1 }
        app.hosts[mac.id]?.work.projects[0].createdMs += 1
        await mac.link.wire.release()
        try await failed()

        mac.offer(app)
        let draft = asks.draft(for: item)
        asks.start(draft)
        try await a35Until("the confirmed build") { asks.builds[item.id] == .started(project: mac.project.name) }
        let starts = await mac.starts
        #expect(starts.count == 2 && starts.last?.askID == draft.askID)
    }
}

@MainActor @Test func a4399_losingTheAskReplyRequiresADeliberateSameIDResend() async throws {
    let mac = A4399Mac()
    try await mac.visit { app, _, asks in
        asks.refresh()
        try await a35Until("the failed post") { asks.rows.count == 1 }
        let row = try #require(asks.rows.first)
        let draft = try #require(asks.retryDraft(for: row))
        let generation = try #require(app.dashboardGeneration(mac.id))
        await mac.link.wire.hold { if case .startBuild = $0.body { true } else { false } }
        asks.start(draft)
        try await a35Until("the original retry") { await mac.starts.count == 1 }
        await mac.link.wire.cut(1)
        try await a35Until("a new welcome for that same Mac") {
            app.dashboardGeneration(mac.id) != generation && LiveMachineTarget.resolve(mac.id, in: app) != nil
        }
        await mac.link.wire.release()
        asks.refresh(again: true)
        try await a35Until("the new Mac's answer") { !asks.lists.isLoading && asks.retries[row.id] != .sending }
        guard case .unconfirmed = asks.retries[row.id] else {
            Issue.record("The interrupted build did not stay unconfirmed")
            return
        }
        let request = try #require(await mac.starts.first)
        #expect(request.askID == draft.askID && request.xPostID == row.ask.sourceID)
        #expect(await mac.starts == [request])
        mac.offer(app)
        asks.resend(row)
        try await a35Until("the confirmed resend") { asks.retries[row.id] == .sent }
        #expect(await mac.starts == [request, request])
    }
}

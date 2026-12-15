import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class A3799Visit {
    let app: AppModel
    let dock: DockAppHost
    let model: DashboardModel
    var state = DashboardState()
    var foreground = true
    var messages: [String] = []
    var reads = 0

    init(app: AppModel, dock: DockAppHost, model: DashboardModel) {
        self.app = app
        self.dock = dock
        self.model = model
        let project = AgentsProject(id: .init(hostID: "rec-box", projectID: "p-app"), name: "Study", machine: "Mac")
        var work = WorkState()
        work.projects = [.with { $0.projectID = "p-app"; $0.name = "Study"; $0.createdMs = 1; $0.kind = .git }]
        work.workspaces = [a959Workspace("workspace", "Research")]
        for id in ["first", "second"] {
            var record = a959Chat(id, "workspace", state: .running, minutesAgo: 1)
            record.lastSeq = 10
            work.chats.append(record)
            state.leads.append(DashboardAgent(id: id, hostID: "rec-box", workspaceID: "workspace", project: project,
                                              name: "Private title", model: "Agent", task: "Private task", status: .running))
        }
        app.hosts["rec-box"]?.work = work
        model.registeredApp = { [weak app] in app }
        model.read = { [weak self] in
            self?.reads += 1
            return self?.state ?? DashboardState()
        }
        // Keep the real dock hidden. Only substitute the external foreground and VoiceOver services.
        model.announcements.foreground = { [weak self] _ in self?.foreground == true }
        model.announcements.announce = { [weak self] text, _ in self?.messages.append(text) }
        dock.controller.openDashboard(page: .overview)
        dock.rootView.layoutSubtreeIfNeeded()
        model.refresh()
    }

    func change(_ index: Int, to status: DashboardAgent.Status) {
        let session: BNSessionState = switch status {
        case .running: .running
        case .needsYou: .requiresAction
        case .done, .idle: .idle
        case .failed: .exited
        }
        state.leads[index].status = status
        app.hosts["rec-box"]?.work.chats[index].state = session
        app.hosts["rec-box"]?.work.chats[index].lastSeq += 1
        model.refresh()
    }

    func drain() async {
        dock.rootView.layoutSubtreeIfNeeded()
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}

@MainActor private func a3799Visit(_ check: @MainActor (A3799Visit) async throws -> Void) async throws {
    try await withFixApp { app, dock in
        try await a35Until("the live host baseline") { app.hosts["rec-box"]?.state.epoch != nil }
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let visit = A3799Visit(app: app, dock: dock, model: board.model)
        await visit.drain()
        try #require(board.model.agentTargets.count == 2)
        try #require(visit.messages.isEmpty)
        try await check(visit)
    }
}

@MainActor @Test func a3799_newWaitingAndFinishedAgentsSpeakOnceWithoutNamesOrExtraReads() async throws {
    try await a3799Visit { scene in
        scene.state.leads[0].status = .needsYou
        scene.model.refresh()
        await scene.drain()
        #expect(scene.messages.isEmpty)
        scene.change(0, to: .needsYou)
        scene.change(1, to: .done)
        await scene.drain()
        #expect(scene.messages == ["One agent needs you. One agent finished."])
        let before = scene.reads
        scene.model.announcements.refresh(scene.model)
        await scene.drain()
        #expect(scene.reads == before)
        scene.model.refresh()
        scene.change(1, to: .idle)
        await scene.drain()
        #expect(scene.messages.count == 1)
        scene.change(0, to: .running)
        scene.change(1, to: .running)
        await scene.drain()
        scene.change(0, to: .needsYou)
        scene.change(1, to: .needsYou)
        await scene.drain()
        #expect(scene.messages.last == "2 agents need you.")
    }
}

@MainActor @Test func a3799_hiddenCoveredDetachedAndReattachedVisitsStayQuiet() async throws {
    try await a3799Visit { scene in
        scene.foreground = false
        scene.change(0, to: .needsYou)
        await scene.drain()
        scene.foreground = true
        scene.model.refresh()
        await scene.drain()
        scene.change(1, to: .done)
        let cover = NSView(frame: scene.dock.rootView.bounds)
        scene.dock.rootView.addSubview(cover)
        await scene.drain()
        cover.removeFromSuperview()
        scene.model.cameForward()
        await scene.drain()
        scene.model.announcements.unmount()
        scene.change(0, to: .done)
        scene.model.announcements.mount(scene.model)
        await scene.drain()
        scene.change(1, to: .needsYou)
        scene.model.page = .machines
        scene.model.page = .overview
        await scene.drain()
        #expect(scene.messages.isEmpty)
    }
}

@MainActor @Test func a3799_duplicateMissingReplacedReplayedAndUnknownRecordsAreNotEvents() async throws {
    try await a3799Visit { scene in
        let original = scene.state.leads
        scene.state.leads.append(original[0])
        scene.change(0, to: .needsYou)
        await scene.drain()
        scene.state.leads.removeLast()
        scene.model.refresh()
        await scene.drain()
        scene.app.hosts["rec-box"]?.work.chats[0].nativeSessionID = "replacement"
        scene.change(0, to: .done)
        await scene.drain()
        scene.state.leads.removeLast()
        scene.model.refresh()
        await scene.drain()
        scene.state.leads.append(original[1])
        scene.change(1, to: .needsYou)
        await scene.drain()
        scene.app.hosts["rec-box"]?.work.chats[1].lastSeq = 1
        scene.change(1, to: .done)
        await scene.drain()
        scene.change(1, to: .needsYou)
        await scene.drain()
        #expect(scene.messages.isEmpty)
        scene.app.hosts["rec-box"]?.work.chats[1].state = .unspecified
        scene.model.refresh()
        await scene.drain()
        scene.change(1, to: .needsYou)
        await scene.drain()
        scene.app.hosts["rec-box"]?.connectionState = .disconnected
        scene.model.refresh()
        scene.app.hosts["rec-box"]?.connectionState = .ready
        scene.change(1, to: .done)
        await scene.drain()
        let epoch = try #require(scene.app.hosts["rec-box"]?.state.epoch)
        scene.app.hosts["rec-box"]?.state.epoch = epoch + 1
        scene.change(1, to: .needsYou)
        await scene.drain()
        #expect(scene.messages.isEmpty)
    }
}

@MainActor @Test func a3799_onlyTheCurrentConfirmedSendCanAnnounceItsOutcome() async throws {
    try await a3799Visit { scene in
        let model = scene.model
        model.page = .needsYou
        scene.change(0, to: .needsYou)
        let agent = scene.state.leads[0]
        let record = try #require(scene.app.hosts["rec-box"]?.work.chats.first)
        let chat = a959Asking(record, said: "Private request", [a959Request("question")])
        let approvals = ChatRows.make(chat, timeZone: .gmt, locale: .current).compactMap { row -> ApprovalRow? in
            if case .approval(let ask) = row { return ask }
            return nil
        }
        let item = NeedsYouItem(agent: agent, kind: .asks(approvals), hostName: "Mac", project: "Study",
                                said: "Private words", offReason: nil)
        scene.state.asks = [item]
        model.refresh()
        await scene.drain()
        let key = try #require(item.frontKey)
        let card = try #require(item.frontCard)
        let action = try #require(item.buttons.first?.action)
        var sends: [@MainActor (String?) -> Void] = []
        model.needsYou.send = { _, _, done in sends.append(done) }
        @MainActor func send() throws {
            model.needsYou.shown[key] = .init(card: card, token: UUID(), since: model.needsYou.uptime() - NeedsYouModel.armDelay)
            model.needsYou.inView.insert(key)
            try #require(model.perform(action, for: item))
        }
        try send()
        #expect(scene.messages.isEmpty)
        sends[0]("Private error text")
        sends[0](nil)
        await scene.drain()
        #expect(scene.messages == ["Answer not confirmed. Check the chat."])
        try send()
        sends[0](nil)
        sends[1](nil)
        sends[1](nil)
        await scene.drain()
        #expect(scene.messages == ["Answer not confirmed. Check the chat.", "Answer sent."])
        let ticket = try #require(model.announcements.begin(agent, in: model))
        model.cameForward()
        model.announcements.finish(ticket, accepted: true, in: model)
        await scene.drain()
        #expect(scene.messages.count == 2)
    }
}

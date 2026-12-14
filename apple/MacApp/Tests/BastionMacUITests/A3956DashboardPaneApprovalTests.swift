import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

/// Keep the Dashboard and the chat in front together. The original host watch is handed to the pane.
@MainActor private func a3956Open(_ scene: A3725Scene, page: DashboardPageID) async throws -> DashboardAgent {
    let agent = try scene.agent
    let view = scene.dock.view
    scene.model.needsYou.uptime = { ProcessInfo.processInfo.systemUptime }
    DashboardController.openChat(agent, in: scene.dock.dock.controller)
    scene.dock.refresh()
    let tab = DashboardController.panelID
    let chats = try #require(view.model.group(holding: DockChatHost.panelID(agent.id))?.id)
    if view.model.group(holding: tab)?.id == chats {
        view.change(using: tab) { $0.move(tab, to: chats, edge: .right) }
    }
    scene.dashboard.open(page: page)
    scene.dock.refresh()
    try await a923Until("the original live approval is in a pane beside Dashboard") {
        scene.dock.root.layoutSubtreeIfNeeded()
        return scene.dashboard.isInFront && AgentsFollow(agent, in: scene.chat, pane: true) != nil
    }
    #expect(AgentsFollow(agent, in: scene.chat) == nil)
    return agent
}

@MainActor @Test func a3956_needsYouBindsTheActualChoiceToTheVisibleSelectionAndSendsItOnce() async throws {
    try await a3725Scene { scene in
        let watched = await scene.wire.host.subscribed
        let agent = try await a3956Open(scene, page: .needsYou)
        try await scene.send(a959Request("ask", options: [.allowOnce, .deny], choices: [
            ("once", "Run once", .allowOnce), ("no", "No", .deny)
        ]), seq: 2)
        let model = scene.model
        let id = NeedsYouKey.item(agent.hostID, agent.id)
        let action = NeedsYouAction.approval(requestID: "ask", .choice(id: "once", kind: .allowOnce))
        model.refresh()
        model.pickNeedsYou(id)
        try await a923Until("the live choice is wholly visible and armed") {
            scene.dock.root.layoutSubtreeIfNeeded()
            guard let item = model.needsYouFront, item.id == id, let key = item.frontKey,
                  item.follow != nil, item.offers(action, as: item) else { return false }
            return model.needsYouArmed(key, card: item.frontCard)
        }
        let item = try #require(model.needsYouFront)
        let key = try #require(item.frontKey)
        // Opening the pane has its own startup commands. Check every command from the first click.
        let before = await scene.wire.host.commands.count
        try #require(model.perform(action, for: item))
        model.pickNeedsYou("another")
        try await a923Until("leaving before dispatch cancelled the send") { !model.needsYouAnswer(key).sending }
        #expect(await scene.wire.requests().isEmpty)

        model.pickNeedsYou(id)
        try await a923Until("reviewed again after returning") {
            scene.dock.root.layoutSubtreeIfNeeded()
            return model.needsYouArmed(key, card: item.frontCard)
        }
        try #require(model.perform(action, for: item))
        #expect(!model.perform(action, for: item))
        try await a923Until("the wire received one choice") { await scene.wire.requests() == ["ask"] }
        let commands = await scene.wire.host.commands.dropFirst(before)
        #expect(commands.count == 1)
        #expect(commands.first?.answerApproval == BNAnswerApproval.with {
            $0.chatID = agent.id
            $0.requestID = "ask"
            $0.choiceID = "once"
            $0.decision = .allowOnce
        })
        #expect(await scene.wire.host.subscribed == watched)
        let view = scene.dashboard.view
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3956-needs-you.png")
    }
}

@MainActor @Test func a3956_agentsCannotAnswerThroughACoverOrAfterReselectingTheSameAgent() async throws {
    try await a3725Scene { scene in
        let agent = try await a3956Open(scene, page: .agents)
        let link = scene.link
        let generation = try #require(await scene.wire.connection.chatActionGeneration)
        @MainActor func request() -> AgentsRequest? {
            link.detail(of: agent, timeZone: .gmt, locale: .current).request
        }
        @MainActor func reviewed() async throws -> AgentsRequest {
            try await a923Until("the live pane request armed in Agents") {
                scene.dock.root.layoutSubtreeIfNeeded()
                guard let drawn = request(), drawn.live?.source.inPane == true else { return false }
                return link.isArmed(drawn, of: agent)
            }
            return try #require(request())
        }
        let first = try await reviewed()
        let deny = try #require(first.buttons.first { $0.answer == .decision(.deny) })
        let before = await scene.wire.host.commands.count
        let cover = NSView(frame: scene.dock.root.bounds)
        scene.dock.root.addSubview(cover)
        #expect(!link.answer(deny, request: first, of: agent, generation: generation))
        cover.removeFromSuperview()
        link.accessCover?.look()
        let drawn = try await reviewed()
        try #require(link.answer(deny, request: drawn, of: agent, generation: generation))
        link.pin(agent.id)
        try await a923Until("reselection cancelled the queued decision") { !link.isSending("ask", of: agent) }
        #expect(await scene.wire.requests().isEmpty)
        let fresh = try await reviewed()
        #expect(!link.answer(deny, request: drawn, of: agent, generation: generation))
        try #require(link.answer(deny, request: fresh, of: agent, generation: generation))
        #expect(!link.answer(deny, request: fresh, of: agent, generation: generation))
        try await a923Until("the reviewed denial reached the host once") { await scene.wire.requests() == ["ask"] }
        let commands = await scene.wire.host.commands.dropFirst(before)
        #expect(commands.count == 1)
        #expect(commands.first?.answerApproval == BNAnswerApproval.with {
            $0.chatID = agent.id
            $0.requestID = "ask"
            $0.decision = .deny
        })
        #expect(await scene.wire.host.subscribed.filter { $0 == "session:c-ask" }.count == 1)
        let view = scene.dashboard.view
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3956-agents.png")
    }
}

@MainActor @Test func a3956_aNewSequenceLagResetAndHandoffEachRetireTheOriginalQuestion() async throws {
    try await a3725Scene { scene in
        let agent = try await a3956Open(scene, page: .agents)
        let chat = scene.chat
        let generation = try #require(await scene.wire.connection.chatActionGeneration)
        @MainActor func displayed() throws -> AgentsFollow { try #require(AgentsFollow(agent, in: chat, pane: true)) }
        @MainActor func send(_ source: AgentsFollow) -> Task<Void, any Error>? {
            source.enqueue(.decision(.allowOnce), generation: generation, for: agent, in: chat) { true }
        }
        let first = try displayed()
        let question = a959Request("ask", options: [.allowOnce, .deny])
        try await scene.send(question, seq: 2)
        let next = try displayed()
        #expect(first.row == next.row)
        #expect(send(first) == nil)
        let call = try #require(send(next))
        chat.noteCatchingUp(agent.id, true, from: agent.hostID)
        chat.noteCatchingUp(agent.id, false, from: agent.hostID)
        await #expect(throws: ChatController.Unsent.self) { try await call.value }
        let caughtUp = try displayed()
        let slot = try #require(chat.slots[agent.id])
        let visit = slot.approvalVisit
        await scene.wire.host.resetSession(scene.record)
        try await a923Until("the pane received a new reset") { slot.approvalVisit != visit }
        try await scene.send(question, seq: 1)
        try await scene.send(question, seq: 2)
        #expect(send(caughtUp) == nil)
        let restored = try displayed()
        scene.dock.work.show(workspaceID: "w-beta", onHost: agent.hostID)
        scene.dock.refresh()
        try await a923Until("the waiting pane handed its model back") { AgentsFollow(agent, in: chat) != nil }
        #expect(send(restored) == nil)
        DashboardController.openChat(agent, in: scene.dock.dock.controller)
        scene.dock.refresh()
        try await a923Until("the same question returned to a pane") { AgentsFollow(agent, in: chat, pane: true) != nil }
        #expect(send(restored) == nil)
        #expect(await scene.wire.requests().isEmpty)
    }
}

@MainActor @Test func a3956_replacedHostStaleGenerationAndConflictingOptionsNeverDispatch() async throws {
    try await a3725Scene { scene in
        let agent = try await a3956Open(scene, page: .agents)
        let chat = scene.chat
        let generation = try #require(await scene.wire.connection.chatActionGeneration)
        let first = try #require(AgentsFollow(agent, in: chat, pane: true))
        let stale = first.enqueue(.decision(.deny), generation: generation - 1, for: agent, in: chat) { true }
        let old = try #require(stale)
        await #expect(throws: ChatController.Unsent.self) { try await old.value }
        scene.hosts[0].work.workspaces[0].createdMs += 1
        #expect(first.enqueue(.decision(.deny), generation: generation, for: agent, in: chat) { true } == nil)
        scene.hosts[0].work.workspaces[0].createdMs -= 1
        scene.hosts[0].work.chats[0].pendingApprovals = 0
        #expect(AgentsFollow(agent, in: chat, pane: true) == nil)
        scene.hosts[0].work.chats[0].pendingApprovals = 1
        let other = try await A929Host()
        defer { Task { await other.stop() } }
        let connection = chat.connection
        let replacement = other.connection
        let queued = first.enqueue(.decision(.allowOnce), generation: generation, for: agent, in: chat) { true }
        let call = try #require(queued)
        chat.connection = { _ in replacement }
        await #expect(throws: ChatController.Unsent.self) { try await call.value }
        #expect(AgentsFollow(agent, in: chat, pane: true) == nil)
        chat.connection = connection
        try await scene.send(a959Request("ask", options: [.allowOnce]), seq: 2)
        #expect(AgentsFollow(agent, in: chat, pane: true) == nil)
        try await scene.send(a959Request("ask", options: [.allowOnce, .deny], choices: [("yes", "Yes", .allowOnce)]), seq: 3)
        #expect(AgentsFollow(agent, in: chat, pane: true) == nil)
        try await scene.send(a959Request("ask", cut: true), seq: 4)
        let cut = try #require(AgentsFollow(agent, in: chat, pane: true))
        #expect(cut.enqueue(.decision(.allowOnce), generation: generation, for: agent, in: chat) { true } == nil)
        #expect(await scene.wire.requests().isEmpty)
        #expect(await other.requests().isEmpty)
    }
}

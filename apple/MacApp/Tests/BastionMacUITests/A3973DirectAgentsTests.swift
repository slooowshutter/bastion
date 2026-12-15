import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3973_directReviewRequiresTheSelectedPaneAndStillWaitsForItsTurn() async throws {
    try await a3725Scene { scene in
        let agent = try scene.agent
        let link = AgentsLink(chat: scene.chat)
        link.appeared()
        let visible = CGRect(x: 0, y: 0, width: 400, height: 400)
        link.saw(visible.insetBy(dx: 10, dy: 10), in: visible)
        @MainActor func current() -> AgentsRequest? {
            link.detail(of: agent, timeZone: .gmt, locale: .current).request
        }
        #expect(current() == nil)
        DashboardController.openChat(agent, in: scene.dock.dock.controller)
        scene.dock.refresh()
        try await a923Until("a direct review of the selected chat") {
            guard let request = current() else { return false }
            return link.isArmed(request, of: agent)
        }
        let request = try #require(current())
        let deny = try #require(request.buttons.first { $0.answer == .decision(.deny) })
        let generation = try #require(await scene.wire.connection.chatActionGeneration)
        #expect(!link.answer(deny, request: request, of: agent, generation: generation + 1))
        // Same chat and command, but a link attached later has no owning presentation.
        let other = AgentsLink()
        other.chat = scene.chat
        other.appeared()
        #expect(other.detail(of: agent, timeZone: .gmt, locale: .current).request == nil)

        try #require(link.answer(deny, request: request, of: agent))
        #expect(!link.answer(deny, request: request, of: agent))
        link.disappeared()
        try await a923Until("leaving before dispatch withdrew the direct command") {
            !link.isSending(request.requestID, of: agent)
        }
        #expect(await scene.wire.requests().isEmpty)
        #expect(!link.answer(deny, request: request, of: agent))
        scene.hosts[0].work.chats[0].pendingApprovals = 2
        link.appeared()
        #expect(AgentsFollow(selected: agent, in: scene.chat) == nil)
        #expect(current() == nil)
    }
}

@MainActor @Test func a3973_reselectingTheSameChatAndReplacingTheControllerRetireItsApproval() async throws {
    try await a3725Scene { scene in
        let agent = try scene.agent
        let chat = scene.chat
        DashboardController.openChat(agent, in: scene.dock.dock.controller)
        scene.dock.refresh()
        try await a923Until("selected chat is current") { AgentsFollow(selected: agent, in: chat) != nil }
        let source = try #require(AgentsFollow(selected: agent, in: chat))
        let generation = try #require(await scene.wire.connection.chatActionGeneration)
        let call = try #require(source.enqueue(.decision(.deny), generation: generation, for: agent, in: chat) { true })
        chat.select(agent.id, inWorkspace: agent.workspaceID)
        await #expect(throws: ChatController.Unsent.self) { try await call.value }
        let selected = try #require(AgentsFollow(selected: agent, in: chat))
        #expect(selected != source)
        let owner = scene.dock.dock.controller
        let pending = try #require(selected.enqueue(.decision(.deny), generation: generation, for: agent, in: chat) { true })
        owner.chat = nil
        defer { owner.chat = chat }
        #expect(AgentsFollow(selected: agent, in: chat) == nil)
        await #expect(throws: ChatController.Unsent.self) { try await pending.value }
        #expect(await scene.wire.requests().isEmpty)
    }
}

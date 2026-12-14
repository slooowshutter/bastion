import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a3733Pane(_ scene: A3725Scene, agent: DashboardAgent) async throws -> ChatModel {
    DashboardController.openChat(agent, in: scene.dock.dock.controller)
    scene.dock.refresh()
    try await a923Until("the original model in its tab") { scene.chat.slots[agent.id]?.model?.state.approvals.count == 1 }
    return try #require(scene.chat.slots[agent.id]?.model)
}

@MainActor private func a3733Leave(_ scene: A3725Scene, agent: DashboardAgent) async throws -> FollowedChat {
    scene.dock.work.show(workspaceID: "w-beta", onHost: agent.hostID)
    scene.dock.refresh()
    let key = ChatKey(hostID: agent.hostID, chatID: agent.id)
    try await a923Until("the waiting tab returned to the background") {
        scene.chat.slots[agent.id] == nil && scene.chat.follows.chats[key] != nil
    }
    return try #require(scene.chat.follows.chats[key])
}

@MainActor @Test func a3733_aPaneFromThePreviousPairingCannotSupplyAFreshLookingApproval() async throws {
    try await a3725Scene { scene in
        let agent = try scene.agent
        let first = try #require(AgentsFollow(agent, in: scene.chat))
        let pane = try await a3733Pane(scene, agent: agent)
        let other = try await A929Host()
        defer { Task { await other.stop() } }
        let connection = other.connection
        let generation = try #require(await connection.chatActionGeneration)
        scene.chat.connection = { _ in connection }
        let adopted = try await a3733Leave(scene, agent: agent)
        #expect(adopted.model === pane && adopted.connection === connection)
        #expect(!pane.holdsCurrentApproval(on: connection))
        #expect(AgentsFollow(agent, in: scene.chat) == nil)
        #expect(first.enqueue(.decision(.allowOnce), generation: generation, for: agent, in: scene.chat) { true } == nil)
        #expect(await scene.wire.requests().isEmpty)
        #expect(await other.requests().isEmpty)
    }
}

@MainActor @Test func a3733_aRelabeledQuestionStaysInertThroughPaneTransfersUntilAFreshReset() async throws {
    try await a3725Scene { scene in
        let agent = try scene.agent
        let first = try #require(AgentsFollow(agent, in: scene.chat))
        let pane = try await a3733Pane(scene, agent: agent)
        let connection = scene.wire.connection
        #expect(pane.holdsCurrentApproval(on: connection))
        scene.hosts[0].work.chats[0].nativeSessionID = "another-session"
        var host = BNHostMessage()
        host.hostEvent.event = .chatUpserted(scene.record)
        scene.chat.receive(host, from: agent.hostID)
        #expect(!pane.holdsCurrentApproval(on: connection))
        let adopted = try await a3733Leave(scene, agent: agent)
        #expect(adopted.model === pane && adopted.model.state.approvals.count == 1)
        #expect(AgentsFollow(agent, in: scene.chat) == nil)

        await scene.wire.host.resetSession(scene.record)
        try await scene.send(a959Request("ask", input: #"{"command":"swift build"}"#, options: [.allowOnce, .deny]), seq: 1)
        try await a923Until("the fresh question arrived") { pane.holdsCurrentApproval(on: connection) }
        let fresh = try #require(AgentsFollow(agent, in: scene.chat))
        #expect(first != fresh && fresh.row.summary.box == "swift build")
        let generation = try #require(await connection.chatActionGeneration)
        #expect(first.enqueue(.decision(.allowOnce), generation: generation, for: agent, in: scene.chat) { true } == nil)
        let answer = fresh.enqueue(.decision(.deny), generation: generation, for: agent, in: scene.chat) { true }
        let call = try #require(answer)
        try await call.value
        #expect(await scene.wire.requests() == ["ask"])
        #expect(await scene.wire.host.subscribed.filter { $0 == "session:c-ask" }.count == 1)
    }
}

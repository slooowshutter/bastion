import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// The check of the wave 2 work (25 Nov 2026): an older engine, borrowed
// efforts, a changed entry, and "Check again" that said nothing.

/// The Codex chat of the samples on the account that a new Codex chat of its
/// workspace would get: the chat whose own list the "+" menu reads.
@MainActor
func codexChatOnTheNewChatAccount(_ window: FixtureDock) throws {
    let codex = try #require(AgentSamples.agents.first { $0.agentID == "codex" })
    let account = AgentChoices.account(forNewChat: codex, accounts: window.chat.accounts(ofWorkspace: AgentSamples.workspaceID, onHost: Fixture.workHostID))
    var hosts = window.chat.hosts()
    for index in hosts.indices {
        for chat in hosts[index].work.chats.indices where hosts[index].work.chats[chat].chatID == AgentSamples.codexChat.chatID {
            hosts[index].work.chats[chat].account = account
        }
    }
    let fixed = hosts
    window.chat.hosts = { fixed }
}

@MainActor @Test func dyn_anOlderEngineThatKnowsNoEntryListLeavesDefaultAndKeepsCodexModels() async throws {
    // An engine of before today knows no `agent_id`: it looks for a chat with an empty ID.
    let window = try FixtureDock.chat(agents: true)
    let host = try await A929Host()
    await host.host.set { command in
        guard case .listModels(let list)? = command.body else { return nil }
        return list.chatID.isEmpty ? a35Error(.notFound, "no chat with the ID ") : .models(AgentSamples.models)
    }
    window.connect(host.connection)
    try codexChatOnTheNewChatAccount(window)
    let chat = window.chat
    var notices: [String] = []
    chat.notice = { notices.append($0) }
    chat.part5.agentLists = ModelLists()
    chat.part5.modelLists = [:]
    chat.askFreshModels(inWorkspace: AgentSamples.workspaceID, onHost: Fixture.workHostID)
    try await a35Until("Claude Code's list settled") { chat.part5.agentLists.list(host: Fixture.workHostID, agent: "claude") != nil }
    #expect(chat.part5.agentLists.list(host: Fixture.workHostID, agent: "claude") == ModelChoices.defaultOnly, "Default alone")
    // Codex keeps its models in the "+" menu: its chat's own list is asked again.
    try await a35Until("Codex's models") {
        chat.freshModelChoices(inWorkspace: AgentSamples.workspaceID, onHost: Fixture.workHostID).contains { $0.agent == "codex" && $0.model == "gpt-6-astra" }
    }
    #expect(notices.isEmpty, "no error")
    await host.stop()
}

@MainActor @Test func dyn_aChatWithNoListOfItsOwnBorrowsNoEfforts() throws {
    let window = try FixtureDock.chat(agents: true)
    let codex = AgentSamples.codexChat
    window.chat.part5.modelLists = [:]
    window.chat.setModelList(AgentSamples.models, ofAgent: "codex", onHost: Fixture.workHostID)
    let shown = ShownChat(hostID: Fixture.workHostID, workspaceID: codex.workspaceID, chatID: codex.chatID)
    guard case .loaded(let list)? = window.chat.modelList(of: shown, record: codex) else {
        Issue.record("the entry's list names the models")
        return
    }
    #expect(list.models == AgentSamples.models.models)
    #expect(list.efforts.isEmpty, "the efforts of the entry's list are of another model")
    // Claude Code's efforts are the same for each model: they stay.
    let claude = ShownChat(hostID: Fixture.workHostID, workspaceID: Fixture.chatWorkspaceID, chatID: Fixture.chatIDs[0])
    var record = BNChat()
    record.chatID = claude.chatID
    record.agent = "claude"
    guard case .loaded(let claudeList)? = window.chat.modelList(of: claude, record: record) else {
        Issue.record("Claude Code's list")
        return
    }
    #expect(claudeList.efforts == AgentSamples.claudeModels.efforts)
}

@MainActor @Test func dyn_aChangedOrRemovedEntryIsAskedForItsListAgain() throws {
    let window = try FixtureDock.chat(agents: true)
    let chat = window.chat
    chat.setModelList(AgentSamples.models, ofAgent: "codex", onHost: Fixture.workHostID)
    func receive(_ event: BNHostEvent.OneOf_Event) {
        var message = BNHostMessage()
        message.hostEvent.event = event
        chat.receive(message, from: Fixture.workHostID)
    }
    var codex = try #require(AgentSamples.agents.first { $0.agentID == "codex" })
    codex.modelProvider.provider = "local"
    receive(.agentUpserted(codex))
    #expect(chat.part5.agentLists.list(host: Fixture.workHostID, agent: "codex") == nil, "edited: asked again")
    #expect(chat.part5.agentLists.list(host: Fixture.workHostID, agent: "claude") != nil, "another entry keeps its list")
    var removed = BNRemoved()
    removed.id = "claude"
    receive(.agentRemoved(removed))
    #expect(chat.part5.agentLists.list(host: Fixture.workHostID, agent: "claude") == nil, "removed")
}

@MainActor @Test func dyn_checkAgainThatFailsTellsTheOwner() async throws {
    var snapshot = BNHostSnapshot()
    snapshot.agents = AgentSamples.agents
    let refuse: @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? = { command in
        guard case .checkAgent = command.body else { return nil }
        return a35Error(.internal, "the check failed")
    }
    try await withFixApp(snapshot: snapshot, answer: refuse) { app, _ in
        try await a35Until("the registry came") { !app.chat.agents(onHost: "rec-box").isEmpty }
        // The owner clicks "Check again" under Codex's line: its failure shows.
        app.chat.send(AgentMenuAction.line(agentID: "codex", .checkAgain), hostID: "rec-box", workspaceID: "")
        try await a35Until("the owner is told") { app.lastNotice?.contains("the check failed") == true }
    }
}

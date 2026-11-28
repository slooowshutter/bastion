import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a722_codexChoiceAndSavedDefaultCreateFreshChatsWithoutChangingClaude() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { _ in FixtureDialer() }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("fixture connected") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let record = FixtureHost.recordID
    let workspace = PhoneSample.chatWorkspace.id
    let original = try #require(model.hosts.first?.work.chats.first)
    let offered = try await model.choices(ofChat: original.chatID, on: record)
    #expect(offered.newChatModels.contains { $0.agent == "claude" && $0.model == "opus" })
    #expect(offered.newChatModels.contains { $0.agent == "codex" && $0.model.isEmpty })
    let choice = NewChatModel(agent: "codex", model: "gpt-test", name: "GPT Test", agentName: "Codex")
    let suite = "a722-model-\(UUID().uuidString)"
    let preferences = try #require(UserDefaults(suiteName: suite))
    defer { preferences.removePersistentDomain(forName: suite) }
    model.loadModelPreferences(preferences)
    model.saveDefaultModel(choice)
    model.defaultNewChatModel = nil
    model.loadModelPreferences(preferences)
    #expect(model.defaultNewChatModel == choice)
    do {
        try await model.newChat(inWorkspace: workspace, on: record)
        let made = try #require(model.chat?.chatID)
        await phoneEventually("Codex chat listed") { model.hosts.first?.work.chats.contains { $0.chatID == made && $0.agent == "codex" && $0.model == "gpt-test" } == true }
        #expect(made != original.chatID)
        #expect(model.hosts.first?.work.chats.first { $0.chatID == original.chatID } == original)
        await phoneEventually("new chat stream caught up") { model.chat?.state.chat.chatID == made && model.chatCatchingUp == false }
        #expect(model.chat?.state.entries.isEmpty == true)
        let discovered = try await model.choices(ofChat: made, on: record)
        #expect(discovered.newChatModels.contains { $0.agent == "codex" && !$0.model.isEmpty })
        let claude = NewChatModel(agent: "claude", model: "sonnet", name: "Sonnet", agentName: "Claude Code")
        let actions = PhoneRoot.chatActions(of: model, recordID: record, workspaceID: workspace, back: {}, openTerminal: {})
        try await actions.startModelChat(claude)
        let next = try #require(model.chat?.chatID)
        #expect(next != made)
        await phoneEventually("explicit choice wins over saved Codex default") {
            model.hosts.first?.work.chats.contains { $0.chatID == next && $0.agent == "claude" && $0.model == "sonnet" } == true
        }
    } catch {
        await model.stop()
        throw error
    }
    await model.stop()
}

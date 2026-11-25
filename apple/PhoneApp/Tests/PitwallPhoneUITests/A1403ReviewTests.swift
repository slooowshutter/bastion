import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Card A1403, after the review of part 14: what a new chat of each kind gets
// on the fixture host (CONTRACTS-5.md 3.6 and 13.1), and the sections
// "Continue with <name>" of the model menu from what the phone loads on the
// real path, before and after a change.

private let a1403r_record = FixtureHost.recordID

/// A phone on the fixture host, ready, with `chatID` on screen.
@MainActor private func a1403r_phone(watching chatID: String) async throws -> (model: PhoneModel, temp: PhoneTempFolder) {
    let temp = try PhoneTempFolder().make()
    let folder = try FixtureHost.folder(in: temp.url)
    let world = FixtureWorld()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer(world: world) }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("the fixture is ready") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    model.watchChat(chatID, on: a1403r_record)
    await phoneEventually("the chat is on screen") { model.chat?.state.chat.chatID == chatID && model.chatCatchingUp == false }
    return (model, temp)
}

@Test func a1403_aNewChatOfEachKindGetsItsOwnCapabilitiesAndAccount() async throws {
    let world = FixtureWorld()
    let workspace = "ws-admin"
    func made(_ agent: String) async -> PWChat? { await world.createChat(in: workspace, agent: agent, now: Date())?.chat }

    let openCode = try #require(await made("opencode"))
    #expect(openCode.capabilities == ["model_list"] && openCode.account == "a", "an ACP agent: no effort, no account menu, no limits")
    let codex = try #require(await made("codex"))
    #expect(codex.capabilities == AgentSamples.codexChat.capabilities && codex.account == "a")
    let local = try #require(await made("codex-local"))
    #expect(!local.capabilities.contains("account") && !local.capabilities.contains("limits") && local.capabilities.contains("model_list"))
    #expect(local.account == "provider:local", "the login of a model provider is the provider's")
    let claude = try #require(await made("claude"))
    #expect(claude.capabilities == FixtureContent.claudeCapabilities && claude.account.isEmpty)
}

@MainActor @Test func a1403_theMenuOfAChatContinuesWithTheOtherAgentBeforeAndAfterAChange() async throws {
    let workspace = "ws-admin"
    let chatID = FixtureContent.chatID(ofWorkspace: workspace)
    let (model, temp) = try await a1403r_phone(watching: chatID)
    defer { temp.remove() }
    do {
        let actions = PhoneRoot.chatActions(of: model, recordID: a1403r_record, workspaceID: workspace, back: {}, openTerminal: {})
        func sections() async throws -> [String] {
            let values = try #require(PhoneRoot.chatValues(of: model, recordID: a1403r_record, workspaceID: workspace))
            let choices = try await actions.choices(chatID)
            return ChatScreen.continueGroups(choices, values: values).map { ChatScreen.continueHeading($0.first?.agentName ?? "") }
        }
        // The fixture's registry: Claude Code and Codex.
        #expect(try await sections() == ["Continue with Codex"])

        let codexDefault = NewChatModel(agent: "codex", model: "", name: "Default", agentName: "Codex")
        try await actions.switchAgent(chatID, codexDefault)
        await phoneEventually("the chat goes on with Codex") {
            PhoneRoot.chatValues(of: model, recordID: a1403r_record, workspaceID: workspace)?.agentID == "codex"
        }
        // The menu loads again for the agent of now: it offers Claude Code.
        #expect(try await sections() == ["Continue with Claude Code"])
    } catch {
        await model.stop()
        throw error
    }
    await model.stop()
}

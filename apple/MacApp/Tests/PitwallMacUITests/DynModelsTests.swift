import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// The apps take every model list from the host (25 Nov 2026): a Claude chat
// asks `list_models` as any other, an older engine leaves "Default" alone,
// the new-chat menu and Settings ask an entry's own list (`agent_id`), and a
// new chat never drops a model that the host gave.

/// The fixture window joined to a host in memory that answers `list_models`
/// with `answer`.
@MainActor
private final class DynBench {
    let window: FixtureDock
    let host: A929Host

    init(agents: Bool = true, answer: @escaping @Sendable (PWListModels) -> PWCommandResult.OneOf_Result) async throws {
        window = try FixtureDock.chat(agents: agents)
        host = try await A929Host()
        await host.host.set { command in
            guard case .listModels(let list)? = command.body else { return nil }
            return answer(list)
        }
        window.connect(host.connection)
    }

    var chat: ChatController { window.chat }

    func asked() async -> [PWListModels] {
        await host.host.commands.compactMap { if case .listModels(let list)? = $0.body { list } else { nil } }
    }
}

private let claudeChat = ShownChat(hostID: Fixture.workHostID, workspaceID: Fixture.chatWorkspaceID, chatID: Fixture.chatIDs[0])

@MainActor @Test func dyn_aClaudeChatTakesTheHostsListAndAnOlderEngineLeavesDefaultAlone() async throws {
    let bench = try await DynBench(agents: false) { _ in .models(AgentSamples.claudeModels) }
    var notices: [String] = []
    bench.chat.notice = { notices.append($0) }
    bench.chat.part5.agentLists = ModelLists()
    bench.chat.askModels(claudeChat, model: "opus")
    try await a35Until("the list came") { bench.chat.part5.modelLists[claudeChat.chatID]?.state == .loaded(AgentSamples.claudeModels) }
    #expect(await bench.asked().map(\.chatID).filter { !$0.isEmpty } == [claudeChat.chatID], "an entry's own list may come first (asked early)")
    #expect(bench.chat.part5.agentLists.name(of: "opus", agent: "claude", host: Fixture.workHostID) == "Opus 5.5", "kept for names")

    // An engine before 25 Nov 2026 refuses a Claude chat: "Default" alone, no error and no toast.
    await bench.host.host.set { command in
        guard case .listModels? = command.body else { return nil }
        return a35Error(.failedPrecondition, "a chat of kind claude has no list")
    }
    bench.chat.askModels(claudeChat, model: "opus")
    try await a35Until("the refusal came") { bench.chat.part5.modelLists[claudeChat.chatID]?.state == .loaded(ModelChoices.defaultOnly) }
    #expect(notices.isEmpty)
    await bench.host.stop()
}

@MainActor @Test func dyn_theNewChatMenuAsksEachEntryForItsOwnList() async throws {
    let bench = try await DynBench { list in .models(AgentSamples.models(ofAgent: list.agentID)) }
    try codexChatOnTheNewChatAccount(bench.window)
    bench.chat.part5.agentLists = ModelLists()
    bench.chat.part5.modelLists = [:]
    bench.chat.askFreshModels(inWorkspace: AgentSamples.workspaceID, onHost: Fixture.workHostID)
    try await a35Until("both lists came") {
        bench.chat.part5.agentLists.list(host: Fixture.workHostID, agent: "claude") != nil
            && bench.chat.part5.agentLists.list(host: Fixture.workHostID, agent: "codex") != nil
    }
    try await a35Until("both answered") { await bench.asked().count == 2 }
    // Claude Code and Codex only: an ACP entry lists its models inside a chat, a provider's are in the registry.
    // Codex has a chat of the account a new chat would get: that chat's own list is asked (an older engine has
    // no entry lists).
    #expect(await Set(bench.asked().map { $0.chatID.isEmpty ? $0.agentID : "chat " + $0.chatID }) == ["claude", "chat \(AgentSamples.codexChat.chatID)"])
    let claude = bench.chat.freshModelChoices(inWorkspace: AgentSamples.workspaceID, onHost: Fixture.workHostID).filter { $0.agent == "claude" }
    #expect(claude.map(\.model) == ["", "fable", "opus", "sonnet", "haiku"])
    // Asked once: an open menu does not ask again for a list it has.
    bench.chat.askFreshModels(inWorkspace: AgentSamples.workspaceID, onHost: Fixture.workHostID)
    #expect(await bench.asked().count == 2)
    await bench.host.stop()
}

@MainActor @Test func dyn_aNewChatNeverDropsAModelTheHostGave() async throws {
    let suite = "dyn-new-chat-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let bench = try await DynBench(agents: false) { _ in .models(AgentSamples.claudeModels) }
    let settings = ChatSettings(defaults: defaults)
    bench.chat.chatSettings = settings
    // The host lists a model that this app never heard of.
    var newer = AgentSamples.claudeModels
    var fable = PWModelChoice()
    fable.id = "fable-6"
    fable.name = "Fable 6"
    newer.models.append(fable)
    bench.chat.setModelList(newer, ofAgent: "claude", onHost: Fixture.workHostID)
    bench.chat.render()
    #expect(settings.set(.model, to: "fable-6") && settings.set(.effort, to: "max"))
    #expect(bench.chat.newChatChoices(agent: "claude", onHost: Fixture.workHostID) == ("fable-6", "max"))
    // No list of this host yet: the saved model came from a host's list and goes as it is.
    bench.chat.part5.agentLists = ModelLists()
    #expect(bench.chat.newChatChoices(agent: "claude", onHost: Fixture.workHostID) == ("fable-6", "max"))
    // A list that lacks it: the agent starts with its default.
    bench.chat.setModelList(AgentSamples.claudeModels, ofAgent: "claude", onHost: Fixture.workHostID)
    #expect(bench.chat.newChatChoices(agent: "claude", onHost: Fixture.workHostID) == ("", "max"))
    #expect(bench.chat.newChatChoices(agent: "", onHost: Fixture.workHostID) == ("", "max"), "a host with no registry: Claude Code")
    await bench.host.stop()
}

@MainActor @Test func dyn_settingsOffersTheFirstConnectedMachinesListsOrAsksToConnectOne() async throws {
    let suite = "dyn-settings-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let bench = try await DynBench { list in .models(AgentSamples.models(ofAgent: list.agentID)) }
    let settings = ChatSettings(defaults: defaults)
    #expect(settings.set(.model, to: "opus") == false, "no machine yet: nothing to choose from")
    bench.chat.chatSettings = settings
    bench.chat.isReady = { _ in false }
    bench.chat.render()
    #expect(settings.modelCatalog == nil && settings.modelChoices.map(\.value) == [""], "Connect a machine to choose")

    bench.chat.isReady = { _ in true }
    bench.chat.part5.agentLists = ModelLists()
    bench.chat.render()
    #expect(settings.modelCatalog?.filter { $0.agent == "claude" }.map(\.model) == [""], "no list yet: the default alone")
    // The row shows: Claude Code's entry is asked for its own list, then its models are offered.
    settings.wantsModels?()
    try await a35Until("Claude Code's list came") { bench.chat.part5.agentLists.list(host: Fixture.workHostID, agent: "claude") != nil }
    #expect(await bench.asked().map(\.agentID) == ["claude"])
    bench.chat.render()
    #expect(settings.set(.model, to: "opus") && settings.set(.effort, to: "xhigh"))
    #expect(settings.modelChoices.contains { $0.value == "opus" && $0.label == "Opus 5.5" })
    #expect(settings.effortChoices.map(\.label) == ["The agent's default", "Low", "Medium", "High", "Extra high", "Max"])

    // Gone again: the saved choice stays, and shows.
    bench.chat.isReady = { _ in false }
    bench.chat.render()
    #expect(settings.modelCatalog == nil && settings.newChatModel == "opus")
    #expect(settings.modelChoices.last?.label == "Opus 5.5")
    await bench.host.stop()
}

@MainActor @Test func dyn_aShownChatAsksItsAgentsListOncePerConnection() async throws {
    let bench = try await DynBench(agents: false) { _ in .models(AgentSamples.claudeModels) }
    bench.chat.part5.agentLists = ModelLists()
    bench.chat.part5.listsAsked = []
    bench.chat.part5.modelLists = [:]
    let before = await bench.asked().count
    // The Claude chat on the screen reads "opus" until a list names it: Claude Code's own list is asked, once.
    bench.chat.renderPane()
    try await a35Until("Claude Code's list came") { bench.chat.part5.agentLists.list(host: Fixture.workHostID, agent: "claude") != nil }
    bench.chat.renderPane()
    let asked = await bench.asked().dropFirst(before)
    #expect(asked.map(\.agentID) == ["claude"] && asked.allSatisfy { $0.chatID.isEmpty })
    let composer = try #require(bench.chat.slots[claudeChat.chatID]?.pane.composer.model)
    #expect(composer.modelLabel == ModelChoices.label(modelID: composer.modelID, list: AgentSamples.claudeModels), "named by the list")

    // The host connects again: the names stay, with no blink, and the shown chat asks once more.
    bench.chat.reconnected(Fixture.workHostID)
    #expect(bench.chat.part5.agentLists.name(of: "opus", agent: "claude", host: Fixture.workHostID) == "Opus 5.5")
    bench.chat.renderPane()
    #expect(bench.chat.slots[claudeChat.chatID]?.pane.composer.model.modelLabel == composer.modelLabel, "the name stays while it is asked")
    try await a35Until("asked again") { await bench.asked().dropFirst(before).count == 2 }
    try await a35Until("the new list came") { bench.chat.part5.agentLists.isFresh(host: Fixture.workHostID, agent: "claude") }
    bench.chat.renderPane()
    #expect(await bench.asked().dropFirst(before).count == 2, "once for this connection")
    await bench.host.stop()
}

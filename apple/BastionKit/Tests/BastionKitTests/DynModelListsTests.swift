import Foundation
import Testing

@testable import BastionKit

// The apps take their model lists and agent names from the host (25 Nov
// 2026): one table of agent kinds, the host's Claude list read as the app's
// own list read, and the last list of each agent kept for names.

@Test func dyn_theKindsTableNamesEachKind() {
    #expect(AgentKinds.ids == ["claude", "codex", "acp"])
    #expect(AgentKinds.id(.claude) == "claude" && AgentKinds.id(.codex) == "codex" && AgentKinds.id(.acp) == "acp" && AgentKinds.id(.unspecified) == "")
    #expect(AgentKinds.orClaude("") == "claude" && AgentKinds.orClaude("codex") == "codex")
    // The registry's name wins; an entry with none takes its row's.
    #expect(AgentSamples.agents.map(AgentKinds.name(of:)) == ["Claude Code", "Codex", "OpenCode", "Codex local", "Gemini CLI"])
    var unnamed = BNAgent()
    unnamed.agentID = "x"
    unnamed.kind = .acp
    #expect(AgentKinds.name(of: unnamed) == "ACP agent")
    unnamed.flavor = "opencode"
    #expect(AgentKinds.name(of: unnamed) == "OpenCode")
    unnamed.kind = .unspecified
    #expect(AgentKinds.name(of: unnamed) == "x", "a kind this build does not know")
    #expect(AgentKinds.name(ofAgent: "", in: []) == "Claude Code")
    #expect(AgentKinds.name(ofAgent: "opencode", in: []) == "OpenCode" && AgentKinds.name(ofAgent: "mine", in: []) == "mine")
    #expect(AgentKinds.name(ofAgent: "gemini", in: AgentSamples.agents) == "Gemini CLI")
    #expect(["claude", "", "codex", "acp", "other"].map(AgentKinds.name(ofKind:)) == ["Claude Code", "Claude Code", "Codex", "ACP agent", "other"])
    // The lists that the table replaced, unchanged.
    // 1 Dec 2026 (TODO 112.2): Antigravity is the fourth built-in entry.
    #expect(AgentChoices.builtInIDs == ["claude", "codex", "opencode", "antigravity"])
    #expect(
        AgentInstall.commands == [
            "codex": "npm install -g @openai/codex", "opencode": "curl -fsSL https://opencode.ai/install | bash",
            "claude": "curl -fsSL https://claude.ai/install.sh | bash",
            "antigravity": "curl -fsSL https://antigravity.google/cli/install.sh | bash",
        ])
    var draft = AgentDraft()
    draft.command = "opencode acp"
    #expect(draft.flavor == "opencode" && draft.canHaveProvider)
    draft.kind = .codex
    #expect(draft.flavor == "" && draft.canHaveProvider)
    draft.kind = .claude
    #expect(!draft.canHaveProvider)
}

@Test func dyn_theHostsClaudeListReadsAsTheAppsOwnDid() {
    let choices = ModelChoices.models(AgentSamples.claudeModels, current: "opus")
    #expect(choices.map(\.id) == ["", "fable", "opus", "sonnet", "haiku"], "the list's own Default is the picker's Default, once")
    #expect(choices.map(\.name) == ["Default", "Fable 5.2", "Opus 5.5", "Sonnet 5.5", "Haiku 5.5"])
    #expect(choices.map(\.note) == ["The model of your Claude settings", "For the hardest work", "Deep work", "Everyday work", "Fast and light"])
    #expect(ModelChoices.models(AgentSamples.claudeModels, current: "fable-6").last == AgentChoice(id: "fable-6", name: "fable-6", note: ModelChoices.notListed))
    // A list with no model of its own setting: Default names the default model, as before.
    #expect(ModelChoices.models(AgentSamples.models, current: "").first == AgentChoice(id: "", name: "Default", note: "GPT-6-Astra"))
    #expect(ModelChoices.label(modelID: "sonnet", list: AgentSamples.claudeModels) == "Sonnet 5.5")
    #expect(ModelChoices.label(modelID: "sonnet", list: nil) == "sonnet", "no list yet: the id as it is")
}

@Test func dyn_anOlderEngineLeavesClaudeWithDefaultAlone() {
    let refused = CommandError(code: .failedPrecondition, message: "a chat of kind claude")
    #expect(ModelChoices.list(after: refused, kind: .claude) == ModelChoices.defaultOnly)
    #expect(ModelChoices.list(after: refused, kind: .codex) == nil, "another agent's refusal shows")
    #expect(ModelChoices.list(after: CommandError(code: .notFound, message: ""), kind: .claude) == nil)
    #expect(ModelChoices.list(after: CancellationError(), kind: .claude) == nil)
    #expect(ModelChoices.models(ModelChoices.defaultOnly, current: "").map(\.name) == ["Default"])
    #expect(ModelChoices.problem(.loaded(ModelChoices.defaultOnly), agentName: "Claude Code") == nil, "no error")
}

@Test func dyn_aNewChatOfClaudeOffersTheHostsList() {
    func claude(_ lists: [String: BNModelList]) -> [String] {
        NewChatModel.choices(agents: AgentSamples.agents, lists: lists).filter { $0.agent == "claude" }.map(\.name)
    }
    #expect(claude(["claude": AgentSamples.claudeModels]) == ["Default", "Fable 5.2", "Opus 5.5", "Sonnet 5.5", "Haiku 5.5"])
    #expect(claude([:]) == ["Default"], "no list yet: the agent's default alone")
}

@Test func dyn_theLastListOfEachAgentNamesItsModels() {
    var lists = ModelLists()
    #expect(lists.list(host: "home", agent: "claude") == nil)
    lists.remember(AgentSamples.claudeModels, host: "home", agent: "")
    lists.remember(AgentSamples.models, host: "home", agent: "codex")
    #expect(lists.list(host: "home", agent: "claude") == AgentSamples.claudeModels, "an empty agent is Claude Code")
    #expect(lists.name(of: "opus", agent: "claude", host: "home") == "Opus 5.5")
    #expect(lists.name(of: "gpt-5.6-sol", agent: "codex", host: "home") == "GPT-5.6-Sol")
    #expect(lists.name(of: "opus", agent: "codex", host: "home") == "opus", "another agent's list")
    #expect(lists.name(of: "opus", agent: "claude", host: "work") == "opus", "another host's list")
    var newer = AgentSamples.claudeModels
    newer.models[2].name = "Opus 6"
    lists.remember(newer, host: "home", agent: "claude")
    #expect(lists.name(of: "opus", agent: "claude", host: "home") == "Opus 6", "the last list wins")
}

@Test func dyn_aHostThatConnectsAgainKeepsItsNamesAndAsksAgain() {
    var lists = ModelLists()
    #expect(!lists.isFresh(host: "home", agent: "claude"), "no list yet")
    lists.remember(AgentSamples.claudeModels, host: "home", agent: "claude")
    lists.remember(AgentSamples.claudeModels, host: "work", agent: "claude")
    lists.markStale(host: "home")
    // The names stay, with no blink, but the list is asked again.
    #expect(lists.name(of: "opus", agent: "claude", host: "home") == "Opus 5.5")
    #expect(!lists.isFresh(host: "home", agent: "") && lists.isFresh(host: "work", agent: "claude"), "only that host")
    lists.remember(AgentSamples.claudeModels, host: "home", agent: "")
    #expect(lists.isFresh(host: "home", agent: "claude"), "the new answer replaces it")
}

// The head of the open steps of a start is the working row's own text: the agent's name in the host's registry.
@Test func dyn_theHeadOfAStartNamesItsAgent() throws {
    func head(agent: String, agents: [BNAgent]) throws -> String {
        var state = try #require(StartStepsSamples.state("collapsed"))
        state.chat.agent = agent
        let rows = ChatRows.make(state, nestedRuns: [], timeZone: .gmt, locale: Locale(identifier: "en_US_POSIX"), agents: agents)
        for row in rows {
            if case .working(let working) = row, working.id == "working", let start = working.start { return start.head }
        }
        return ""
    }
    #expect(try head(agent: "claude", agents: AgentSamples.agents) == "Starting Claude Code")
    #expect(try head(agent: "", agents: AgentSamples.agents) == "Starting Claude Code", "an empty agent is Claude Code")
    #expect(try head(agent: "codex", agents: AgentSamples.agents) == "Starting Codex")
    #expect(try head(agent: "claude", agents: []) == "Starting Claude Code", "a host with no registry: the kinds table")
}

// From the check of wave 2: an entry with a model provider offers the provider's models, never a stored list.
@Test func dyn_aModelProvidersModelsWinOverAStoredList() throws {
    let local = try #require(AgentSamples.agents.first { $0.agentID == "codex-local" })
    let choices = NewChatModel.choices(agents: [local], lists: ["codex-local": AgentSamples.models])
    #expect(choices.map(\.model) == local.modelProvider.models)
}

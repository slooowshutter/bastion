import Testing
@testable import PitwallKit

@Test func a42_newChatModelsDiscoverGPTWithoutInventingModelIDs() {
    var claude = PWAgent()
    claude.agentID = "claude"
    claude.kind = .claude
    claude.name = "Claude Code"
    var codex = PWAgent()
    codex.agentID = "codex"
    codex.kind = .codex
    codex.name = "Codex"
    // Claude Code's models are the host's list too (the fixture's, as the engine gives it).
    let first = NewChatModel.choices(agents: [codex, claude], lists: ["claude": AgentSamples.claudeModels])
    #expect(first.contains { $0.agent == "claude" && $0.model == "opus" })
    #expect(first.filter { $0.agent == "codex" }.map(\.model) == [""])
    var list = PWModelList()
    var offered = PWModelChoice()
    offered.id = "gpt-from-this-account"
    offered.name = "GPT from this account"
    list.models = [offered]
    let loaded = NewChatModel.choices(agents: [claude, codex], lists: ["codex": list])
    #expect(loaded.contains { $0.agent == "codex" && $0.model == offered.id && $0.name == offered.name })
    #expect(Set(loaded.map(\.id)).count == loaded.count)
}

@Test func a42_newChatPreferencePreservesProviderModelPathsAndLegacyClaudeValues() {
    #expect(NewChatModel.selection("opus").agent == "claude")
    #expect(NewChatModel.selection("opus").model == "opus")
    #expect(NewChatModel.selection("codex/").agent == "codex")
    #expect(NewChatModel.selection("codex/").model.isEmpty)
    #expect(NewChatModel.selection("opencode/provider/model").model == "provider/model")
}

@Test func a42_newChatModelsGroupByAgentInTheOrderTheyFirstAppear() {
    func choice(_ agent: String, _ model: String) -> NewChatModel {
        NewChatModel(agent: agent, model: model, name: model, agentName: agent)
    }
    let groups = NewChatModel.byAgent([choice("claude", ""), choice("codex", ""), choice("claude", "opus"), choice("codex", "gpt")])
    #expect(groups.map { $0.map(\.id) } == [["claude/", "claude/opus"], ["codex/", "codex/gpt"]])
    #expect(NewChatModel.byAgent([]).isEmpty)
}

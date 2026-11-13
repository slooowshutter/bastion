import Foundation
import Testing

@testable import PitwallKit

// Acceptance tests of card A40: the rows of the agents sheet and the form of
// an entry. The rules are in the doc comments of `Chat/AgentRegistry.swift`.
// CONTRACTS-5.md 3.1, 17.1 and 18.4.

private func agent(_ id: String) -> PWAgent {
    AgentSamples.agents.first { $0.agentID == id } ?? PWAgent()
}

private func draft(_ change: (inout AgentDraft) -> Void) -> AgentDraft {
    var draft = AgentDraft()
    draft.name = "Amp"
    draft.command = "amp --acp"
    change(&draft)
    return draft
}

@Test func a40_theRowsOfTheRegistry() {
    var chats = [AgentSamples.codexChat, AgentSamples.openCodeChat]
    var local = PWChat()
    local.agent = "codex-local"
    chats += [local, local]
    let rows = AgentRegistry.rows(agents: AgentSamples.agents, statuses: AgentSamples.statuses, chats: chats, hostName: AgentSamples.hostName)
    #expect(rows.map(\.id) == ["claude", "codex", "opencode", "codex-local", "gemini"])
    #expect(rows.map(\.kindText) == ["Claude Code", "Codex", "ACP (OpenCode)", "Codex", "ACP"])
    #expect(rows.map(\.commandText) == ["claude", "codex", "opencode acp", "codex", "gemini --experimental-acp"])
    #expect(rows.map(\.statusText) == [
        "Version 2.1.322", "Version 0.153.4 · tested · not logged in", "Version 1.19.2 · not tested with Pitwall", "Version 0.153.4 · tested", "Not installed",
    ])
    #expect(rows.map(\.statusIsProblem) == [false, true, true, false, true])
    #expect(rows.map(\.isBuiltIn) == [true, true, true, false, false])
    #expect(rows.map(\.chatCount) == [0, 1, 1, 2, 0])
    #expect(rows[1].buttons == [AgentLineButton(title: "Log in…", action: .logIn)], "the buttons of 18.1")
    #expect(rows[4].buttons.map(\.title) == ["Open a terminal on Home Mac", "Check again"])
    #expect(!rows[0].canEdit && !rows[0].canRemove)
    #expect(rows[3].canEdit && !rows[3].canRemove && rows[3].removeTitle == "Used by 2 chats")
    #expect(rows[4].canRemove && rows[4].removeTitle == "Remove")

    var one = rows[3]
    one.chatCount = 1
    #expect(one.removeTitle == "Used by 1 chat")
    #expect(AgentRegistry.statusText(nil, of: agent("codex")) == ("Not checked yet", false))
    var silent = PWAgentStatus()
    silent.found = true
    silent.login = .loggedIn
    #expect(AgentRegistry.statusText(silent, of: agent("codex")) == ("No version · not tested with Pitwall · logged in", true))
    var unknownKind = PWAgent()
    unknownKind.kind = .unspecified
    #expect(AgentRegistry.kindText(unknownKind) == "Unknown kind")
}

@Test func a40_theFormOfAnEntryAndTheEntryItGives() {
    let edited = AgentDraft(agent: agent("codex-local"))
    #expect(edited.agentID == "codex-local" && edited.name == "Codex local" && edited.kind == .codex && edited.command == "codex")
    #expect(edited.provider == "local" && edited.models == "qwen3-coder-next, gpt-oss-120b" && edited.canHaveProvider && edited.problems.isEmpty)
    #expect(edited.agent(existing: AgentSamples.agents) == agent("codex-local"), "a form that is not changed gives the entry back")
    let gemini = AgentDraft(agent: agent("gemini"))
    #expect(gemini.variables == "GEMINI_MODEL=gemini-3-pro" && !gemini.canHaveProvider)

    // A new ACP entry: its ID from its name, its parts, its variables.
    let new = draft {
        $0.name = "  Amp Code! "
        $0.command = "amp  --acp\t--quiet"
        $0.variables = "AMP_LOG=warn\n\nAMP_MODE=fast\nAMP_LOG=info"
    }
    #expect(new.problems.isEmpty && new.flavor == "" && !new.canHaveProvider)
    let made = new.agent(existing: AgentSamples.agents)
    #expect(made.agentID == "amp-code" && made.name == "Amp Code!" && made.kind == .acp && made.command == ["amp", "--acp", "--quiet"] && !made.builtIn)
    #expect(made.env.map(\.name) == ["AMP_LOG", "AMP_MODE"] && made.env.map(\.value) == ["info", "fast"])
    #expect(!made.hasModelProvider)

    // A second OpenCode entry with a provider.
    let open = draft {
        $0.name = "OpenCode work"
        $0.command = "opencode acp"
        $0.provider = "work.gateway"
        $0.models = "work.gateway/qwen3, ,work.gateway/llama\nwork.gateway/big"
    }
    #expect(open.flavor == "opencode" && open.canHaveProvider && open.problems.isEmpty)
    let withProvider = open.agent(existing: AgentSamples.agents)
    #expect(withProvider.flavor == "opencode" && withProvider.modelProvider.provider == "work.gateway")
    #expect(withProvider.modelProvider.models == ["work.gateway/qwen3", "work.gateway/llama", "work.gateway/big"])
}

@Test func a40_whatStopsASave() {
    #expect(draft { $0.name = "  " }.problems == ["Give the agent a name."])
    #expect(draft { $0.name = String(repeating: "n", count: Limits.agentNameMax + 1) }.problems == ["The name is longer than \(Limits.agentNameMax) characters."])
    #expect(draft { $0.name = "Amp\u{07}" }.problems == ["The name has a control character."])
    #expect(draft { $0.command = " " }.problems == ["Write the command of the agent."])
    #expect(draft { $0.command = Array(repeating: "x", count: Limits.agentArgsMax + 1).joined(separator: " ") }.problems == ["The command has more than \(Limits.agentArgsMax) parts."])
    #expect(draft { $0.command = "amp " + String(repeating: "x", count: Limits.agentArgMaxBytes + 1) }.problems == ["A part of the command is longer than \(Limits.agentArgMaxBytes) bytes."])
    #expect(draft { $0.command = "/usr/local/bin/amp" }.problems == ["The command starts with the name of a program, not a path: the host finds the program."])
    #expect(draft { $0.command = "amp --config ~/amp.json" }.problems == ["No part of the command may be a path of the host."])
    #expect(draft { $0.variables = "AMP_LOG" }.problems == ["Line 1 of the variables has no =."])
    #expect(draft { $0.variables = "\n1AMP=x" }.problems == ["1AMP is not a name of a variable."])
    #expect(draft { $0.variables = "=x" }.problems == ["The name of line 1 is not a name of a variable."])
    #expect(draft { $0.variables = "OPENAI_API_KEY=x" }.problems == ["OPENAI_API_KEY looks like a key. Never put a key or a password here."])
    #expect(draft { $0.variables = "db_password=x" }.problems == ["db_password looks like a key. Never put a key or a password here."])
    #expect(draft { $0.variables = "CODEX_HOME=x\nPITWALL_ROOT=y" }.problems == ["CODEX_HOME is set by Pitwall itself.", "PITWALL_ROOT is set by Pitwall itself."])
    #expect(draft { $0.variables = "AMP_DIR=/Users/marc/amp" }.problems == ["The value of AMP_DIR is a path of the host. Pitwall keeps no path in an agent."])
    #expect(draft { $0.variables = "AMP_X=" + String(repeating: "v", count: Limits.agentEnvValueMaxBytes + 1) }.problems == ["The value of AMP_X is longer than \(Limits.agentEnvValueMaxBytes) bytes."])
    #expect(draft { $0.variables = (0...Limits.agentEnvMax).map { "V\($0)=x" }.joined(separator: "\n") }.problems == ["There are more than \(Limits.agentEnvMax) variables."])

    let codex: (inout AgentDraft) -> Void = {
        $0.kind = .codex
        $0.command = "codex"
    }
    #expect(draft { codex(&$0); $0.provider = "local host" ; $0.models = "m" }.problems == ["The ID of the provider has a character that is not a letter, a digit, _, - or ."])
    #expect(draft { codex(&$0); $0.provider = "local" }.problems == ["Name at least one model of the provider."])
    #expect(draft { codex(&$0); $0.models = "qwen3" }.problems == ["Name the provider of these models."])
    #expect(draft { codex(&$0); $0.provider = "local"; $0.models = (0...Limits.agentModelsMax).map { "m\($0)" }.joined(separator: ",") }.problems == ["There are more than \(Limits.agentModelsMax) models."])
    // A provider of a kind that cannot have one is not looked at.
    #expect(draft { $0.provider = "local host" }.problems.isEmpty)
}

@Test func a40_eachSizeAtItsLimitIsAcceptedAndOnePastIsNot() {
    let codex: (inout AgentDraft) -> Void = {
        $0.kind = .codex
        $0.command = "codex"
    }
    // The name, in characters.
    #expect(draft { $0.name = String(repeating: "n", count: Limits.agentNameMax) }.problems.isEmpty)
    #expect(draft { $0.name = String(repeating: "n", count: Limits.agentNameMax + 1) }.problems == ["The name is longer than \(Limits.agentNameMax) characters."])
    // The parts of the command.
    #expect(draft { $0.command = Array(repeating: "x", count: Limits.agentArgsMax).joined(separator: " ") }.problems.isEmpty)
    #expect(draft { $0.command = Array(repeating: "x", count: Limits.agentArgsMax + 1).joined(separator: " ") }.problems == ["The command has more than \(Limits.agentArgsMax) parts."])
    // One part, in UTF-8 bytes: "é" is 2 bytes.
    #expect(draft { $0.command = "amp " + String(repeating: "x", count: Limits.agentArgMaxBytes) }.problems.isEmpty)
    #expect(draft { $0.command = "amp " + String(repeating: "é", count: Limits.agentArgMaxBytes / 2) }.problems.isEmpty)
    #expect(draft { $0.command = "amp " + String(repeating: "é", count: Limits.agentArgMaxBytes / 2) + "x" }.problems == ["A part of the command is longer than \(Limits.agentArgMaxBytes) bytes."])
    // The count of variables.
    #expect(draft { $0.variables = (0..<Limits.agentEnvMax).map { "V\($0)=x" }.joined(separator: "\n") }.problems.isEmpty)
    #expect(draft { $0.variables = (0...Limits.agentEnvMax).map { "V\($0)=x" }.joined(separator: "\n") }.problems == ["There are more than \(Limits.agentEnvMax) variables."])
    // The name of a variable, in characters.
    let longName = String(repeating: "A", count: Limits.agentEnvNameMax)
    #expect(draft { $0.variables = longName + "=x" }.problems.isEmpty)
    #expect(draft { $0.variables = longName + "B=x" }.problems == ["\(longName)B is not a name of a variable."])
    // The value of a variable, in UTF-8 bytes.
    #expect(draft { $0.variables = "AMP_X=" + String(repeating: "v", count: Limits.agentEnvValueMaxBytes) }.problems.isEmpty)
    #expect(draft { $0.variables = "AMP_X=" + String(repeating: "é", count: Limits.agentEnvValueMaxBytes / 2) + "v" }.problems == ["The value of AMP_X is longer than \(Limits.agentEnvValueMaxBytes) bytes."])
    // The count of models.
    #expect(draft { codex(&$0); $0.provider = "local"; $0.models = (0..<Limits.agentModelsMax).map { "m\($0)" }.joined(separator: ",") }.problems.isEmpty)
    #expect(draft { codex(&$0); $0.provider = "local"; $0.models = (0...Limits.agentModelsMax).map { "m\($0)" }.joined(separator: ",") }.problems == ["There are more than \(Limits.agentModelsMax) models."])
    // The ID of the provider, in characters (CONTRACTS-5.md 17.1).
    #expect(draft { codex(&$0); $0.provider = String(repeating: "p", count: Limits.agentIdMax); $0.models = "m" }.problems.isEmpty)
    #expect(draft { codex(&$0); $0.provider = String(repeating: "p", count: Limits.agentIdMax + 1); $0.models = "m" }.problems == ["The ID of the provider is longer than \(Limits.agentIdMax) characters."])
}

@Test func a40_theIDOfANewEntry() {
    #expect(AgentRegistry.newID(for: "Codex local", taken: []) == "codex-local")
    #expect(AgentRegistry.newID(for: "--Gemini  CLI--", taken: []) == "gemini-cli")
    #expect(AgentRegistry.newID(for: "2nd agent", taken: []) == "agent-2nd-agent")
    #expect(AgentRegistry.newID(for: "!!!", taken: []) == "agent")
    #expect(AgentRegistry.newID(for: "Codex", taken: ["codex"]) == "codex-2")
    #expect(AgentRegistry.newID(for: "Codex", taken: ["codex", "codex-2"]) == "codex-3")
    let long = AgentRegistry.newID(for: String(repeating: "abcdefghij ", count: 5), taken: [])
    #expect(long.count <= Limits.agentIdMax && !long.hasSuffix("-") && long.hasPrefix("abcdefghij-"))
    let taken = AgentRegistry.newID(for: String(repeating: "x", count: Limits.agentIdMax + 8), taken: [String(repeating: "x", count: Limits.agentIdMax)])
    #expect(taken == String(repeating: "x", count: Limits.agentIdMax - 2) + "-2")
}

import Foundation
import Testing

@testable import PitwallKit

// Acceptance tests of card A37: the lines of the agent menu. The rules are
// in the doc comments of `Chat/AgentChoices.swift`. CONTRACTS-5.md 18.1.

private let host = AgentSamples.hostName

private func agent(_ id: String) -> PWAgent {
    AgentSamples.agents.first { $0.agentID == id } ?? PWAgent()
}

@Test func a37_theBuiltInAgentsComeFirstInTheirOrder() {
    let mixed = [agent("gemini"), agent("opencode"), agent("codex-local"), agent("claude"), agent("codex"), agent("gemini")]
    #expect(AgentChoices.ordered(mixed).map(\.agentID) == ["claude", "codex", "opencode", "gemini", "codex-local"])
    #expect(AgentChoices.ordered(AgentSamples.agents).map(\.agentID) == ["claude", "codex", "opencode", "codex-local", "gemini"])
    var empty = PWAgent()
    empty.name = "No ID"
    #expect(AgentChoices.ordered([empty, agent("codex")]).map(\.agentID) == ["codex"])
}

@Test func a37_eachLineSaysWhatBlocksItsAgent() {
    let lines = AgentChoices.lines(agents: AgentSamples.agents, statuses: AgentSamples.statuses, hostName: host)
    #expect(lines.map(\.id) == ["claude", "codex", "opencode", "codex-local", "gemini"])
    #expect(lines.map(\.name) == ["Claude Code", "Codex", "OpenCode", "Codex local", "Gemini CLI"])

    // Claude Code: `tested` is not shown for it.
    #expect(lines[0] == AgentMenuLine(id: "claude", name: "Claude Code"))
    // Codex: logged out.
    #expect(lines[1] == AgentMenuLine(id: "codex", name: "Codex", note: "Codex is not logged in", isBlocked: true, buttons: [AgentLineButton(title: "Log in…", action: .logIn)]))
    // OpenCode: a version that the suite did not run on still makes a chat.
    #expect(lines[2] == AgentMenuLine(id: "opencode", name: "OpenCode", note: "OpenCode 1.19.2, not tested with Pitwall"))
    #expect(lines[3] == AgentMenuLine(id: "codex-local", name: "Codex local"))
    // An agent that the owner added has no install command: the terminal and "Check again".
    #expect(
        lines[4]
            == AgentMenuLine(
                id: "gemini", name: "Gemini CLI", note: "Gemini CLI is not installed on Home Mac", isBlocked: true,
                buttons: [AgentLineButton(title: "Open a terminal on Home Mac", action: .openTerminal), AgentLineButton(title: "Check again", action: .checkAgain)]))
}

@Test func a37_aBuiltInAgentThatIsNotInstalledHasItsInstallCommand() {
    var missing = PWAgentStatus()
    missing.agentID = "codex"
    missing.found = false
    missing.login = .loggedOut
    let line = AgentChoices.line(agent: agent("codex"), status: missing, hostName: host)
    #expect(line.note == "Codex is not installed on Home Mac" && line.isBlocked, "not installed comes before logged out")
    #expect(line.buttons.map(\.title) == ["Copy the install command", "Open a terminal on Home Mac", "Check again"])
    #expect(line.buttons.first?.action == .copyInstall("npm install -g @openai/codex"))
    #expect(AgentChoices.line(agent: agent("opencode"), status: { var s = missing; s.agentID = "opencode"; return s }(), hostName: host).buttons.first?.action
        == .copyInstall("curl -fsSL https://opencode.ai/install | bash"))

    // No answer yet: a plain line that makes a chat.
    #expect(AgentChoices.line(agent: agent("codex"), status: nil, hostName: host) == AgentMenuLine(id: "codex", name: "Codex"))
    // A plain ACP agent of another version: nothing to say.
    var gemini = PWAgentStatus()
    gemini.found = true
    gemini.version = "0.9.1"
    #expect(AgentChoices.line(agent: agent("gemini"), status: gemini, hostName: host).note == "")
    // A Codex version with no version text: nothing to say either.
    var silent = PWAgentStatus()
    silent.found = true
    #expect(AgentChoices.line(agent: agent("codex"), status: silent, hostName: host).note == "")
    // An entry with no name is named by its ID.
    var nameless = agent("gemini")
    nameless.name = ""
    var gone = PWAgentStatus()
    gone.found = false
    #expect(AgentChoices.line(agent: nameless, status: gone, hostName: host).note == "gemini is not installed on Home Mac")
}

@Test func a37_theAgentOfOneClickTheAccountOfANewChatAndTheChip() {
    #expect(AgentChoices.agentForNewChat(remembered: nil, agents: AgentSamples.agents) == "claude")
    #expect(AgentChoices.agentForNewChat(remembered: "opencode", agents: AgentSamples.agents) == "opencode")
    #expect(AgentChoices.agentForNewChat(remembered: "removed-agent", agents: AgentSamples.agents) == "claude")

    let accounts = [("claude", "b"), ("codex", "pro"), ("claude", "c"), ("codex", "team")].map { pair in
        var account = PWAgentAccount()
        account.agent = pair.0
        account.name = pair.1
        return account
    }
    #expect(AgentChoices.account(forNewChat: agent("claude"), accounts: accounts) == "b")
    #expect(AgentChoices.account(forNewChat: agent("codex"), accounts: accounts) == "pro")
    #expect(AgentChoices.account(forNewChat: agent("codex"), accounts: []) == "a")
    #expect(AgentChoices.account(forNewChat: agent("codex-local"), accounts: accounts) == "")
    #expect(AgentChoices.account(forNewChat: agent("opencode"), accounts: accounts) == "a")
    #expect(AgentChoices.account(forNewChat: agent("gemini"), accounts: accounts) == "a")

    #expect(AgentChoices.name(of: "opencode", in: AgentSamples.agents) == "OpenCode")
    #expect(AgentChoices.name(of: "", in: AgentSamples.agents) == "Claude Code")
    #expect(AgentChoices.name(of: "removed-agent", in: AgentSamples.agents) == "removed-agent")
}

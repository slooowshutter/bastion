import Foundation
import Testing

@testable import BastionKit

// Antigravity, the fourth built-in agent (TODO 112.2, CONTRACTS-5.md 3.2):
// its row, its place in the menu, its install line and its login line.

private func antigravity() -> BNAgent {
    var agent = BNAgent()
    agent.agentID = "antigravity"
    agent.kind = .acp
    agent.flavor = "antigravity"
    agent.name = "Antigravity"
    agent.command = ["agy", "acp"]
    agent.builtIn = true
    return agent
}

@Test func a112_antigravity_has_its_own_row() {
    let row = AgentKinds.of(antigravity())
    #expect(row?.name == "Antigravity" && row?.builtInID == "antigravity" && row?.showsTested == false && row?.takesProvider == false)
    #expect(AgentRegistry.kindText(antigravity()) == "ACP (Antigravity)")
    #expect(AgentInstall.commands["antigravity"] == "curl -fsSL https://antigravity.google/cli/install.sh | bash")
    // A plain ACP agent keeps the plain row.
    #expect(AgentKinds.of(.acp, flavor: "")?.name == "ACP agent")
}

@Test func a112_antigravity_comes_after_the_other_built_in_agents() {
    var mine = BNAgent()
    mine.agentID = "mine"
    mine.kind = .acp
    var opencode = BNAgent()
    opencode.agentID = "opencode"
    opencode.kind = .acp
    opencode.flavor = "opencode"
    let ids = AgentChoices.ordered([mine, antigravity(), opencode]).map(\.agentID)
    #expect(ids == ["opencode", "antigravity", "mine"])
}

@Test func a112_the_host_types_the_login_of_antigravity() {
    #expect(NoticeActions.loginLine(agent: antigravity(), status: nil) == "Follow the login of Antigravity below, then close this tab.")
}

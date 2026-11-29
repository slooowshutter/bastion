import Foundation
import Testing

@testable import BastionKit

@Test func a37_notFoundAndLoggedOutShowsOnlyNotInstalled() {
    var codex = BNAgent()
    codex.agentID = "codex"
    codex.name = "Codex"
    codex.kind = .codex
    var status = BNAgentStatus()
    status.found = false
    status.login = .loggedOut
    let line = AgentChoices.line(agent: codex, status: status, hostName: "Home Mac")
    #expect(line.note == "Codex is not installed on Home Mac")
    #expect(!line.note.contains("logged in"))
    #expect(!line.buttons.contains { $0.action == .logIn })
}

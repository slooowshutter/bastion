import Foundation
import Testing

@testable import PitwallKit

@Test func a37_notFoundAndLoggedOutShowsOnlyNotInstalled() {
    var codex = PWAgent()
    codex.agentID = "codex"
    codex.name = "Codex"
    codex.kind = .codex
    var status = PWAgentStatus()
    status.found = false
    status.login = .loggedOut
    let line = AgentChoices.line(agent: codex, status: status, hostName: "Home Mac")
    #expect(line.note == "Codex is not installed on Home Mac")
    #expect(!line.note.contains("logged in"))
    #expect(!line.buttons.contains { $0.action == .logIn })
}

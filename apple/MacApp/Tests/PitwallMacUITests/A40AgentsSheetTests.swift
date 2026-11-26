import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A40: the agents sheet and the form of an entry.
// The rules are in the doc comments of `Chat/AgentsSheet.swift`.
// CONTRACTS-5.md 18.4. Card A948: the list is the Settings window's Agents
// page (tasks/A948-tests.md). The form's view and its tests are gone (fix
// wave of 25 Nov 2026): the page's form is tested in A948AgentsPageTests.

private let rows = [
    AgentRow(id: "claude", name: "Claude Code", kindText: "Claude Code", commandText: "claude", statusText: "Version 2.1.322", statusIsProblem: false, buttons: [], isBuiltIn: true, chatCount: 3),
    AgentRow(
        id: "codex", name: "Codex", kindText: "Codex", commandText: "codex", statusText: "Version 0.153.4 · tested · not logged in", statusIsProblem: true,
        buttons: [AgentLineButton(title: "Log in…", action: .logIn)], isBuiltIn: true, chatCount: 1),
    AgentRow(
        id: "opencode", name: "OpenCode", kindText: "ACP (OpenCode)", commandText: "opencode acp", statusText: "Version 1.19.2 · not tested with Bastion",
        statusIsProblem: true, buttons: [], isBuiltIn: true, chatCount: 1),
    AgentRow(id: "codex-local", name: "Codex local", kindText: "Codex", commandText: "codex", statusText: "Version 0.153.4 · tested", statusIsProblem: false, buttons: [], isBuiltIn: false, chatCount: 2),
    AgentRow(
        id: "gemini", name: "Gemini CLI", kindText: "ACP", commandText: "gemini --experimental-acp", statusText: "Not installed", statusIsProblem: true,
        buttons: [AgentLineButton(title: "Open a terminal on Home Mac", action: .openTerminal), AgentLineButton(title: "Check again", action: .checkAgain)],
        isBuiltIn: false, chatCount: 0),
]

private var reference: AgentsSheetModel {
    var model = AgentsSheetModel()
    model.hostName = "Home Mac"
    model.rows = rows
    model.versions = ["claude": "2.1.322", "codex": "0.153.4", "opencode": "1.19.2", "codex-local": "0.153.4"]
    return model
}

// Card A948: the sheet is gone; its rows are "Installed" of the Settings window's Agents page, which shows each
// row as `AgentEntryShown` says. What the rows send is tested on the app in `A948AgentsPageTests.swift`.
@MainActor @Test func a40_theAgentsSheet() throws {
    let entries = AgentEntryShown.entries(reference)
    func entry(_ id: String) throws -> AgentEntryShown { try #require(entries.first { $0.id == id }) }
    #expect(SettingsPage.agents.label == "Agents" && SettingsPage.agents.isBuilt)
    #expect(try entry("codex").name == "Codex" && entry("opencode").note.hasPrefix("ACP (OpenCode)"))
    #expect(try entry("gemini").command == "gemini --experimental-acp")
    // The status: the version after the name, the rest under it, in amber when it is a problem.
    #expect(try entry("codex").version == "0.153.4" && entry("codex").note == "Codex · built in · tested · not logged in")
    // Card A948b: the part the page writes in amber, as it reads it.
    #expect(try entry("codex").noteParts.filter(\.isProblem).map(\.text) == ["not logged in"])
    #expect(try entry("claude").noteParts.allSatisfy { !$0.isProblem })
    #expect(try entry("gemini").version == "Not installed" && entry("gemini").isMissing)

    // Built in: no edit and no remove, and its command does not change.
    #expect(try entry("claude").note.contains("built in") && !entry("claude").canEdit && !entry("claude").commandIsEditable)
    // Used by chats: remove is off and says why.
    #expect(try entry("codex-local").canEdit && !entry("codex-local").canRemove && entry("codex-local").removeTitle == "Used by 2 chats")
    #expect(try entry("gemini").canRemove && entry("gemini").removeTitle == "Remove")
    #expect(try entry("codex").buttons.map(\.title) == ["Log in…"] && entry("gemini").buttons.map(\.action) == [.openTerminal, .checkAgain])
    #expect(entries.allSatisfy { $0.error == nil })

    var refused = reference
    refused.rowErrors["codex-local"] = "an entry that a chat names"
    #expect(try #require(AgentEntryShown.entries(refused).first { $0.id == "codex-local" }).error == "an entry that a chat names")
}

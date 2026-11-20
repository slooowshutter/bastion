import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A40: the agents sheet and the form of an entry.
// The rules are in the doc comments of `Chat/AgentsSheet.swift`.
// CONTRACTS-5.md 18.4. Card A948: the list is the Settings window's Agents
// page (tasks/A948-tests.md); the form's view stays.

private let rows = [
    AgentRow(id: "claude", name: "Claude Code", kindText: "Claude Code", commandText: "claude", statusText: "Version 2.1.322", statusIsProblem: false, buttons: [], isBuiltIn: true, chatCount: 3),
    AgentRow(
        id: "codex", name: "Codex", kindText: "Codex", commandText: "codex", statusText: "Version 0.153.4 · tested · not logged in", statusIsProblem: true,
        buttons: [AgentLineButton(title: "Log in…", action: .logIn)], isBuiltIn: true, chatCount: 1),
    AgentRow(
        id: "opencode", name: "OpenCode", kindText: "ACP (OpenCode)", commandText: "opencode acp", statusText: "Version 1.19.2 · not tested with Pitwall",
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

@MainActor @Test func a40_theFormOfANewEntry() throws {
    var model = AgentEditModel()
    model.draft.name = "Amp"
    model.draft.command = "amp --acp"
    let sheet = AgentEditSheet(model: model)
    let seen = Seen<AgentEditAction>()
    sheet.onAction = { seen.actions.append($0) }
    let window = host(sheet, size: AgentEditSheet.size)
    _ = window
    #expect(text(sheet, AgentEditID.heading) == "Add an agent")
    let kind = try #require(find(sheet, AgentEditID.kind) as? NSPopUpButton)
    #expect(choiceItems(kind.menu).map(\.id) == ["acp", "codex"] && choiceItems(kind.menu).map(\.item.title) == ["ACP", "Codex"])
    #expect(text(sheet, AgentEditID.commandNote) == "The program and its first arguments, split by spaces. The host finds the program in its PATH.")
    #expect(text(sheet, AgentEditID.variablesNote) == "One variable on each line: NAME=value. Never put a key or a password here. A variable is stored as it is.")
    #expect(find(sheet, AgentEditID.provider) == nil && find(sheet, AgentEditID.providerNote) == nil, "a plain ACP agent has no provider")
    #expect(isOn(sheet, AgentEditID.save) && isOn(sheet, AgentEditID.cancel) && !isShown(sheet, AgentEditID.problem))
    #expect(find(sheet, AgentEditID.variables) is NSTextView)

    // Typing sends the whole draft; the view keeps what was typed.
    #expect(type(sheet, AgentEditID.name, "Amp Code"))
    var typed = model.draft
    typed.name = "Amp Code"
    #expect(seen.actions.last == .changed(typed))
    #expect(pickItem(kind.menu, "codex"))
    var asCodex = typed
    asCodex.kind = .codex
    #expect(seen.actions.last == .changed(asCodex), "the draft is what the fields show now")

    // Codex: the provider, its note; no "Log in…" before the entry exists.
    model.draft.kind = .codex
    model.draft.command = "codex"
    model.draft.provider = "local"
    sheet.model = model
    sheet.layoutSubtreeIfNeeded()
    #expect(text(sheet, AgentEditID.providerNote) == "The address and the key of a provider live in the agent's own setup. Pitwall stores neither.")
    #expect((find(sheet, AgentEditID.provider) as? NSTextField)?.stringValue == "local" && find(sheet, AgentEditID.logIn) == nil)
    #expect(text(sheet, AgentEditID.problem) == "Name at least one model of the provider." && !isOn(sheet, AgentEditID.save))
    #expect(cutLabels(sheet).isEmpty && strays(sheet).isEmpty, "\(cutLabels(sheet)) \(strays(sheet))")
    try shoot(sheet, size: AgentEditSheet.size, as: "a40-new.png")

    model.draft.models = "qwen3-coder-next"
    sheet.model = model
    #expect(press(sheet, AgentEditID.save) && seen.actions.last == .save(model.draft))
    model.isSaving = true
    sheet.model = model
    #expect(shownText(find(sheet, AgentEditID.save)).contains("Saving…") && !isOn(sheet, AgentEditID.save))
    #expect(press(sheet, AgentEditID.cancel) && seen.actions.last == .cancel)
}

@MainActor @Test func a40_theFormOfAnEntryThatExists() throws {
    var model = AgentEditModel()
    model.draft = AgentDraft(agent: AgentSamples.agents[3])
    let sheet = AgentEditSheet(model: model)
    let seen = Seen<AgentEditAction>()
    sheet.onAction = { seen.actions.append($0) }
    let window = host(sheet, size: AgentEditSheet.size)
    _ = window
    #expect(text(sheet, AgentEditID.heading) == "Edit Codex local")
    #expect(!(find(sheet, AgentEditID.kind) is NSPopUpButton) && text(sheet, AgentEditID.kind) == "Codex", "the kind never changes")
    #expect((find(sheet, AgentEditID.models) as? NSTextField)?.stringValue == "qwen3-coder-next, gpt-oss-120b")
    #expect(isOn(sheet, AgentEditID.logIn) && press(sheet, AgentEditID.logIn) && seen.actions == [.logIn])
    model.error = "an env name that the engine sets"
    sheet.model = model
    sheet.layoutSubtreeIfNeeded()
    #expect(text(sheet, AgentEditID.problem) == "an env name that the engine sets")
    #expect(cutLabels(sheet).isEmpty && strays(sheet).isEmpty, "\(cutLabels(sheet)) \(strays(sheet))")
    try shoot(sheet, size: AgentEditSheet.size, as: "a40-edit.png")
}

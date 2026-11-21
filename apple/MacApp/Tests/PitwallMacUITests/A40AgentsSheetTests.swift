import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A40: the agents sheet and the form of an entry.
// The rules are in the doc comments of `Chat/AgentsSheet.swift`.
// CONTRACTS-5.md 18.4.

private typealias Look = Theme.Sheet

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
    return model
}

@MainActor @Test func a40_theAgentsSheet() throws {
    let sheet = AgentsSheet(model: reference)
    let seen = Seen<AgentsSheetAction>()
    sheet.onAction = { seen.actions.append($0) }
    let window = host(sheet, size: AgentsSheet.size)
    _ = window
    #expect(AgentsSheet.size == NSSize(width: 640, height: 560))
    #expect(text(sheet, AgentsSheetID.heading) == "Agents")
    #expect(text(sheet, AgentsSheetID.text) == "The agents that a chat on Home Mac can run. Three are built in.")
    #expect(text(sheet, AgentsSheetID.name("codex")) == "Codex" && text(sheet, AgentsSheetID.kind("opencode")) == "ACP (OpenCode)")
    #expect(text(sheet, AgentsSheetID.command("gemini")) == "gemini --experimental-acp")
    #expect(text(sheet, AgentsSheetID.status("codex")) == "Version 0.153.4 · tested · not logged in" && textColor(sheet, AgentsSheetID.status("codex")) == Theme.Color.amber)
    #expect(textColor(sheet, AgentsSheetID.status("claude")) == Theme.Color.mute)

    // Built in: no edit and no remove.
    #expect(text(sheet, AgentsSheetID.builtIn("claude")) == "Built in" && find(sheet, AgentsSheetID.edit("claude")) == nil && find(sheet, AgentsSheetID.remove("claude")) == nil)
    // Used by chats: remove is off and says why.
    #expect(isOn(sheet, AgentsSheetID.edit("codex-local")) && !isOn(sheet, AgentsSheetID.remove("codex-local")) && shownText(find(sheet, AgentsSheetID.remove("codex-local"))) == "Used by 2 chats")
    #expect(isOn(sheet, AgentsSheetID.remove("gemini")) && shownText(find(sheet, AgentsSheetID.remove("gemini"))) == "Remove")

    // The rows and their heights.
    let plain = 2 * Look.agentRowPaddingY + 3 * Look.agentLineHeight + 2 * Look.rowLineGap
    let claude = topFrame(try #require(find(sheet, AgentsSheetID.row("claude"))), in: sheet)
    let codex = topFrame(try #require(find(sheet, AgentsSheetID.row("codex"))), in: sheet)
    #expect(abs(claude.height - plain) <= 0.5 && abs(codex.height - plain - Look.rowLineGap - Look.agentRowButtonHeight) <= 0.5)
    #expect(abs(claude.minX - Look.padding) <= 0.5 && abs(claude.width - (AgentsSheet.size.width - 2 * Look.padding)) <= 0.5)
    let login = topFrame(try #require(find(sheet, AgentsSheetID.button("codex", 0))), in: sheet)
    #expect(abs(login.height - Look.agentRowButtonHeight) <= 0.5 && shownText(find(sheet, AgentsSheetID.button("codex", 0))) == "Log in…")
    let remove = topFrame(try #require(find(sheet, AgentsSheetID.remove("gemini"))), in: sheet)
    let edit = topFrame(try #require(find(sheet, AgentsSheetID.edit("gemini"))), in: sheet)
    #expect(abs(edit.maxX - (remove.minX - Look.buttonGap)) <= 0.5)

    // The buttons at the bottom.
    let add = topFrame(try #require(find(sheet, AgentsSheetID.add)), in: sheet)
    let done = topFrame(try #require(find(sheet, AgentsSheetID.done)), in: sheet)
    #expect(abs(add.minX - Look.padding) <= 0.5 && abs(done.maxX - (AgentsSheet.size.width - Look.padding)) <= 0.5 && abs(done.maxY - (AgentsSheet.size.height - Look.padding)) <= 0.5)
    #expect(!isShown(sheet, AgentsSheetID.problem))
    #expect(cutLabels(sheet).isEmpty && strays(sheet).isEmpty, "\(cutLabels(sheet)) \(strays(sheet))")

    let png = try shoot(sheet, size: AgentsSheet.size, as: "a40-agents.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: 6, y: 6)), Theme.Color.surface))
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: done.minX + 3, y: done.midY)), Theme.Color.text), "the main button")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: remove.minX + 3, y: remove.midY)), Theme.Color.del), "a remove that works destroys")

    #expect(press(sheet, AgentsSheetID.add) && press(sheet, AgentsSheetID.edit("gemini")) && press(sheet, AgentsSheetID.remove("gemini")))
    #expect(press(sheet, AgentsSheetID.button("gemini", 1)) && press(sheet, AgentsSheetID.done))
    #expect(!press(sheet, AgentsSheetID.remove("codex-local")))
    #expect(seen.actions == [.add, .edit(agentID: "gemini"), .remove(agentID: "gemini"), .line(agentID: "gemini", .checkAgain), .done])
    #expect(sheet.model == reference, "the view changes nothing itself")

    var refused = reference
    refused.error = "an entry that a chat names"
    sheet.model = refused
    sheet.layoutSubtreeIfNeeded()
    #expect(text(sheet, AgentsSheetID.problem) == "an entry that a chat names" && textColor(sheet, AgentsSheetID.problem) == Theme.Color.del)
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
    #expect(text(sheet, AgentEditID.providerNote) == "The address and the key of a provider live in the agent's own setup. Bastion stores neither.")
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

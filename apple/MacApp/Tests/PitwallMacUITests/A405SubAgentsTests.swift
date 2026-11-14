import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A405: the sub-agents tab (CONTRACTS-4.md 11.7,
// 12.1, 12.2, 12.5). The rules are in the doc comments of
// `Tools/SubAgentsEditor.swift`. The fixture `subagents.json` is read from
// the resources folder directly.

private func fixtureSubAgents() throws -> [PWSubAgent] {
    let url = repoRoot.appendingPathComponent("apple/MacApp/Sources/PitwallMacUI/Resources/Fixtures/subagents.json")
    return try PWHostSnapshot(jsonString: String(contentsOf: url, encoding: .utf8)).subagents
}

@MainActor
private final class Box {
    var actions: [SubAgentsAction] = []
}

@MainActor
private func editor(_ model: SubAgentsModel) -> (SubAgentsEditor, NSWindow, Box) {
    let view = SubAgentsEditor(model: model)
    let box = Box()
    view.onAction = { box.actions.append($0) }
    let window = host(view, size: NSSize(width: 640, height: 900))
    return (view, window, box)
}

private func validForm(family: String = "claude") -> SubAgentForm {
    var form = SubAgentForm(organizationID: "o1")
    form.name = "quick"
    form.family = family
    form.description = "Small lookups."
    form.prompt = "You list files."
    return form
}

private func id(_ name: String, in subagents: [PWSubAgent]) -> String {
    subagents.first { $0.name == name }?.subagentID ?? ""
}

@MainActor @Test func a405_listByFamily() throws {
    let subagents = try fixtureSubAgents()
    var model = SubAgentsModel(organizationID: "o1")
    model.subagents = subagents
    let titles = model.rows.map { row -> String in
        switch row {
        case .family(let title, _): "family:\(title)"
        case .subagent(_, let name, _): name
        }
    }
    #expect(titles == ["family:Claude", "quick", "reviewer", "family:OpenCode", "docs", "family:Codex: not supported yet"])
    // Another organization shows only its own.
    var other = SubAgentsModel(organizationID: "o2")
    other.subagents = subagents
    #expect(other.rows.contains(.subagent(id: id("planner", in: subagents), name: "planner", detail: "opus · all tools")))
    #expect(!other.rows.contains { if case .subagent(_, "quick", _) = $0 { true } else { false } })

    let (view, window, box) = editor(model)
    #expect(isShown(view, SubAgentsID.family("Claude")) && isShown(view, SubAgentsID.family("OpenCode")))
    // A row is a control: a click on it sends `.read`.
    #expect(press(view, SubAgentsID.row(id("reviewer", in: subagents))))
    #expect(box.actions == [.read(subagentID: id("reviewer", in: subagents))])
    #expect(press(view, SubAgentsID.add))
    #expect(box.actions.last == .add)
    _ = window
}

@MainActor @Test func a405_codexIsShownOff() throws {
    let model = SubAgentsModel(organizationID: "o1")
    #expect(model.rows == [.family(title: "Claude", enabled: true), .family(title: "OpenCode", enabled: true), .family(title: "Codex: not supported yet", enabled: false)])
    #expect(validForm(family: "codex").validate() == ["Codex is not supported yet."])
    #expect(validForm(family: "gemini").validate() == ["The family is claude or opencode."])
    var withForm = model
    withForm.form = validForm()
    let (view, window, _) = editor(withForm)
    let items = choiceItems(menuOf(view, SubAgentsID.formFamily))
    #expect(items.map(\.id) == ["claude", "opencode", "codex"])
    #expect(items.map(\.item.isEnabled) == [true, true, false])
    #expect(items.last?.item.title == "Codex: not supported yet")
    _ = window
}

@MainActor @Test func a405_validationMatchesContract() throws {
    #expect(validForm().validate().isEmpty)
    let nameRule = "The name is 1 to \(Limits.subagentNameMax) characters of a-z, 0-9 and -, the first a letter."
    func named(_ name: String) -> [String] {
        var form = validForm()
        form.name = name
        return form.validate()
    }
    #expect(named("a" + String(repeating: "b", count: Limits.subagentNameMax - 1)).isEmpty)
    #expect(named("a" + String(repeating: "b", count: Limits.subagentNameMax)) == [nameRule])
    for bad in ["", "1a", "Quick", "a_b"] { #expect(named(bad) == [nameRule], "\(bad)") }
    for builtIn in ["claude", "explore", "general-purpose", "plan", "statusline-setup", "web-fetch"] {
        #expect(named(builtIn) == ["\(builtIn) is a built-in agent of Claude."], "\(builtIn)")
    }

    let descriptionRule = "The description is 1 to \(Limits.subagentDescriptionMaxBytes) bytes, with no control character but the line end."
    func described(_ text: String) -> [String] {
        var form = validForm()
        form.description = text
        return form.validate()
    }
    #expect(described(String(repeating: "d", count: Limits.subagentDescriptionMaxBytes)).isEmpty)
    #expect(described(String(repeating: "d", count: Limits.subagentDescriptionMaxBytes + 1)) == [descriptionRule])
    #expect(described("two\nlines").isEmpty)
    for bad in ["", "a\tb", "a\u{7}b"] { #expect(described(bad) == [descriptionRule], "\(bad)") }

    let promptRule = "The prompt is 1 to \(Limits.subagentPromptMaxBytes) bytes."
    func prompted(_ text: String) -> [String] {
        var form = validForm()
        form.prompt = text
        return form.validate()
    }
    #expect(prompted(String(repeating: "p", count: Limits.subagentPromptMaxBytes)).isEmpty)
    #expect(prompted(String(repeating: "p", count: Limits.subagentPromptMaxBytes + 1)) == [promptRule])
    #expect(prompted("") == [promptRule])

    func model(_ text: String, family: String = "claude") -> [String] {
        var form = validForm(family: family)
        form.model = text
        return form.validate()
    }
    let longest = String(repeating: "m", count: Limits.subagentModelMaxBytes)
    #expect(model("").isEmpty && model("sonnet").isEmpty && model(longest).isEmpty)
    #expect(model(longest + "m") == ["Not a model name: \(longest)m."])
    for bad in ["-x", "a b", "a\u{1}b"] { #expect(model(bad) == ["Not a model name: \(bad)."], "\(bad)") }
    #expect(model("deepseek", family: "opencode") == ["An OpenCode model is <provider>/<model>."])
    #expect(model("deepseek/deepseek-chat", family: "opencode").isEmpty)

    func tools(_ names: [String], family: String = "claude") -> [String] {
        var form = validForm(family: family)
        form.toolsText = names.joined(separator: "\n")
        return form.validate()
    }
    #expect(tools((0..<Limits.subagentToolsMax).map { "T\($0)" }).isEmpty)
    #expect(tools((0...Limits.subagentToolsMax).map { "T\($0)" }) == ["More than \(Limits.subagentToolsMax) tools."])
    #expect(tools(["Read", "mcp__x__y"]).isEmpty)
    #expect(tools(["Read-x"]) == ["Read-x is not a tool name."])
    #expect(tools(["bash", "read", "skill"], family: "opencode").isEmpty)
    #expect(tools(["Bash"], family: "opencode") == ["Bash is not a tool of OpenCode."])
}

@MainActor @Test func a405_promptReadOnOpen() throws {
    let subagents = try fixtureSubAgents()
    let stream = try #require(subagents.first { $0.name == "quick" })
    #expect(stream.prompt.isEmpty)
    let waiting = SubAgentForm(subagent: stream)
    #expect(!waiting.isNew && !waiting.promptLoaded && waiting.subagentID == stream.subagentID)
    #expect(waiting.validate().contains("The prompt is 1 to \(Limits.subagentPromptMaxBytes) bytes."))

    var model = SubAgentsModel(organizationID: "o1")
    model.subagents = subagents
    model.form = waiting
    let (view, window, box) = editor(model)
    let prompt = try #require(find(view, SubAgentsID.formPrompt) as? NSTextView)
    #expect(!prompt.isEditable)
    #expect(shownText(view).contains("Reading the prompt…"))
    #expect(!isOn(view, SubAgentsID.save))

    // `read_subagent` answered: the prompt shows, the rest stays, and "Save" sends it.
    var read = stream
    read.prompt = "You list files and find names."
    model.form = SubAgentForm(subagent: read)
    view.model = model
    view.layoutSubtreeIfNeeded()
    #expect(prompt.string == "You list files and find names." && prompt.isEditable)
    #expect(press(view, SubAgentsID.save))
    guard case .upsert(let sent)? = box.actions.last else {
        Issue.record("no upsert: \(box.actions)")
        return
    }
    #expect(sent.prompt == "You list files and find names." && sent.subagentID == stream.subagentID && sent.model == "haiku")
    _ = window
}

@MainActor @Test func a405_emptyToolsMeansAll() throws {
    var form = validForm()
    #expect(form.tools.isEmpty && form.subagent().tools.isEmpty)
    form.toolsText = " Read \n\n  Grep\n"
    #expect(form.tools == ["Read", "Grep"])
    #expect(form.subagent().tools == ["Read", "Grep"])
    var model = SubAgentsModel(organizationID: "o1")
    model.form = validForm()
    let (view, window, _) = editor(model)
    #expect(text(view, SubAgentsID.formToolsHint) == "Empty: all tools.")
    _ = window
}

@MainActor @Test func a405_rowsMatchTheFixture() throws {
    let subagents = try fixtureSubAgents()
    var model = SubAgentsModel(organizationID: "o1")
    model.subagents = subagents
    #expect(
        model.rows == [
            .family(title: "Claude", enabled: true),
            .subagent(id: id("quick", in: subagents), name: "quick", detail: "haiku · all tools"),
            .subagent(id: id("reviewer", in: subagents), name: "reviewer", detail: "the model of the chat · 3 tools"),
            .family(title: "OpenCode", enabled: true),
            .subagent(id: id("docs", in: subagents), name: "docs", detail: "deepseek/deepseek-chat · 2 tools"),
            .family(title: "Codex: not supported yet", enabled: false),
        ])
    let (view, window, _) = editor(model)
    let shown = labels(view)
    for text in ["quick", "haiku · all tools", "reviewer", "docs", "Codex: not supported yet"] {
        #expect(shown.contains(text), "\(text)")
    }
    _ = window
}

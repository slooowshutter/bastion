import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A405: the sub-agents tab (CONTRACTS-4.md 11.7,
// 12.1, 12.2, 12.5). The rules are in the doc comments of
// `Tools/SubAgents.swift`. The fixture `subagents.json` is read from
// the resources folder directly. The tests of the editor's view are gone
// with it (fix wave of 25 Nov 2026): the Agents page's sub-agents are
// tested in A948AgentsPageTests.

private func fixtureSubAgents() throws -> [PWSubAgent] {
    let url = repoRoot.appendingPathComponent("apple/MacApp/Sources/PitwallMacUI/Resources/Fixtures/subagents.json")
    return try PWHostSnapshot(jsonString: String(contentsOf: url, encoding: .utf8)).subagents
}

private func validForm(family: String = "claude") -> SubAgentForm {
    var form = SubAgentForm(organizationID: "o1")
    form.name = "quick"
    form.family = family
    form.description = "Small lookups."
    form.prompt = "You list files."
    return form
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

    // `read_subagent` answered: the prompt is known, and the form can be saved with it.
    var read = stream
    read.prompt = "You list files and find names."
    let loaded = SubAgentForm(subagent: read)
    #expect(loaded.promptLoaded && loaded.validate().isEmpty)
    let sent = loaded.subagent()
    #expect(sent.prompt == "You list files and find names." && sent.subagentID == stream.subagentID && sent.model == "haiku")
}

@MainActor @Test func a405_emptyToolsMeansAll() throws {
    var form = validForm()
    #expect(form.tools.isEmpty && form.subagent().tools.isEmpty)
    form.toolsText = " Read \n\n  Grep\n"
    #expect(form.tools == ["Read", "Grep"])
    #expect(form.subagent().tools == ["Read", "Grep"])
}

// From the check of the "mac" work: `a405_codexIsShownOff` went with the old editor, and with it the only test of
// the families that the form refuses. Codex has its own sentence; any other family names the two it takes.
@MainActor @Test func dyn_theFormRefusesCodexAndAnUnknownFamily() {
    #expect(validForm(family: "opencode").validate().isEmpty)
    #expect(validForm(family: "codex").validate() == ["Codex is not supported yet."])
    for family in ["", "gemini", "Claude"] {
        #expect(validForm(family: family).validate() == ["The family is claude or opencode."], "\(family)")
    }
    // The family's sentence comes in its place, with the others.
    var form = validForm(family: "codex")
    form.name = ""
    #expect(form.validate() == ["The name is 1 to \(Limits.subagentNameMax) characters of a-z, 0-9 and -, the first a letter.", "Codex is not supported yet."])
}

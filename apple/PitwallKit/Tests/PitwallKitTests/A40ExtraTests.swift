import Foundation
import Testing

@testable import PitwallKit

// Extra tests of card A40: what the acceptance tests do not reach.

private func draft(_ change: (inout AgentDraft) -> Void) -> AgentDraft {
    var draft = AgentDraft()
    draft.name = "Amp"
    draft.command = "amp --acp"
    change(&draft)
    return draft
}

@Test func a40_aValueKeepsItsEqualSigns() {
    let form = draft { $0.variables = "A=b=c" }
    #expect(form.problems.isEmpty)
    let made = form.agent(existing: [])
    #expect(made.env.map(\.name) == ["A"] && made.env.map(\.value) == ["b=c"])
}

@Test func a40_keyInTheMiddleOfANameIsNotAKey() {
    #expect(draft { $0.variables = "KEYBOARD_LAYOUT=us" }.problems.isEmpty)
    #expect(draft { $0.variables = "MY_TOKEN=x" }.problems == ["MY_TOKEN looks like a key. Never put a key or a password here."])
    #expect(draft { $0.variables = "app_secret=x" }.problems == ["app_secret looks like a key. Never put a key or a password here."])
}

@Test func a40_aDraftOfTheBuiltInOpenCodeHasItsFlavor() {
    let builtIn = AgentSamples.agents.first { $0.agentID == "opencode" } ?? PWAgent()
    let form = AgentDraft(agent: builtIn)
    #expect(form.flavor == "opencode" && form.canHaveProvider && form.kind == .acp)
    #expect(form.agent(existing: AgentSamples.agents).flavor == "opencode")
    // A new entry takes it from its command; another program does not.
    #expect(draft { $0.command = "opencode serve" }.flavor == "opencode")
    #expect(draft { $0.command = "amp opencode" }.flavor == "")
    #expect(draft { $0.kind = .codex; $0.command = "opencode" }.flavor == "")
}

@Test func a40_theIDOfAnEntryThatExistsIsKept() {
    var edited = AgentDraft(agent: AgentSamples.agents[4])
    edited.name = "Gemini renamed"
    #expect(edited.agent(existing: AgentSamples.agents).agentID == "gemini")
}

@Test func a40_aNewIDIsAcceptedByTheHost() {
    for name in ["Ünïcode Agent", "  ", "9 lives", "a--b", String(repeating: "z", count: 100)] {
        let id = AgentRegistry.newID(for: name, taken: [])
        #expect(!id.isEmpty && id.count <= Limits.agentIdMax)
        #expect(id.first?.isLetter == true && !id.hasSuffix("-"))
        #expect(id.allSatisfy { ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9") || $0 == "-" })
    }
}

@Test func a40_aLineWithOnlySpaceIsNoVariableAndTheLinesCountFromOne() {
    #expect(draft { $0.variables = "  \n\t\nA=1" }.problems.isEmpty)
    #expect(draft { $0.variables = "  \nNOEQUALS" }.problems == ["Line 2 of the variables has no =."])
    #expect(draft { $0.variables = "OK=1\n  =x" }.problems == ["The name of line 2 is not a name of a variable."])
}

@Test(arguments: ["CODEX_HOME", "CODEX_X", "CLAUDE_CONFIG_DIR", "CLAUDE_CONFIGX", "OPENCODE_CONFIG", "OPENCODE_CONFIG_CONTENT", "PITWALL_ROOT", "XDG_CONFIG_HOME", "HOME"])
func a40_aNameThatPitwallOrAConfigOwnsIsRefused(name: String) {
    #expect(draft { $0.variables = "\(name)=x" }.problems == ["\(name) is set by Pitwall itself."])
}

@Test func a40_reservedNamesCompareWithTheirCase() {
    for name in ["codex_home", "Home", "xdg_data", "pitwall_x", "CLAUDE_CONF", "HOMEDIR", "MY_HOME", "OPENCODE_CONF"] {
        #expect(draft { $0.variables = "\(name)=x" }.problems.isEmpty, "\(name)")
    }
}

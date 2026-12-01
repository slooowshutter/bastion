import Foundation
import Testing

@testable import BastionKit

// Acceptance tests of card A39: the controls of a chat by its capabilities,
// and the choices of the pickers from `list_models`. The rules are in the
// doc comments of `Chat/ChatCapabilities.swift`. CONTRACTS-5.md 3.6, 11, 18.2.

@Test func a39_eachCapabilityOpensItsControl() {
    let codex = ChatCapabilities(AgentSamples.codexChat.capabilities)
    #expect(codex.hasModelList && codex.hasEffort && codex.accountIsMenu && codex.showsLimits && codex.sendsPictures && !codex.showsDenyMessage)
    let openCode = ChatCapabilities(AgentSamples.openCodeChat.capabilities)
    #expect(openCode.hasModelList && openCode.hasEffort && !openCode.accountIsMenu && !openCode.showsLimits && !openCode.sendsPictures && !openCode.showsDenyMessage)
    let claude = ChatCapabilities(["images", "effort", "deny_message", "account", "limits"])
    #expect(!claude.hasModelList && claude.hasEffort && claude.showsDenyMessage)
    let none = ChatCapabilities(["rewind", "something-new"])
    #expect(!none.hasModelList && !none.hasEffort && !none.accountIsMenu && !none.showsLimits && !none.showsDenyMessage && !none.sendsPictures)
}

@Test func a39_theChoicesOfTheModelPickerFromTheListOfTheEngine() {
    let list = AgentSamples.models
    let choices = ModelChoices.models(list, current: "gpt-5.6-sol")
    #expect(choices.map(\.id) == ["", "gpt-6-astra", "gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna"])
    #expect(choices.map(\.name) == ["Default", "GPT-6-Astra", "GPT-5.6-Sol", "GPT-5.6-Terra", "GPT-5.6-Luna"])
    #expect(choices[0].note == "GPT-6-Astra" && choices.dropFirst().allSatisfy { $0.note == "" })

    // A model named by hand stays a choice, marked.
    let named = ModelChoices.models(list, current: "gpt-9")
    #expect(named.last == AgentChoice(id: "gpt-9", name: "gpt-9", note: ModelChoices.notListed) && named.count == 6)

    // No default, an empty name, a model twice.
    var odd = BNModelList()
    var first = BNModelChoice()
    first.id = "opencode/big-pickle"
    var again = first
    again.name = "Big Pickle"
    odd.models = [first, again]
    #expect(ModelChoices.models(odd, current: "") == [AgentChoice(id: "", name: "Default", note: ""), AgentChoice(id: "opencode/big-pickle", name: "opencode/big-pickle", note: "")])

    #expect(ModelChoices.label(modelID: "", list: list) == "Default")
    #expect(ModelChoices.label(modelID: "gpt-5.6-sol", list: list) == "GPT-5.6-Sol")
    #expect(ModelChoices.label(modelID: "gpt-5.6-sol", list: nil) == "gpt-5.6-sol")
    #expect(ModelChoices.label(modelID: "claude-opus-5-5", list: list) == "Opus 5.5")
}

@Test func a39_theChoicesOfTheEffortPickerAndTheirNames() {
    let efforts = ModelChoices.efforts(AgentSamples.models.efforts, current: "high")
    #expect(efforts.map(\.id) == ["", "low", "medium", "high", "xhigh", "max", "ultra"])
    #expect(efforts.map(\.name) == ["Default", "Low", "Medium", "High", "Extra high", "Max", "Ultra"])
    #expect(ModelChoices.efforts([], current: "") == [AgentChoice(id: "", name: "Default", note: "")])
    #expect(ModelChoices.efforts(["low", "low"], current: "minimal").map(\.id) == ["", "low", "minimal"])
    #expect(ModelChoices.efforts(["low"], current: "minimal").last?.note == ModelChoices.notListed)
    #expect(ModelChoices.effortName("") == "Default" && ModelChoices.effortName("xhigh") == "Extra high" && ModelChoices.effortName("minimal") == "Minimal")
}

@Test func a39_aListThatFailedSaysWhyAndTheAccountLabel() {
    #expect(ModelChoices.problem(.loading, agentName: "Codex") == nil)
    #expect(ModelChoices.problem(.loaded(AgentSamples.models), agentName: "Codex") == nil)
    #expect(ModelChoices.problem(.loaded(BNModelList()), agentName: "Codex") == "Codex lists no model for this account.")
    #expect(ModelChoices.problem(.failed("Codex lists no model for this account."), agentName: "Codex") == "Codex lists no model for this account.")
    #expect(ModelChoices.problem(.failed("the side process did not answer"), agentName: "Codex") == "the side process did not answer")
    #expect(ModelChoices.problem(.failed(""), agentName: "") == "The agent lists no model for this account.")

    #expect(ModelChoices.accountLabel("a") == "Own login" && ModelChoices.accountLabel("") == "Own login")
    #expect(ModelChoices.accountLabel("provider:local") == "Provider local")
    #expect(ModelChoices.accountLabel("b") == "Account b")
}

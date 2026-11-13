import Foundation
import Testing

@testable import PitwallKit

// Card A39: what the acceptance tests do not reach in `ModelChoices`.

@Test func a39_aListWithOneEffortTwiceShowsItOnce() {
    let choices = ModelChoices.efforts(["low", "high", "low", "high", ""], current: "low")
    #expect(choices.map(\.id) == ["", "low", "high"])
}

@Test func a39_aModelNamedByHandIsNotAddedTwiceAndTheDefaultWithoutNameUsesItsId() {
    var list = PWModelList()
    var model = PWModelChoice()
    model.id = "local/tiny"
    model.isDefault = true
    list.models = [model]
    let choices = ModelChoices.models(list, current: "local/tiny")
    #expect(choices == [AgentChoice(id: "", name: "Default", note: "local/tiny"), AgentChoice(id: "local/tiny", name: "local/tiny", note: "")])
    #expect(ModelChoices.label(modelID: "local/tiny", list: list) == "local/tiny")
}

@Test func a39_aProviderAccountAndTheOtherNames() {
    #expect(ModelChoices.accountLabel("provider:") == "Account provider:")
    #expect(ModelChoices.effortName("") == "Default" && ModelChoices.effortName("max") == "Max")
    #expect(ModelChoices.problem(.failed("x"), agentName: "") == "x")
}

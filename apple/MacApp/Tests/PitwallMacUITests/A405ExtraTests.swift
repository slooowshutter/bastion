import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A405: what the acceptance tests do not reach.

@MainActor
private final class Actions {
    var list: [SubAgentsAction] = []
}

@MainActor
private func open(_ form: SubAgentForm, error: String = "") -> (SubAgentsEditor, NSWindow, Actions) {
    var model = SubAgentsModel(organizationID: "o1")
    model.form = form
    model.error = error
    let view = SubAgentsEditor(model: model)
    let actions = Actions()
    view.onAction = { actions.list.append($0) }
    let window = host(view, size: NSSize(width: 640, height: 900))
    return (view, window, actions)
}

private func stored(prompt: String = "") -> PWSubAgent {
    var subagent = PWSubAgent()
    subagent.subagentID = "2f6a7b8c-9d0e-4f1a-9b2c-4d5e6f7a8b9c"
    subagent.organizationID = "o1"
    subagent.name = "quick"
    subagent.family = "claude"
    subagent.description_p = "Small lookups."
    subagent.prompt = prompt
    subagent.tools = ["Read"]
    return subagent
}

@MainActor @Test func a405_typedFormSendsWhatWasTyped() throws {
    let (view, window, actions) = open(SubAgentForm(organizationID: "o1"))
    #expect(!isOn(view, SubAgentsID.save))
    #expect(!isShown(view, SubAgentsID.remove))
    #expect(type(view, SubAgentsID.formName, "helper"))
    #expect(type(view, SubAgentsID.formDescription, "Helps."))
    let prompt = try #require(find(view, SubAgentsID.formPrompt) as? NSTextView)
    prompt.string = "You help."
    NotificationCenter.default.post(name: NSText.didChangeNotification, object: prompt)
    let tools = try #require(find(view, SubAgentsID.formTools) as? NSTextView)
    tools.string = "Read\nGrep"
    NotificationCenter.default.post(name: NSText.didChangeNotification, object: tools)
    #expect(type(view, SubAgentsID.formModel, "sonnet"))
    #expect(press(view, SubAgentsID.save))
    guard case .upsert(let sent)? = actions.list.last else {
        Issue.record("no upsert: \(actions.list)")
        return
    }
    #expect(sent.name == "helper" && sent.family == "claude" && sent.description_p == "Helps.")
    #expect(sent.prompt == "You help." && sent.model == "sonnet" && sent.tools == ["Read", "Grep"])
    #expect(sent.organizationID == "o1" && !sent.subagentID.isEmpty)
    _ = window
}

@MainActor @Test func a405_unreadPromptIsNeverSaved() throws {
    let (view, window, actions) = open(SubAgentForm(subagent: stored()))
    #expect(!isOn(view, SubAgentsID.save))
    #expect(!press(view, SubAgentsID.save))
    #expect(actions.list.isEmpty)
    // Typing elsewhere does not make the form savable.
    #expect(type(view, SubAgentsID.formDescription, "Other."))
    #expect(!isOn(view, SubAgentsID.save))
    #expect(isOn(view, SubAgentsID.remove))
    _ = window
}

@MainActor @Test func a405_promptArrivalKeepsWhatWasTyped() throws {
    let waiting = SubAgentForm(subagent: stored())
    var model = SubAgentsModel(organizationID: "o1")
    model.form = waiting
    let view = SubAgentsEditor(model: model)
    let window = host(view, size: NSSize(width: 640, height: 900))
    #expect(type(view, SubAgentsID.formDescription, "Typed."))
    model.form = SubAgentForm(subagent: stored(prompt: "Real prompt."))
    view.model = model
    #expect(text(view, SubAgentsID.formPrompt) == "Real prompt.")
    var typed = ""
    if let field = find(view, SubAgentsID.formDescription) as? NSTextField { typed = field.stringValue }
    #expect(typed == "Typed.")
    var sent: PWSubAgent?
    view.onAction = { if case .upsert(let subagent) = $0 { sent = subagent } }
    #expect(press(view, SubAgentsID.save))
    #expect(sent?.description_p == "Typed." && sent?.prompt == "Real prompt.")
    _ = window
}

@MainActor @Test func a405_otherFormReplacesAndNilReturnsToList() throws {
    var model = SubAgentsModel(organizationID: "o1")
    model.form = SubAgentForm(organizationID: "o1")
    let view = SubAgentsEditor(model: model)
    let window = host(view, size: NSSize(width: 640, height: 900))
    #expect(type(view, SubAgentsID.formName, "typed"))
    model.form = SubAgentForm(subagent: stored(prompt: "P"))
    view.model = model
    #expect(text(view, SubAgentsID.formName) == "quick")
    #expect(isShown(view, SubAgentsID.remove))
    model.form = nil
    view.model = model
    #expect(isShown(view, SubAgentsID.add) && !isShown(view, SubAgentsID.formName))
    _ = window
}

@MainActor @Test func a405_removeAndCancelSendTheirActions() throws {
    let existing = SubAgentForm(subagent: stored(prompt: "P"))
    let (view, window, actions) = open(existing)
    #expect(press(view, SubAgentsID.remove))
    #expect(press(view, SubAgentsID.cancel))
    #expect(actions.list == [.remove(subagentID: existing.subagentID), .cancel])
    _ = window
}

@MainActor @Test func a405_problemsAndErrorShow() throws {
    var form = SubAgentForm(organizationID: "o1")
    form.name = "Bad"
    let (view, window, _) = open(form, error: "Too many sub-agents.")
    let problems = try #require(text(view, SubAgentsID.formProblems))
    #expect(problems.contains("The name is 1 to \(Limits.subagentNameMax) characters"))
    #expect(text(view, SubAgentsID.error) == "Too many sub-agents.")
    _ = window
}

@MainActor @Test func a405_pickingOpenCodeFamilyChangesTheRules() throws {
    var form = validExtra()
    form.model = "sonnet"
    let (view, window, _) = open(form)
    #expect(isOn(view, SubAgentsID.save))
    #expect(pickItem(menuOf(view, SubAgentsID.formFamily), "opencode"))
    #expect(text(view, SubAgentsID.formProblems)?.contains("An OpenCode model is <provider>/<model>.") == true)
    #expect(!isOn(view, SubAgentsID.save))
    // Codex is not a choice.
    #expect(!pickItem(menuOf(view, SubAgentsID.formFamily), "codex"))
    _ = window
}

@MainActor @Test func a405_claudeModelHints() throws {
    let (view, window, _) = open(validExtra())
    let combo = try #require(find(view, SubAgentsID.formModel) as? NSComboBox)
    #expect(combo.objectValues.compactMap { $0 as? String } == ["haiku", "sonnet", "opus"])
    #expect(pickItem(menuOf(view, SubAgentsID.formFamily), "opencode"))
    #expect(combo.numberOfItems == 0)
    _ = window
}

@MainActor @Test func a405_toolsAndLimitsOfTheForm() throws {
    var form = validExtra()
    form.toolsText = "\r\n Read  \r\n\n"
    #expect(form.tools == ["Read"])
    form.name = "a-1"
    #expect(form.validate().isEmpty)
    form.family = "opencode"
    form.toolsText = "bash\nbash"
    #expect(form.validate().isEmpty)
    // The description may hold a line end and a multi-byte character.
    form.description = "Zeile\nzwei ü"
    #expect(form.validate().isEmpty)
    // The model counts bytes, not characters.
    form.family = "claude"
    form.model = String(repeating: "é", count: Limits.subagentModelMaxBytes / 2 + 1)
    #expect(form.validate().count == 1)
}

private func validExtra() -> SubAgentForm {
    var form = SubAgentForm(organizationID: "o1")
    form.name = "quick"
    form.description = "Small lookups."
    form.prompt = "You list files."
    return form
}

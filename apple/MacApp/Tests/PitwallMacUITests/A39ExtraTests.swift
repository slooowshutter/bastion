import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Card A39: what the acceptance tests do not reach in the pickers.

private func codexModel() -> ComposerModel {
    var model = ComposerModel()
    model.modelID = "gpt-5.6-sol"
    model.effort = "high"
    model.account = "a"
    model.accounts = ["a", "b"]
    model.capabilities = AgentSamples.codexChat.capabilities
    return model
}

@MainActor @Test func a39_aListOfTwoThousandModelsBuildsItsMenuFast() throws {
    var list = PWModelList()
    list.models = (0..<2_000).map { index in
        var model = PWModelChoice()
        model.id = "provider/model-\(index)"
        model.name = "Model \(index)"
        return model
    }
    var model = codexModel()
    model.modelList = .loaded(list)
    let started = ContinuousClock.now
    let composer = ComposerView(model: model)
    let elapsed = ContinuousClock.now - started
    #expect(elapsed < .seconds(1), "\(elapsed)")
    #expect(choiceItems(menuOf(composer, ComposerID.model)).count == 2_002, "Default, the 2,000, and the model of the chat that the list lacks")
}

@MainActor @Test func a39_theItemAnotherModelIsInTheMenuInAllThreeStates() throws {
    for state in [ModelPickerState.loading, .loaded(AgentSamples.models), .failed("no answer")] {
        var model = codexModel()
        model.modelList = state
        let composer = ComposerView(model: model)
        let menu = try #require(menuOf(composer, ComposerID.model))
        let last = try #require(menu.items.last)
        #expect(last.title == "Another model…" && last.isEnabled && last.view == nil && last.representedObject == nil, "\(state)")
        #expect(menu.items.dropLast().last?.isSeparatorItem == true)
        #expect(menu.items.filter { $0.view != nil && find($0.view ?? NSView(), ComposerID.modelField) != nil }.isEmpty, "no field in the menu")
    }
}

/// The field of the popover that the item "Another model…" of `menu` opens.
/// The popover is built, never shown: a test must not put a window on the
/// screen.
@MainActor func anotherModelField(_ composer: ComposerView, in menu: NSMenu) -> NSTextField? {
    guard menu.items.contains(where: { $0.title == "Another model…" }) else { return nil }
    let content = composer.makeModelNameForm().popover.contentViewController?.view
    return content.flatMap { find($0, ComposerID.modelField) } as? NSTextField
}

@MainActor @Test func a39_anotherModelPopoverFieldTakesKeysAndSendsTheModel() throws {
    var model = codexModel()
    model.modelList = .loaded(AgentSamples.models)
    let composer = ComposerView(model: model)
    let seen = Seen<ComposerAction>()
    composer.onAction = { seen.actions.append($0) }
    let menu = try #require(menuOf(composer, ComposerID.model))
    #expect(anotherModelField(composer, in: menu) != nil)

    let form = composer.makeModelNameForm()
    let popover = form.popover
    #expect(composer.anotherModelPopover === popover && !popover.isShown && popover.behavior == .transient)
    let content = try #require(popover.contentViewController?.view)
    let field = try #require(find(content, ComposerID.modelField) as? NSTextField)
    #expect(field === form.field)
    #expect(field.isEditable && field.placeholderString == "Another model, by its name")
    #expect(field.frame.height == Theme.Sheet.fieldHeight && popover.contentSize.width == Theme.Chat.modelMenuWidth)
    let use = try #require(findButton(content, titled: "Use"))
    #expect(use.keyEquivalent == "\r" && use.frame.height == Theme.Sheet.buttonHeight)

    // The field is the first responder when the popover has come. The content
    // goes into a window that is never shown, as the popover puts it in its own.
    let window = host(content, size: popover.contentSize)
    form.popoverDidShow(Notification(name: NSPopover.didShowNotification))
    let editor = try #require(window.firstResponder as? NSText, "the field takes the keys at once")
    #expect(editor.delegate === field)

    // An empty name sends nothing.
    field.stringValue = "   "
    _ = field.sendAction(field.action, to: field.target)
    #expect(seen.actions.isEmpty)

    // Return on the field sends the name without its white space and empties the field.
    field.stringValue = "  gpt-9  "
    _ = field.sendAction(field.action, to: field.target)
    #expect(seen.actions == [.pickModel("gpt-9")] && field.stringValue.isEmpty)

    // "Use" does the same.
    field.stringValue = "gpt-10"
    _ = use.sendAction(use.action, to: use.target)
    #expect(seen.actions == [.pickModel("gpt-9"), .pickModel("gpt-10")] && field.stringValue.isEmpty)

    // Escape is taken by the form, sends nothing, and keeps what the field holds apart from the popover closing.
    field.stringValue = "gpt-11"
    let escape = form.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:)))
    let other = form.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveLeft(_:)))
    #expect(escape && !other && !popover.isShown && seen.actions.count == 2)
}

@MainActor @Test func a39_aListThatComesWhileTheMenuIsOpenChangesTheOpenMenu() throws {
    var model = codexModel()
    model.modelList = .loading
    let composer = ComposerView(model: model)
    let seen = Seen<ComposerAction>()
    composer.onAction = { seen.actions.append($0) }
    let menu = try #require(menuOf(composer, ComposerID.model))
    let separator = try #require(menu.items.first { $0.isSeparatorItem })
    let other = try #require(menu.items.last)
    menu.delegate?.menuWillOpen?(menu)
    #expect(seen.actions == [.modelMenuOpened] && choiceItems(menu).isEmpty)

    model.modelList = .loaded(AgentSamples.models)
    composer.model = model
    #expect(menuOf(composer, ComposerID.model) === menu, "the same menu")
    #expect(choiceItems(menu).map(\.id) == ["", "gpt-6-astra", "gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna"])
    #expect(menu.items.contains { $0 === separator } && menu.items.last === other, "only the model items were made again")
    #expect(menu.items.allSatisfy { $0.view == nil })

    model.modelList = .failed("gone")
    composer.model = model
    #expect(choiceItems(menu).map(\.id) == [ComposerID.retryModels] && menu.items.last === other)
    #expect(seen.actions == [.modelMenuOpened], "a new model sends nothing")
}

@MainActor @Test func a39_theAccountChipLooksLikeTheAgentChip() throws {
    var model = codexModel()
    model.capabilities = AgentSamples.openCodeChat.capabilities
    model.agentName = "OpenCode"
    model.modelID = ""
    model.effort = ""
    let composer = ComposerView(model: model)
    _ = host(composer, size: NSSize(width: Theme.Metric.referenceSize.width, height: composer.preferredHeight))
    let agent = try #require(find(composer, ComposerID.agent))
    let account = try #require(find(composer, ComposerID.account))
    let agentFrame = topFrame(agent, in: composer)
    let accountFrame = topFrame(account, in: composer)
    #expect(agentFrame.height == accountFrame.height && accountFrame.height == Theme.Chat.pillHeight)
    #expect(agent.layer?.cornerRadius == account.layer?.cornerRadius && account.layer?.cornerRadius == Theme.Chat.agentChipRadius)
    let agentLabel = try #require(find(agent, ComposerID.agentName) as? NSTextField)
    let accountLabel = try #require(allLabels(account).first)
    #expect(agentLabel.font == accountLabel.font && agentLabel.textColor == accountLabel.textColor)
    #expect(agentLabel.frame.minX == accountLabel.frame.minX, "the same padding")

    let page = TopDownView()
    page.wantsLayer = true
    page.layer?.backgroundColor = Theme.Color.bg.cgColor
    page.addSubview(composer)
    let png = try shoot(page, size: NSSize(width: Theme.Metric.referenceSize.width, height: composer.preferredHeight), as: "a39-chips.png")
    let first = Snapshotter.color(in: png, at: NSPoint(x: agentFrame.minX + 3, y: agentFrame.midY))
    let second = Snapshotter.color(in: png, at: NSPoint(x: accountFrame.minX + 3, y: accountFrame.midY))
    #expect(close(first, Theme.Color.raised) && close(second, Theme.Color.raised))
    #expect(first != nil && second != nil && close(second, first ?? .clear, tolerance: 1), "the same background color")
}

@MainActor private func allLabels(_ root: NSView) -> [NSTextField] {
    (root as? NSTextField).map { [$0] } ?? root.subviews.flatMap(allLabels)
}

@MainActor private func findButton(_ root: NSView, titled title: String) -> NSButton? {
    if let button = root as? NSButton, button.attributedTitle.string == title { return button }
    for child in root.subviews { if let hit = findButton(child, titled: title) { return hit } }
    return nil
}

@MainActor @Test func a39_withoutIsEnabledNoPickerOfACodexChatIsEnabled() {
    var model = codexModel()
    model.modelList = .loaded(AgentSamples.models)
    model.isEnabled = false
    let composer = ComposerView(model: model)
    for id in [ComposerID.model, ComposerID.effort, ComposerID.account] {
        #expect(isShown(composer, id) && (find(composer, id) as? NSControl)?.isEnabled == false, "\(id)")
    }
}

@MainActor @Test func a39_aListWithOneEffortTwiceShowsItOnceInThePicker() {
    var list = AgentSamples.models
    list.efforts = ["low", "high", "low"]
    var model = codexModel()
    model.modelList = .loaded(list)
    let composer = ComposerView(model: model)
    #expect(choiceItems(menuOf(composer, ComposerID.effort)).map(\.id) == ["", "low", "high"])
}

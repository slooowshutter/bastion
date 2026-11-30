import AppKit
import Foundation
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a42_openModelMenuUsesTheGPTCatalogThatArrivedWhileItWasOpen() throws {
    _ = NSApplication.shared
    var model = ComposerModel()
    model.agentName = "Claude Code"
    model.newChatModels = [NewChatModel(agent: "codex", model: "", name: "Codex default", agentName: "Codex")]
    let view = ComposerView(model: model)
    let parent = NSView(frame: NSRect(origin: .zero, size: Theme.Metric.referenceSize))
    parent.addSubview(view)
    view.frame = parent.bounds
    view.layoutSubtreeIfNeeded()
    var actions: [ComposerAction] = []
    view.onAction = { actions.append($0) }
    view.toggleWebMenu(from: try #require(find(view, ComposerID.model)))
    let choice = NewChatModel(agent: "codex", model: "gpt-live", name: "GPT Live", agentName: "Codex")
    model.newChatModels.append(choice)
    view.model = model
    let open = try #require(view.webMenu)
    let index = try #require(open.source.items.firstIndex { ($0.representedObject as? NewChatModel) == choice })
    open.onPick?(index)
    #expect(actions.last == .newChatModel(choice))
    #expect(view.webMenu == nil)
}

@MainActor @Test func a42_modelMenuStartsAFreshChatAndKeepsCurrentModelActionsSeparate() throws {
    _ = NSApplication.shared
    let choice = NewChatModel(agent: "codex", model: "gpt-test", name: "GPT Test", agentName: "Codex")
    var model = ComposerModel()
    model.modelID = "opus"
    model.agentName = "Claude Code"
    model.newChatModels = [choice]
    let view = ComposerView(model: model)
    var actions: [ComposerAction] = []
    view.onAction = { actions.append($0) }
    let menu = try #require(find(view, ComposerID.model)?.menu)
    let index = try #require(menu.items.firstIndex { ($0.representedObject as? NewChatModel)?.id == choice.id })
    menu.performActionForItem(at: index)
    #expect(actions == [.newChatModel(choice)])
    #expect(view.model.modelID == "opus")
    let panel = ComposerMenuView(menu: menu, head: "Claude Code", width: Theme.Chat.modelMenuWebWidth)
    try shoot(panel, size: NSSize(width: panel.menuWidth, height: panel.preferredHeight), as: "a42-new-chat-models.png")
}

@MainActor @Test func a42_savedGPTDefaultSurvivesRelaunchAndIsSentInCreateChat() async throws {
    let suite = "a42-default-model-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let choice = NewChatModel(agent: "codex", model: "gpt-test", name: "GPT Test", agentName: "Codex")
    let settings = ChatSettings(defaults: defaults)
    settings.setModelCatalog([choice])
    #expect(settings.set(.model, to: choice.id))
    let restored = ChatSettings(defaults: defaults)
    #expect(restored.newChatAgent == "codex")
    #expect(restored.newChatModel == "gpt-test")
    #expect(restored.modelChoices.contains { $0.value == choice.id && $0.label == choice.name })
    let window = try FixtureDock.chat(agents: true)
    let host = try await A929Host()
    await host.host.set { command in
        guard case .createChat(let create)? = command.body else { return nil }
        var chat = BNChat()
        chat.chatID = UUID().uuidString
        chat.workspaceID = create.workspaceID
        chat.agent = create.agent
        chat.model = create.model
        return .chat(chat)
    }
    window.connect(host.connection)
    window.chat.chatSettings = restored
    window.chat.part5.modelLists = [:]
    do {
        let made = await window.chat.newChat(inWorkspace: Fixture.chatWorkspaceID, onHost: Fixture.workHostID)
        #expect(made != nil)
        let calls = await host.host.commands.compactMap { command -> BNCreateChat? in
            if case .createChat(let create)? = command.body { return create }
            return nil
        }
        #expect(calls.count == 1)
        #expect(calls.first?.agent == "codex" && calls.first?.model == "gpt-test")
    }
    await host.stop()
}

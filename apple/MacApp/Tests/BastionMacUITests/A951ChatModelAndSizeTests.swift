import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A951: the Chat page's "Model" and "Effort", which a new chat
// starts with, and the Appearance page's "Chat text size", which the chat's
// text takes at once. Every store here is on defaults of its own; a picture
// of the dock window puts its own Appearance values in front and the app's
// back with no wait in between. Pictures go to /tmp/a951-shots/ and to
// `shotsDir`.

private let a951Shots = URL(fileURLWithPath: "/tmp/a951-shots", isDirectory: true)

private func keep(_ png: Data, as name: String) throws {
    try FileManager.default.createDirectory(at: a951Shots, withIntermediateDirectories: true)
    try png.write(to: a951Shots.appendingPathComponent(name))
    try png.write(to: shotsDir.appendingPathComponent(name))
}

/// A Chat page store and Appearance values on defaults of their own; gone at `finish()`.
@MainActor
private final class A951Stores {
    let suite = "a951-\(UUID().uuidString)"
    let defaults: UserDefaults
    let chat: ChatSettings
    let appearance: AppearanceSettings

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        chat = ChatSettings(defaults: defaults)
        // The lists of the first connected machine (the fixture's, as the engine gives them): the app has no
        // list of its own since 25 Nov 2026.
        chat.setModelCatalog(
            NewChatModel.choices(agents: AgentSamples.agents, lists: ["claude": AgentSamples.claudeModels]), efforts: AgentSamples.claudeModels.efforts)
        appearance = AppearanceSettings(defaults: defaults)
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
}

// MARK: - "Model" and "Effort"

@MainActor @Test func a951_aNewChatStartsWithThePagesModelAndEffortWhenItsAgentHasThem() async throws {
    let stores = try A951Stores()
    defer { stores.finish() }
    let window = try FixtureDock.chat(agents: true)
    let host = try await A929Host()
    await host.host.set { command in
        guard case .createChat(let create)? = command.body else { return nil }
        var chat = BNChat()
        chat.chatID = "chat-new-\(UUID().uuidString.prefix(6))"
        chat.workspaceID = create.workspaceID
        chat.agent = create.agent
        return .chat(chat)
    }
    window.connect(host.connection)
    let chat = window.chat
    chat.chatSettings = stores.chat
    func created() async -> [String] {
        await host.host.commands.compactMap { command -> String? in
            guard case .createChat(let create)? = command.body else { return nil }
            return "\(create.agent) \(create.model.isEmpty ? "-" : create.model) \(create.effort.isEmpty ? "-" : create.effort)"
        }
    }
    func make(_ agent: String) async throws {
        let before = await created().count
        _ = await chat.newChat(inWorkspace: Fixture.chatWorkspaceID, onHost: Fixture.workHostID, agent: agent)
        try await waitUntil("create_chat of \(agent)", seconds: 30) { await created().count == before + 1 }
    }
    do {
        // "The agent's default", first and chosen at first: nothing is sent.
        #expect(ChatSetting.model.choices.first?.label == "The agent's default" && stores.chat.newChatModel.isEmpty)
        #expect(ChatSetting.effort.choices.first?.label == "The agent's default" && stores.chat.newChatEffort.isEmpty)
        try await make("claude")
        // Set: Claude Code has both in its menus.
        #expect(stores.chat.set(.model, to: "opus") && stores.chat.set(.effort, to: "high"))
        try await make("claude")
        // Codex's list (the host's, for its chat) has the effort and not the model; OpenCode's is not known yet.
        // Card A951b: Codex's list is of its chat's model, gpt-5.6-sol, and the new chat starts with the
        // default: that list's efforts are not the default's, so none is sent.
        try await make("codex")
        try await make("opencode")
        #expect(await created() == ["claude - -", "claude opus high", "codex - -", "opencode - -"])
        // Card A951b: OpenCode's list of its chat's model has "high"; the new chat starts with the default,
        // which may not have it ("high is not an effort of this model" at the first prompt): none is sent.
        var list = AgentSamples.models
        list.efforts = ["low", "medium", "high"]
        let openCode = AgentSamples.openCodeChat
        chat.setModelList(list, ofChat: openCode.chatID, model: openCode.model)
        try await make("opencode")
        // A list of the default model (a chat that had it when it was asked) holds the default's efforts: taken.
        chat.setModelList(list, ofChat: openCode.chatID, model: "")
        try await make("opencode")
        #expect(await created().suffix(2) == ["opencode - -", "opencode - high"])
        // A value that the menus do not offer is not taken.
        #expect(!stores.chat.set(.model, to: "gpt-6-astra") && stores.chat.newChatModel == "opus")
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

// MARK: - "Chat text size"

/// An open chat: its pane (the list over the composer) in a window that is never shown, on stores of its own.
@MainActor
private final class A951Chat {
    let pane = ChatPaneView()
    let rows = chatRows(ChatSamples.reference())
    let size = NSSize(width: 900, height: 1500)
    private var window: NSWindow?
    var list: ChatListView { pane.list }

    init(_ stores: A951Stores) {
        pane.list.settings = stores.chat
        pane.composer.settings = stores.chat
        pane.list.appearanceSettings = stores.appearance
        pane.composer.appearanceSettings = stores.appearance
        pane.list.host = homeMac
        var composer = ComposerModel()
        composer.modelID = "opus"
        composer.effort = "xhigh"
        composer.hostName = "Home Mac"
        composer.draft = "Make the table sort by points."
        pane.composer.model = composer
        window = host(pane, size: size)
        list.setRows(rows, hasOlder: false)
        pane.applyOffScreen()
    }

    private var shownIDs: [String] {
        let table = list.tableView
        return (0..<table.numberOfRows).compactMap { index in
            table.view(atColumn: 0, row: index, makeIfNecessary: true)?.identifier?.rawValue.replacingOccurrences(of: "chat.row.", with: "")
        }
    }

    func cell(_ id: String) -> NSView? {
        guard let index = shownIDs.firstIndex(of: id) else { return nil }
        return list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true)
    }

    func height(_ id: String) -> CGFloat {
        guard let index = shownIDs.firstIndex(of: id) else { return -1 }
        return list.tableView.rect(ofRow: index).height
    }

    /// The size of the first text that a row draws: an answer's or a message's text, a tool group's title.
    func textSize(_ id: String, title: String? = nil) -> CGFloat? {
        guard let cell = cell(id) else { return nil }
        if let title { return Self.field(in: cell, title)?.font?.pointSize }
        guard let text = Self.textView(in: cell), let storage = text.textStorage, storage.length > 0 else { return nil }
        return (storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize
    }

    var composerSize: CGFloat? { pane.composerText?.font?.pointSize }

    private static func textView(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView { return text }
        for child in view.subviews {
            if let found = textView(in: child) { return found }
        }
        return nil
    }

    private static func field(in view: NSView, _ text: String) -> NSTextField? {
        if let field = view as? NSTextField, field.stringValue == text { return field }
        for child in view.subviews {
            if let found = field(in: child, text) { return found }
        }
        return nil
    }

    func shot(_ name: String) throws {
        pane.applyOffScreen()
        try keep(try Snapshotter.png(of: pane, size: size), as: name)
    }
}

@MainActor @Test func a951_eachChatTextSizeChangesAnOpenChatAtOnceAndItsRowsAreMeasuredAgain() throws {
    let stores = try A951Stores()
    defer { stores.finish() }
    let chat = A951Chat(stores)
    let answer = try #require(chat.rows.compactMap { row -> TextRow? in if case .text(let text) = row { text } else { nil } }.first)
    let message = try #require(chat.rows.compactMap { row -> UserRow? in if case .user(let user) = row { user } else { nil } }.first)
    let tools = try #require(chat.rows.compactMap { row -> ToolsRow? in if case .tools(let tools) = row { tools } else { nil } }.first)

    // At the default size, the theme's own sizes.
    #expect(stores.appearance.chatSize == 13.5)
    #expect(chat.textSize(answer.id) == Theme.Chat.textSize && chat.textSize(message.id) == Theme.Chat.userTextSize)
    #expect(chat.textSize(tools.id, title: tools.title) == Theme.Chat.toolSize && chat.composerSize == Theme.Chat.composerTextSize)
    let heights = (answer: chat.height(answer.id), message: chat.height(message.id))

    for (choice, size) in [("Small", 13.0), ("Larger", 15.5), ("Large", 14.5), ("Default", 13.5)] {
        let scale = CGFloat(size) / 13.5
        chat.list.applyPending()
        stores.appearance.chatSize = CGFloat(size)
        // At once: no frame, no wait. Every row is drawn again; none is left at the old size.
        #expect(stores.appearance.chatSize == CGFloat(size))
        #expect(chat.textSize(answer.id) == Theme.Chat.textSize * scale, "\(choice): an answer")
        #expect(chat.textSize(message.id) == Theme.Chat.userTextSize * scale, "\(choice): a message")
        #expect(chat.textSize(tools.id, title: tools.title) == Theme.Chat.toolSize * scale, "\(choice): a tool group's title")
        #expect(chat.composerSize == Theme.Chat.composerTextSize * scale, "\(choice): the composer")
        #expect(Set(chat.list.lastChange.reloaded) == Set(chat.rows.map(\.id)), "\(choice): every row drawn again")
        // The rows are measured again: a row's height follows its text.
        let answerHeight = chat.height(answer.id)
        switch size {
        case 13.5: #expect(answerHeight == heights.answer && chat.height(message.id) == heights.message, "the same as at first")
        case 13: #expect(answerHeight <= heights.answer)
        default: #expect(answerHeight > heights.answer, "\(choice)")
        }
        if choice == "Small" || choice == "Larger" { try chat.shot("a951-pane-\(choice.lowercased()).png") }
    }
    // A size the page does not offer changes nothing.
    stores.appearance.chatSize = 20
    #expect(stores.appearance.chatSize == 13.5 && !stores.appearance.isChanged)
}

@MainActor @Test func a951_aSavedSizeIsReadAndRestoreTheDefaultsPutsTheWebsBack() throws {
    let stores = try A951Stores()
    defer { stores.finish() }
    stores.appearance.chatSize = 14.5
    #expect(stores.defaults.string(forKey: "settings.appearance.chatSize") == "14.5")
    #expect(AppearanceSettings(defaults: stores.defaults).chatSize == 14.5 && stores.appearance.isChanged)
    stores.defaults.set("16", forKey: "settings.appearance.chatSize")
    #expect(stores.appearance.chatSize == 13.5, "a size the page does not offer reads as the web's")
    stores.appearance.chatSize = 15.5
    stores.appearance.restore()
    #expect(stores.appearance.chatSize == 13.5 && !stores.appearance.isChanged)
    #expect(stores.chat.set(.effort, to: "max") && stores.chat.isChanged)
    stores.chat.restore()
    #expect(stores.chat.newChatEffort.isEmpty && stores.chat.newChatModel.isEmpty)
}

// MARK: - The pages

/// The Settings window, never on the screen, with the Chat and Appearance pages on stores of their own.
@MainActor
private final class A951Window {
    let suite = "a951-style-\(UUID().uuidString)"
    let style: StyleModel
    let controller: SettingsWindowController
    var model: SettingsModel { controller.model }

    init(_ stores: A951Stores, theme: String = "graphite") throws {
        _ = NSApplication.shared
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        let groups = SettingsPage.groups.map { group in
            group.map { page -> SettingsPage in
                switch page.id {
                case .chat: return .chatPage(settings: stores.chat)
                case .appearance: return .appearance(settings: stores.appearance)
                default: return page
                }
            }
        }
        controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
        controller.model.appMenu = { NSMenu() }
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    @discardableResult
    func shot(_ name: String) throws -> Data {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
        let png = try controller.picture()
        try keep(png, as: name)
        return png
    }
}

@MainActor @Test func a951_thePagesShowTheNewRowsInTheWebsPlaceAndTheSearchFindsThem() throws {
    let stores = try A951Stores()
    defer { stores.finish() }
    let window = try A951Window(stores)
    defer { window.finish() }
    let model = window.model
    // In the web's place: Model and Effort first under "New messages", Chat text size first on Appearance.
    let chatRows = model.pageRows.filter { $0.page.id == .chat }.map(\.row)
    #expect(chatRows.map(\.id).prefix(3) == ["chat.model", "chat.effort", "chat.send"])
    #expect(ChatSetting.model.group == "New messages" && ChatSetting.effort.group == "New messages")
    #expect(ChatSetting.effort.description == "More effort thinks longer before it acts.")
    #expect(stores.chat.effortChoices.map(\.label) == ["The agent's default", "Low", "Medium", "High", "Extra high", "Max"])
    #expect(stores.chat.modelChoices.prefix(5).map(\.label) == ["The agent's default", "Fable 5.2", "Opus 5.5", "Sonnet 5.5", "Haiku 5.5"])
    #expect(stores.chat.modelChoices.contains { $0.value == "codex/" && $0.label == "Codex default" }, "each agent's default, from the lists")
    let appearanceRows = model.pageRows.filter { $0.page.id == .appearance }.map(\.row)
    #expect(appearanceRows.map(\.id) == ["appearance.layout", "appearance.chatSize", "appearance.tabCounts", "appearance.motion"])  // part 22: Layout first
    #expect(AppearanceRow.chatSizes.map(\.label) == ["Small", "Default", "Large", "Larger"])
    #expect(AppearanceRow.chatSizes.map(\.value) == ["13", "13.5", "14.5", "15.5"])

    // The search finds them, by their names and by the web's other words.
    for (query, page, id) in [
        ("Chat text size", SettingsPageID.appearance, "appearance.chatSize"), ("Effort", .chat, "chat.effort"), ("Model", .chat, "chat.model"),
        ("zoom", .appearance, "appearance.chatSize"), ("opus", .chat, "chat.model"),
    ] {
        model.query = query
        let found = try #require(model.results?.first { $0.page.id == page }, "\(query)")
        #expect(found.rows.map(\.id).contains(id), "\(query)")
    }
    model.query = "Chat text size"
    try window.shot("a951-search-chat-text-size.png")
    model.query = ""
}

// MARK: - Pictures

/// The dock window of the sample in `theme`, its chat at `size`: the app's Appearance values are the test's while
/// it is made and drawn, and the app's again right after, with no wait in between.
@MainActor
private func a951DockShot(theme: String, size: CGFloat, as name: String) throws -> Data {
    let stores = try A951Stores()
    let suite = "a951-dock-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let app = AppearanceSettings.current
    defer {
        AppearanceSettings.current = app
        Theme.style = Theme.defaultStyle
        defaults.removePersistentDomain(forName: suite)
        stores.finish()
    }
    stores.appearance.chatSize = size
    AppearanceSettings.current = stores.appearance
    let style = StyleModel(defaults: defaults)
    style.select(theme)
    let window = try Fixture.dockWindow(style: style)
    let content = try #require(window.window?.contentView)
    let png = try Snapshotter.png(of: content, size: Theme.Metric.referenceSize)
    try keep(png, as: name)
    withExtendedLifetime(window) {}
    return png
}

@MainActor @Test func a951_picturesOfAChatAtSmallAndLargerAndOfTheTwoPagesInThreeThemes() async throws {
    for theme in ["graphite", "cursor", "clay"] {
        await Task.yield()
        for (label, size) in [("small", CGFloat(13)), ("larger", CGFloat(15.5))] {
            let png = try a951DockShot(theme: theme, size: size, as: "a951-chat-\(label)-\(theme).png")
            #expect(png.count > 10_000, "\(theme) \(label)")
        }
        await Task.yield()
        let stores = try A951Stores()
        defer { stores.finish() }
        #expect(stores.chat.set(.model, to: "opus") && stores.chat.set(.effort, to: "xhigh"))
        stores.appearance.chatSize = 14.5
        let window = try A951Window(stores, theme: theme)
        defer { window.finish() }
        window.model.page = .chat
        try window.shot("a951-chat-page-\(theme).png")
        window.model.page = .appearance
        try window.shot("a951-appearance-page-\(theme).png")
    }
}

// The apps take every list from the host (25 Nov 2026): with no machine connected, "Model" and "Effort" have no list
// to choose from, and say so, off; the saved choice stays. Pictures for the review, beside a951-chat-page-graphite.png.
@MainActor @Test func dyn_withNoMachineConnectedModelAndEffortAskToConnectOne() throws {
    let stores = try A951Stores()
    defer { stores.finish() }
    stores.chat.setModelCatalog(nil)
    #expect(stores.chat.modelChoices.map(\.value) == [""] && stores.chat.effortChoices.map(\.value) == [""])
    let window = try A951Window(stores)
    defer { window.finish() }
    window.model.page = .chat
    try window.shot("dyn-chat-page-no-machine.png")
    // A machine: its lists, every agent's default named by the agent.
    stores.chat.setModelCatalog(
        NewChatModel.choices(agents: AgentSamples.agents, lists: ["claude": AgentSamples.claudeModels, "codex": AgentSamples.models]),
        efforts: AgentSamples.claudeModels.efforts)
    #expect(stores.chat.set(.model, to: "opus"))
    try window.shot("dyn-chat-page-machine.png")
}

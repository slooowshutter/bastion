import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private struct SlashChat {
    var values: ChatValues
    var stage: BNWorkspaceStage? = .readyToMerge
    var number: UInt32? = 42
    var github = true
    var generation = 1
    var choices: PhoneChoices? = PhoneChoices(models: [PhoneChoice(id: "m", name: "Model")])
    let route: PhoneAttachmentTarget.Route

    init() {
        var chat = ChatValues.sample
        chat.recordID = "mac"
        chat.projectID = "project"
        chat.tabs = [PhoneChatTab(id: chat.chatID, title: "First", state: .idle, selected: true)]
        values = chat
        route = .init(recordID: "mac", workspaceID: chat.workspace.id, chatID: chat.chatID)
    }

    func menu(_ text: String, editing: Bool = false, files: Bool = false, changes: Bool = true, creating: Bool = false) -> PhoneSlashMenu? {
        let target = PhoneSlashTarget(
            route: route, watch: ObjectIdentifier(ChatValues.self), connection: ObjectIdentifier(SlashChat.self),
            generation: generation, project: values.projectID, branch: values.workspace.branch,
            github: github, stage: stage, number: number)
        var actions = ChatActions.none
        actions.slashTarget = { _ in target }
        actions.attachmentTarget = .init(route: route, upload: { _ in BNUploadStatus() }, send: { _, _ in Issue.record("Sent a prompt") })
        return PhoneSlashMenu(
            text: text, live: ChatLive(values: values, actions: actions), editing: editing, hasFiles: files, canShip: true,
            changes: changes ? target.key : nil, choices: choices, choicesFailure: nil, creating: creating)
    }
}

@MainActor @Test func a3503_onlyMatchingSingleLinePrefixesOpenTheMenu() throws {
    var chat = SlashChat()
    #expect(PhoneSlashMenu.matches("/") == [.pr, .merge, .terminal, .model, .changes, .new])
    #expect(PhoneSlashMenu.matches("/M") == [.merge, .model])
    #expect(PhoneSlashMenu.matches("/TeR") == [.terminal])
    for prompt in ["", "fix it", " /pr", "open /pr", "/pr ", "/model opus", "/help", "/clear", "/new\n", "/pr\nlater", "//"] {
        #expect(chat.menu(prompt) == nil)
    }
    #expect(chat.menu("/", editing: true) == nil)
    #expect(chat.menu("/", files: true) == nil)
    chat.values.thread = true
    #expect(chat.menu("/") == nil)
    chat.values.thread = false
    chat.values.recordID = nil
    #expect(chat.menu("/") == nil)
}

@MainActor @Test func a3503_firstEnabledFollowsBranchAndHostChoices() throws {
    var chat = SlashChat()
    let ready = try #require(chat.menu("/m"))
    #expect(ready.first == .merge)
    #expect(ready.rows.first?.title == "Merge PR #42")
    #expect(ready.destination(.merge, current: ready) != nil)
    #expect(ready.destination(.new, current: ready) == nil)
    chat.stage = .inReview
    let review = try #require(chat.menu("/m"))
    #expect(review.first == .model)
    #expect(review.rows.first?.detail == "Still in review")
    #expect(review.destination(.merge, current: review) == nil)
    #expect(ready.destination(.merge, current: review) == nil)
    chat.choices = nil
    #expect(chat.menu("/m")?.first == nil)
    chat.stage = .merged
    #expect(chat.menu("/pr")?.first == nil)
    chat.stage = .readyToMerge
    chat.number = nil
    #expect(chat.menu("/merge")?.first == nil)
    chat.stage = .readyForPr
    #expect(chat.menu("/pr")?.rows.first?.title == "Create a pull request")
    chat.github = false
    #expect(chat.menu("/")?.first == .terminal)
    #expect(chat.menu("/changes", changes: false)?.first == nil)
    #expect(chat.menu("/new", creating: true)?.first == nil)
}

@MainActor @Test func a3503_lateTapsCannotConsumeANewDraftOrRouteAfterReconnect() throws {
    var chat = SlashChat()
    let menu = try #require(chat.menu("/n"))
    #expect(menu.destination(.new, current: chat.menu("/new")) == nil)
    #expect(menu.destination(.new, current: chat.menu("/n", files: true)) == nil)
    chat.generation += 1
    #expect(menu.destination(.new, current: chat.menu("/n")) == nil)
    chat.values.connected = false
    let offline = try #require(chat.menu("/"))
    #expect(!offline.rows.contains { $0.enabled })
    chat.values.connected = true
    chat.values.catchingUp = true
    #expect(chat.menu("/")?.first == nil)
    chat.values.catchingUp = false
    chat.values.recordID = "other"
    #expect(chat.menu("/")?.first == nil)
    chat.values.chatID = "other-chat"
    #expect(chat.menu("/") == nil)
}

@MainActor @Test func a3503_liveActionsRequireTheWatchThatOpenedTheMenu() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let host = PhoneTestHost()
    await host.set(snapshot: phoneSnapshot())
    await host.set(session: phoneSession(), for: "chat-1")
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let model = phoneModel(folder, host: host, keys: keys)
    model.start()
    await phoneEventually("paired Mac") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("current chat") { !model.chatCatchingUp }
    let values = try #require(PhoneRoot.chatValues(of: model, recordID: record.id, workspaceID: "ws-1"))
    let actions = PhoneRoot.chatActions(of: model, recordID: record.id, workspaceID: "ws-1", back: {}, openTerminal: {})
    let live = ChatLive(values: values, actions: actions)
    let menu = try #require(PhoneSlashMenu(
        text: "/new", live: live, editing: false, hasFiles: false, canShip: false, changes: nil,
        choices: nil, choicesFailure: nil, creating: false))
    #expect(menu.destination(.new, current: menu)?.route.chatID == "chat-1")
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("new watch of the same chat") { !model.chatCatchingUp }
    #expect(actions.slashTarget(values) == nil)
    let commands = await host.commands
    #expect(!commands.contains { command in
        switch command {
        case .createChat, .sendPrompt, .updateChat, .mergePullRequest, .createPullRequest: true
        default: false
        }
    })
    await model.stop()
}

#if os(macOS)
import AppKit

@MainActor @Test func a3503_compactMenuExposesTheCommandAndUseAsText() throws {
    let menu = try #require(SlashChat().menu("/t"))
    let list = PhoneSlashList(menu: menu, height: 320, choose: { _ in Issue.record("Implicit route") }, keepText: {})
    let (window, view) = PhoneSnapshot.laidOutView(of: list.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { withExtendedLifetime(window) {} }
    let ids = a3012Nodes(view).map(\.id)
    #expect(ids.contains("composer.slash.terminal"))
    #expect(ids.contains("composer.slash.text"))
}
#endif

@MainActor @Test func a3503_hardwareEscapeAndReturnRouteWithoutSendingText() throws {
    let chat = SlashChat()
    let menu = try #require(chat.menu("/t"))
    var chosen: [PhoneSlashCommand] = []
    var dismissed = 0
    func press(_ key: KeyEquivalent, _ modifiers: EventModifiers = []) -> KeyPress.Result {
        menu.handle(key, modifiers: modifiers, keepText: { dismissed += 1 }, choose: { chosen.append($0) })
    }
    #expect(press(.escape) == .handled)
    #expect(dismissed == 1 && chosen.isEmpty && menu.text == "/t")
    #expect(press(.return) == .handled)
    #expect(chosen == [.terminal])
    for key in [KeyEquivalent.return, .escape] {
        for modifiers in [EventModifiers.shift, .command, .control, .option] {
            #expect(press(key, modifiers) == .ignored)
        }
    }
    #expect(press(.space) == .ignored)
    #expect(chosen == [.terminal] && dismissed == 1)
    let off = try #require(chat.menu("/new", creating: true))
    #expect(off.handle(.return, modifiers: [], keepText: { dismissed += 1 }, choose: { chosen.append($0) }) == .ignored)
    #expect(chosen == [.terminal] && dismissed == 1)
}
